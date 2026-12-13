import Accelerate
import Foundation

struct BassLineSettings: Sendable {
    var lowestHz = 38.0
    var highestHz = 130.0
    var stepsPerSemitone = 5
    var analysisCeilingHz = 330.0
    var maxHarmonics = 8
    var harmonicDecay: Float = 0.85
    var compression: Float = 0.5
    var peakFloor: Float = 1
    var missingFundamentalFactor: Float = 0.4
    var whitenMinBins = 6
    var whitenFraction = 0.25
    var unvoicedScore: Float = 1
    var voicingCost: Float = 2
    var costPerSemitone: Float = 0.2
    var jumpCost: Float = 2
    var maskCeilingHz = 600.0
    var maskFadeHz = 300.0
    var maskWidthBins = 0.8
    var smoothnessAllowance: Float = 2
    var log2n = 13
    var hopDivisor = 8

    var stft: STFT { STFT(log2n: log2n, hopDivisor: hopDivisor) }
}

struct BassLine {
    var hz: [Double]
    var salience: [Float]
    let hopSeconds: Double
    let firstFrameSeconds: Double

    func seconds(_ frame: Int) -> Double { firstFrameSeconds + Double(frame) * hopSeconds }

    var csv: String {
        let rows = hz.indices.map { String(format: "%.4f,%.2f,%.3f", seconds($0), hz[$0], salience[$0]) }
        return (["seconds,hz,salience"] + rows).joined(separator: "\n")
    }

    init(hz: [Double], salience: [Float], hopSeconds: Double, firstFrameSeconds: Double) {
        self.hz = hz
        self.salience = salience
        self.hopSeconds = hopSeconds
        self.firstFrameSeconds = firstFrameSeconds
    }

    init(csv: String, rate: Double, settings: BassLineSettings = BassLineSettings()) throws {
        hz = try csv.split(separator: "\n").dropFirst().map { row in
            let fields = row.split(separator: ",")
            guard fields.count >= 2 else { throw CommandError.badTrackRow(String(row)) }
            return try number(String(fields[1]))
        }
        salience = [Float](repeating: 0, count: hz.count)
        hopSeconds = settings.stft.hopSeconds(rate: rate)
        firstFrameSeconds = settings.stft.frameCenterSeconds(0, rate: rate)
    }
}

struct BassLineReport {
    let voicedFraction: Double
    let octaveJumpsPerMinute: Double
    let medianHz: Double
    let tritoneDecoyDB: Double
    let shuffledDecoyDB: Double
    let bassShareDB: Double
}

private struct HarmonicTap {
    let harmonic: Int
    let bin: Int
    let fraction: Float
    let weight: Float
}

private struct PitchGrid {
    let hz: [Double]
    let taps: [[HarmonicTap]]

    init(_ s: BassLineSettings, binHz: Double, bins: Int) {
        let steps = Int((12 * log2(s.highestHz / s.lowestHz) * Double(s.stepsPerSemitone)).rounded())
        hz = (0...steps).map { s.lowestHz * pow(2, Double($0) / Double(12 * s.stepsPerSemitone)) }
        taps = hz.map { f0 in
            var taps: [HarmonicTap] = []
            var weight: Float = 1
            var h = 1
            while h <= s.maxHarmonics, Double(h) * f0 <= s.analysisCeilingHz {
                let position = Double(h) * f0 / binHz
                let bin = Int(position)
                if bin + 1 < bins {
                    taps.append(
                        HarmonicTap(harmonic: h, bin: bin, fraction: Float(position - Double(bin)), weight: weight))
                }
                weight *= s.harmonicDecay
                h += 1
            }
            return taps
        }
    }

    func salience(_ white: [Float], settings s: BassLineSettings) -> [Float] {
        taps.map { taps in
            var total: Float = 0
            var fundamental: Float = 0
            for tap in taps {
                let value = white[tap.bin] * (1 - tap.fraction) + white[tap.bin + 1] * tap.fraction
                let excess = max(0, value - s.peakFloor)
                if tap.harmonic == 1 { fundamental = excess }
                total += tap.weight * excess
            }
            return total * (s.missingFundamentalFactor + (1 - s.missingFundamentalFactor) * min(1, fundamental))
        }
    }
}

struct Whitener {
    let exponents: [Float]
    let upper: [UInt]
    let lower: [UInt]
    let inverseWidths: [Float]

    init(count: Int, settings s: BassLineSettings) {
        exponents = [Float](repeating: s.compression / 2, count: count)
        var upper = [UInt]()
        var lower = [UInt]()
        var widths = [Float]()
        for k in 0..<count {
            let reach = max(s.whitenMinBins, Int(Double(k) * s.whitenFraction))
            let lo = max(0, k - reach)
            let hi = min(count, k + reach + 1)
            lower.append(UInt(lo + 1))
            upper.append(UInt(hi + 1))
            widths.append(Float(hi - lo))
        }
        self.upper = upper
        self.lower = lower
        inverseWidths = vDSP.divide(1, widths)
    }

    func callAsFunction(_ power: [Float]) -> [Float] {
        let magnitude = vForce.pow(bases: power, exponents: exponents)
        let prefixSums = vDSP.integrate([0] + magnitude, using: .runningSum)
        let sums = vDSP.subtract(vDSP.gather(prefixSums, indices: upper), vDSP.gather(prefixSums, indices: lower))
        let means = vDSP.add(1e-9, vDSP.multiply(sums, inverseWidths))
        return vDSP.divide(magnitude, means)
    }
}

private func viterbi(_ scores: [[Float]], settings s: BassLineSettings) -> [Int] {
    guard let width = scores.first?.count, width > 0 else { return [] }
    let step = s.costPerSemitone / Float(s.stepsPerSemitone)
    let distance = vDSP.ramp(withInitialValue: Float(0), increment: 1, count: width)
    let transitionCosts = (0..<width).map { j in
        vDSP.minimum(
            vDSP.multiply(step, vDSP.absolute(vDSP.add(-Float(j), distance))),
            [Float](repeating: s.jumpCost, count: width)) + [s.voicingCost]
    }
    let unvoicedState = UInt(width)
    var voiced = scores[0]
    var unvoiced = s.unvoicedScore
    var back = [[Int32]](repeating: [], count: scores.count)
    var backUnvoiced = [Int32](repeating: -1, count: scores.count)
    back[0] = [Int32](repeating: -1, count: width)
    var best = [Float](repeating: 0, count: width)
    var row = [Int32](repeating: -1, count: width)
    for t in 1..<scores.count {
        let previous = voiced + [unvoiced]
        for j in 0..<width {
            let (arg, value) = vDSP.indexOfMaximum(vDSP.subtract(previous, transitionCosts[j]))
            best[j] = value
            row[j] = arg == unvoicedState ? -1 : Int32(arg)
        }
        let next = vDSP.add(best, scores[t])
        let (bestIndex, bestScore) = vDSP.indexOfMaximum(voiced)
        let stay = unvoiced
        let enter = bestScore - s.voicingCost
        let nextUnvoiced = max(stay, enter) + s.unvoicedScore
        backUnvoiced[t] = stay >= enter ? -1 : Int32(bestIndex)
        let top = max(vDSP.maximum(next), nextUnvoiced)
        voiced = vDSP.add(-top, next)
        unvoiced = nextUnvoiced - top
        back[t] = row
    }
    var path = [Int](repeating: -1, count: scores.count)
    let (finalIndex, finalScore) = vDSP.indexOfMaximum(voiced)
    var state = finalScore >= unvoiced ? Int(finalIndex) : -1
    for t in stride(from: scores.count - 1, through: 0, by: -1) {
        path[t] = state
        state = Int(state >= 0 ? back[t][state] : backUnvoiced[t])
    }
    return path
}

func trackBassLine(_ mono: [Float], rate: Double, settings s: BassLineSettings = BassLineSettings()) -> BassLine {
    let stft = s.stft
    let binHz = stft.binHz(rate: rate)
    let topBin = min(stft.half, Int(s.analysisCeilingHz / binHz) + 2 * s.whitenMinBins)
    let grid = PitchGrid(s, binHz: binHz, bins: topBin + 1)
    let whiten = Whitener(count: topBin + 1, settings: s)
    var rows: [[Float]] = []
    rows.reserveCapacity(stft.frameCount(samples: mono.count))
    stft.analyze([mono]) { _, spectra in
        rows.append(grid.salience(whiten(spectra[0].power(through: topBin)), settings: s))
    }
    let path = viterbi(rows, settings: s)
    return BassLine(
        hz: path.map { $0 >= 0 ? grid.hz[$0] : 0 },
        salience: zip(path, rows).map { $0 >= 0 ? $1[$0] : 0 },
        hopSeconds: stft.hopSeconds(rate: rate),
        firstFrameSeconds: stft.frameCenterSeconds(0, rate: rate))
}

private struct HarmonicComb {
    let binHz: Double
    let settings: BassLineSettings
    let taper: [Float]

    init(bins: Int, binHz: Double, settings s: BassLineSettings) {
        self.binHz = binHz
        settings = s
        taper = (0..<bins).map { k in
            let f = Double(k) * binHz
            guard f > s.maskCeilingHz else { return 1 }
            let x = min(1, (f - s.maskCeilingHz) / s.maskFadeHz)
            return Float(0.5 + 0.5 * cos(.pi * x))
        }
    }

    func fill(_ mask: inout [Float], f0: Double, power: [Float]) {
        vDSP.fill(&mask, with: 0)
        guard f0 > 0 else { return }
        let s = settings
        let count = Int((s.maskCeilingHz + s.maskFadeHz) / f0)
        guard count > 0 else { return }
        let centres = (1...count).map { Double($0) * f0 / binHz }
        let amplitudes = centres.map { centre -> Float in
            let k = Int(centre.rounded())
            let lo = max(0, k - 1)
            let hi = min(power.count - 1, k + 1)
            return lo <= hi ? vDSP.maximum(power[lo...hi]).squareRoot() : 0
        }
        for (i, centre) in centres.enumerated() {
            let previous = i > 0 ? amplitudes[i - 1] : nil
            let next = i + 1 < amplitudes.count ? amplitudes[i + 1] : nil
            let neighbour =
                switch (previous, next) {
                case (let p?, let n?): (p * n).squareRoot()
                case (let p?, nil): p
                case (nil, let n?): n
                case (nil, nil): amplitudes[i]
                }
            let gain = amplitudes[i] > 0 ? min(1, s.smoothnessAllowance * neighbour / amplitudes[i]) : 0
            let reach = 3 * s.maskWidthBins
            let lo = max(0, Int(centre - reach))
            let hi = min(mask.count - 1, Int(centre + reach) + 1)
            guard lo <= hi else { continue }
            for k in lo...hi {
                let z = (Double(k) - centre) / s.maskWidthBins
                mask[k] = max(mask[k], gain * Float(exp(-0.5 * z * z)))
            }
        }
        vDSP.multiply(mask, taper, result: &mask)
    }
}

func separateBassLine(
    _ channels: [[Float]], rate: Double, settings s: BassLineSettings = BassLineSettings(), line given: BassLine? = nil
) -> (bass: [[Float]], rest: [[Float]], line: BassLine, report: BassLineReport) {
    let line = given ?? trackBassLine(monoMix(channels), rate: rate, settings: s)
    let stft = s.stft
    let binHz = stft.binHz(rate: rate)
    let maskBins = min(stft.half, Int((s.maskCeilingHz + s.maskFadeHz) / binHz) + 4)
    let comb = HarmonicComb(bins: maskBins + 1, binHz: binHz, settings: s)
    let shuffleOffset = max(1, line.hz.count / 3)
    var mask = [Float](repeating: 0, count: maskBins + 1)
    var decoy = mask
    var power = mask
    var captured = 0.0
    var tritone = 0.0
    var shuffled = 0.0
    var total = 0.0

    let bass = stft.process(channels) { frame, spectra in
        let f0 = frame < line.hz.count ? line.hz[frame] : 0
        vDSP.fill(&power, with: 0)
        for spectrum in spectra { vDSP.add(power, spectrum.power(through: maskBins), result: &power) }
        comb.fill(&mask, f0: f0, power: power)
        if f0 > 0 {
            captured += Double(vDSP.dot(power, mask))
            total += Double(vDSP.sum(power))
            comb.fill(&decoy, f0: f0 * pow(2, 0.5), power: power)
            tritone += Double(vDSP.dot(power, decoy))
            let other = line.hz[(frame + shuffleOffset) % line.hz.count]
            comb.fill(&decoy, f0: other > 0 ? other : f0 * pow(2, 7.0 / 12), power: power)
            shuffled += Double(vDSP.dot(power, decoy))
        }
        for c in spectra.indices {
            vDSP.multiply(spectra[c].re[0...maskBins], mask, result: &spectra[c].re[0...maskBins])
            vDSP.multiply(spectra[c].im[0...maskBins], mask, result: &spectra[c].im[0...maskBins])
            vDSP.fill(&spectra[c].re[(maskBins + 1)...stft.half], with: 0)
            vDSP.fill(&spectra[c].im[(maskBins + 1)...stft.half], with: 0)
        }
    }
    let rest = zip(channels, bass).map { vDSP.subtract($0, $1) }

    let voiced = line.hz.filter { $0 > 0 }
    let octaveJumps = zip(line.hz, line.hz.dropFirst()).count { previous, current in
        previous > 0 && current > 0 && abs(abs(12 * log2(current / previous)) - 12) < 0.6
    }
    let minutes = Double(line.hz.count) * line.hopSeconds / 60
    let report = BassLineReport(
        voicedFraction: line.hz.isEmpty ? 0 : Double(voiced.count) / Double(line.hz.count),
        octaveJumpsPerMinute: minutes > 0 ? Double(octaveJumps) / minutes : 0,
        medianHz: voiced.isEmpty ? 0 : voiced.sorted()[voiced.count / 2],
        tritoneDecoyDB: 10 * log10(captured / max(tritone, 1e-30)),
        shuffledDecoyDB: 10 * log10(captured / max(shuffled, 1e-30)),
        bassShareDB: 10 * log10(captured / max(total, 1e-30)))
    return (bass, rest, line, report)
}

func runBassLine(args: [String]) throws {
    guard args.count >= 3 else {
        throw CommandError.usage("revival bassline <in> <bass.wav> <rest.wav> [track.csv] [use-track.csv]")
    }
    let input = try readAudio(URL(fileURLWithPath: args[0]))
    let given =
        args.count > 4 ? try BassLine(csv: String(contentsOfFile: args[4], encoding: .utf8), rate: input.rate) : nil
    let result = separateBassLine(input.channels, rate: input.rate, line: given)
    try writeAudio(Audio(channels: result.bass, rate: input.rate), to: URL(fileURLWithPath: args[1]))
    try writeAudio(Audio(channels: result.rest, rate: input.rate), to: URL(fileURLWithPath: args[2]))
    if args.count > 3, given == nil {
        try result.line.csv.write(toFile: args[3], atomically: true, encoding: .utf8)
    }
    let r = result.report
    print(
        String(
            format:
                "voiced %.0f%%, median %.1f Hz, octave jumps %.1f/min, bass share of voiced low band %.1f dB, vs tritone decoy %+.1f dB, vs shuffled decoy %+.1f dB",
            r.voicedFraction * 100, r.medianHz, r.octaveJumpsPerMinute, r.bassShareDB, r.tritoneDecoyDB,
            r.shuffledDecoyDB))
}
