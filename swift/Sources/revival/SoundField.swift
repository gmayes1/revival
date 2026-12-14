import Accelerate
import Foundation

struct SoundField {
    let rows: Int
    let bands: Int
    let fps: Double
    var heights: [Float]
    var before: [Float]
    var colors: [SIMD4<Float>]
    var afterLevels: [Float]
    var beforeLevels: [Float]
    var stemLevels: [[Float]]
    var layers: [SIMD2<Float>]
}

struct StemSource {
    let file: String
    let gainDB: Float
    let color: SIMD3<Float>
    let label: String
}

let stemPalette: [StemSource] = [
    StemSource(file: "vocals.wav", gainDB: 2, color: SIMD3(1.0, 0.66, 0.18), label: "vocals"),
    StemSource(file: "ft_drums.wav", gainDB: 7, color: SIMD3(0.25, 0.9, 0.95), label: "drums"),
    StemSource(file: "bassline.wav", gainDB: 6.02, color: SIMD3(1.0, 0.16, 0.10), label: "bass line"),
    StemSource(file: "rest.wav", gainDB: 0, color: SIMD3(0.42, 0.36, 1.0), label: "guitars and keys"),
    StemSource(file: "crowd.wav", gainDB: -20, color: SIMD3(0.35, 0.62, 0.42), label: "crowd"),
]

func logBandFilterbank(bins: Int, binHz: Double, bands: Int, lowHz: Double, highHz: Double) -> [Float] {
    var weights = [Float](repeating: 0, count: bins * bands)
    let ratio = pow(highHz / lowHz, 1 / Double(bands - 1))
    for band in 0..<bands {
        let center = lowHz * pow(ratio, Double(band))
        let halfWidth = max(center * (ratio - 1), binHz)
        var total: Float = 0
        for bin in 0..<bins {
            let distance = abs(Double(bin) * binHz - center) / halfWidth
            if distance < 1 {
                let w = Float(1 - distance)
                weights[bin * bands + band] = w
                total += w
            }
        }
        if total > 0 {
            for bin in 0..<bins { weights[bin * bands + band] /= total }
        }
    }
    return weights
}

func bandEnergies(
    _ mono: [Float], rate: Double, startSeconds: Double, rows: Int, fps: Double, filterbank: [Float], bands: Int,
    log2n: Int = 12
) -> [Float] {
    let n = 1 << log2n
    let bins = n / 2 + 1
    let fft = ComplexFFT(log2n: log2n)
    let window = periodicHann(n)
    let zero = [Float](repeating: 0, count: n)
    var spectrum = Spectrum(re: zero, im: zero)
    var power = [Float](repeating: 0, count: rows * bins)
    var frame = zero
    for row in 0..<rows {
        let center = Int(((startSeconds + Double(row) / fps) * rate).rounded())
        let first = center - n / 2
        let lo = max(0, first)
        let hi = min(mono.count, first + n)
        frame = zero
        if hi > lo {
            vDSP.multiply(
                mono[lo..<hi], window[(lo - first)..<(hi - first)], result: &frame[(lo - first)..<(hi - first)])
        }
        spectrum.load(fft, re: frame, im: zero)
        power.replaceSubrange(row * bins..<(row + 1) * bins, with: spectrum.power(through: bins - 1))
    }
    var energies = [Float](repeating: 0, count: rows * bands)
    vDSP_mmul(power, 1, filterbank, 1, &energies, 1, vDSP_Length(rows), vDSP_Length(bands), vDSP_Length(bins))
    return energies
}

struct MultiResolution {
    let bands: Int
    let lowHz: Double
    let highHz: Double
    let rate: Double
    let windows: [(log2n: Int, filterbank: [Float])]
    let choice: [[Float]]

    init(bands: Int, lowHz: Double, highHz: Double, rate: Double) {
        self.bands = bands
        self.lowHz = lowHz
        self.highHz = highHz
        self.rate = rate
        let sizes = [12, 11, 10]
        windows = sizes.map { log2n in
            let n = 1 << log2n
            return (
                log2n,
                logBandFilterbank(bins: n / 2 + 1, binHz: rate / Double(n), bands: bands, lowHz: lowHz, highHz: highHz)
            )
        }
        let ratio = pow(highHz / lowHz, 1 / Double(bands - 1))
        let crossovers = [160.0, 640.0]
        choice = (0..<sizes.count).map { w in
            (0..<bands).map { band in
                let octave = log2(lowHz * pow(ratio, Double(band)))
                func step(_ hz: Double) -> Double {
                    let x = min(1, max(0, (octave - log2(hz)) / 0.5 + 0.5))
                    return x * x * (3 - 2 * x)
                }
                let a = step(crossovers[0])
                let b = step(crossovers[1])
                let weights = [1 - a, a * (1 - b), a * b]
                return Float(weights[w])
            }
        }
    }

    func energies(_ mono: [Float], startSeconds: Double, rows: Int, fps: Double) -> [Float] {
        var result = [Float](repeating: 0, count: rows * bands)
        var reference = [Float]()
        for (w, window) in windows.enumerated() {
            var e = bandEnergies(
                mono, rate: rate, startSeconds: startSeconds, rows: rows, fps: fps, filterbank: window.filterbank,
                bands: bands, log2n: window.log2n)
            if w == 0 {
                reference = columnSums(e, rows: rows, bands: bands)
            } else {
                let sums = columnSums(e, rows: rows, bands: bands)
                let gain = zip(reference, sums).map { $1 > 0 ? $0 / $1 : 0 }
                for row in 0..<rows {
                    let range = row * bands..<(row + 1) * bands
                    e.replaceSubrange(range, with: vDSP.multiply(Array(e[range]), gain))
                }
            }
            for row in 0..<rows {
                let range = row * bands..<(row + 1) * bands
                result.replaceSubrange(
                    range, with: vDSP.add(Array(result[range]), vDSP.multiply(Array(e[range]), choice[w])))
            }
        }
        return result
    }
}

func columnSums(_ values: [Float], rows: Int, bands: Int) -> [Float] {
    var sums = [Float](repeating: 0, count: bands)
    for row in 0..<rows {
        sums = vDSP.add(sums, values[row * bands..<(row + 1) * bands])
    }
    return sums
}

func frameLevels(_ mono: [Float], rate: Double, startSeconds: Double, rows: Int, fps: Double) -> [Float] {
    let n = 2048
    return (0..<rows).map { row in
        let center = Int(((startSeconds + Double(row) / fps) * rate).rounded())
        let lo = max(0, center - n / 2)
        let hi = min(mono.count, center + n / 2)
        guard hi > lo else { return -120 }
        return 20 * log10(max(vDSP.rootMeanSquare(mono[lo..<hi]), 1e-6))
    }
}

func percentile(_ values: [Float], _ fraction: Double) -> Float {
    var sorted = values
    vDSP.sort(&sorted, sortOrder: .ascending)
    return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction))]
}

func gaussianKernel(sigma: Float, radius: Int) -> [Float] {
    let k = (-radius...radius).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
    return vDSP.divide(k, vDSP.sum(k))
}

func smoothLines(_ values: [Float], count: Int, length: Int, kernel: [Float]) -> [Float] {
    let radius = kernel.count / 2
    var out = [Float](repeating: 0, count: values.count)
    for line in 0..<count {
        let row = values[line * length..<(line + 1) * length]
        let padded =
            [Float](repeating: row.first!, count: radius) + row + [Float](repeating: row.last!, count: radius + 1)
        out.replaceSubrange(line * length..<(line + 1) * length, with: vDSP.convolve(padded, withKernel: kernel))
    }
    return out
}

func smoothField(_ values: [Float], rows: Int, bands: Int) -> [Float] {
    let across = smoothLines(values, count: rows, length: bands, kernel: gaussianKernel(sigma: 0.9, radius: 3))
    var transposed = [Float](repeating: 0, count: values.count)
    vDSP_mtrans(across, 1, &transposed, 1, vDSP_Length(bands), vDSP_Length(rows))
    let along = smoothLines(transposed, count: bands, length: rows, kernel: gaussianKernel(sigma: 1.0, radius: 3))
    var result = [Float](repeating: 0, count: values.count)
    vDSP_mtrans(along, 1, &result, 1, vDSP_Length(rows), vDSP_Length(bands))
    return result
}

func buildSoundField(directory: URL, startSeconds: Double, rows: Int, fps: Double, bands: Int) throws -> SoundField {
    let lowHz = 40.0
    let highHz = 4500.0
    let mix = try readAudio(directory.appending(path: "mix.wav"))
    let analysis = MultiResolution(bands: bands, lowHz: lowHz, highHz: highHz, rate: mix.rate)
    let mixMono = monoMix(mix.channels)
    let mixEnergy = analysis.energies(mixMono, startSeconds: startSeconds, rows: rows, fps: fps)
    let mixLevels = vDSP.amplitudeToDecibels(vDSP.add(1e-12, mixEnergy), zeroReference: 1)
    let floor = percentile(mixLevels, 0.15)
    let top = percentile(mixLevels, 0.998)
    func shape(_ levels: [Float]) -> [Float] {
        let unit = vDSP.clip(vDSP.multiply(1 / (top - floor), vDSP.add(-floor, levels)), to: 0...1)
        return vForce.pow(bases: unit, exponents: [Float](repeating: 1.4, count: unit.count))
    }
    let heights = smoothField(shape(mixLevels), rows: rows, bands: bands)

    let original = try readAudio(directory.appending(path: "before.wav"))
    let originalMono = monoMix(original.channels)
    let originalEnergy = analysis.energies(originalMono, startSeconds: startSeconds, rows: rows, fps: fps)
    let gain = sqrt(vDSP.sum(mixEnergy) / vDSP.sum(originalEnergy))
    let beforeLevels = vDSP.amplitudeToDecibels(
        vDSP.add(1e-12, vDSP.multiply(gain * gain, originalEnergy)), zeroReference: 1)
    let before = smoothField(shape(beforeLevels), rows: rows, bands: bands)
    var stemLevels = [[Float]]()
    var layers = [SIMD2<Float>]()
    layers.reserveCapacity(stemPalette.count * rows * bands)

    var weighted = [Float](repeating: 0, count: rows * bands)
    var red = weighted
    var green = weighted
    var blue = weighted
    for stem in stemPalette {
        let audio = try readAudio(directory.appending(path: stem.file))
        let mono = monoMix(audio.channels)
        stemLevels.append(frameLevels(mono, rate: audio.rate, startSeconds: startSeconds, rows: rows, fps: fps))
        let energy = analysis.energies(mono, startSeconds: startSeconds, rows: rows, fps: fps)
        let tapeLayer = smoothField(
            shape(vDSP.amplitudeToDecibels(vDSP.add(1e-12, energy), zeroReference: 1)), rows: rows, bands: bands)
        let remixLayer = smoothField(
            shape(
                vDSP.amplitudeToDecibels(
                    vDSP.add(1e-12, vDSP.multiply(Float(pow(10, Double(stem.gainDB) / 10)), energy)), zeroReference: 1)),
            rows: rows, bands: bands)
        layers.append(contentsOf: zip(tapeLayer, remixLayer).map { SIMD2($0, $1) })
        let share = vDSP.square(vDSP.multiply(Float(pow(10, Double(stem.gainDB) / 10)), energy))
        weighted = vDSP.add(weighted, share)
        red = vDSP.add(red, vDSP.multiply(stem.color.x, share))
        green = vDSP.add(green, vDSP.multiply(stem.color.y, share))
        blue = vDSP.add(blue, vDSP.multiply(stem.color.z, share))
    }
    let total = vDSP.add(1e-30, weighted)
    red = vDSP.divide(red, total)
    green = vDSP.divide(green, total)
    blue = vDSP.divide(blue, total)
    let colors = (0..<rows * bands).map { SIMD4(red[$0], green[$0], blue[$0], 1) }
    return SoundField(
        rows: rows, bands: bands, fps: fps, heights: heights, before: before, colors: colors, afterLevels: mixLevels,
        beforeLevels: beforeLevels, stemLevels: stemLevels, layers: layers)
}
