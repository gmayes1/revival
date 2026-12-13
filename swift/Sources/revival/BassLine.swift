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
    var fundamentalGateAboveHz = 0.0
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
}

struct BassLine {
    var hz: [Double]
    var salience: [Float]
    var hopSeconds: Double
    var firstFrameSeconds: Double
}

struct BassLineReport {
    var voicedFraction: Double
    var octaveJumpsPerMinute: Double
    var medianHz: Double
    var tritoneDecoyDB: Double
    var shuffledDecoyDB: Double
    var bassShareDB: Double
}

private struct PitchGrid {
    let hz: [Double]
    init(_ s: BassLineSettings) {
        let steps = Int((12 * log2(s.highestHz / s.lowestHz) * Double(s.stepsPerSemitone)).rounded())
        hz = (0...steps).map { s.lowestHz * pow(2, Double($0) / Double(12 * s.stepsPerSemitone)) }
    }
}

private struct Whitener {
    let exponents: [Float]
    let upper: [UInt]
    let lower: [UInt]
    let inverseWidths: [Float]

    init(count: Int, settings s: BassLineSettings) {
        exponents = [Float](repeating: s.compression / 2, count: count)
        var upper = [UInt](), lower = [UInt](), widths = [Float]()
        for k in 0..<count {
            let reach = max(s.whitenMinBins, Int(Double(k) * s.whitenFraction))
            let lo = max(0, k - reach), hi = min(count, k + reach + 1)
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
        let cumulative = [0] + vDSP.integrate(magnitude, using: .runningSum)
        let sums = vDSP.subtract(vDSP.gather(cumulative, indices: upper), vDSP.gather(cumulative, indices: lower))
        let means = vDSP.add(1e-9, vDSP.multiply(sums, inverseWidths))
        return vDSP.divide(magnitude, means)
    }
}

private func salience(_ white: [Float], grid: PitchGrid, binHz: Double, settings s: BassLineSettings) -> [Float] {
    grid.hz.map { f0 in
        var total: Float = 0
        var fundamental: Float = 0
        var weight: Float = 1
        var h = 1
        while h <= s.maxHarmonics, Double(h) * f0 <= s.analysisCeilingHz {
            let p = Double(h) * f0 / binHz
            let k = Int(p)
            let frac = Float(p - Double(k))
            if k + 1 < white.count {
                let excess = max(0, white[k] * (1 - frac) + white[k + 1] * frac - s.peakFloor)
                if h == 1 { fundamental = excess }
                total += weight * excess
            }
            weight *= s.harmonicDecay
            h += 1
        }
        guard f0 > s.fundamentalGateAboveHz else { return total }
        return total * (s.missingFundamentalFactor + (1 - s.missingFundamentalFactor) * min(1, fundamental))
    }
}

private func viterbi(_ scores: [[Float]], settings s: BassLineSettings) -> [Int] {
    guard let width = scores.first?.count, width > 0 else { return [] }
    let step = s.costPerSemitone / Float(s.stepsPerSemitone)
    var voiced = scores[0]
    var unvoiced = s.unvoicedScore
    var back = [[Int32]]()
    var backUnvoiced = [Int32]()
    back.reserveCapacity(scores.count)
    back.append([Int32](repeating: -1, count: width))
    backUnvoiced.append(-1)
    var left = voiced, right = voiced
    var leftArg = [Int32](repeating: 0, count: width), rightArg = leftArg
    for t in 1..<scores.count {
        left = voiced
        right = voiced
        for j in 0..<width { leftArg[j] = Int32(j); rightArg[j] = Int32(j) }
        for j in 1..<width where left[j - 1] - step > left[j] {
            left[j] = left[j - 1] - step
            leftArg[j] = leftArg[j - 1]
        }
        for j in stride(from: width - 2, through: 0, by: -1) where right[j + 1] - step > right[j] {
            right[j] = right[j + 1] - step
            rightArg[j] = rightArg[j + 1]
        }
        let best = vDSP.indexOfMaximum(voiced)
        let bestScore = best.1
        let bestArg = Int32(best.0)
        var row = [Int32](repeating: 0, count: width)
        var next = [Float](repeating: 0, count: width)
        for j in 0..<width {
            var value = left[j], arg = leftArg[j]
            if right[j] > value { value = right[j]; arg = rightArg[j] }
            if bestScore - s.jumpCost > value { value = bestScore - s.jumpCost; arg = bestArg }
            if unvoiced - s.voicingCost > value { value = unvoiced - s.voicingCost; arg = -1 }
            next[j] = value + scores[t][j]
            row[j] = arg
        }
        let stay = unvoiced, enter = bestScore - s.voicingCost
        let nextUnvoiced = max(stay, enter) + s.unvoicedScore
        backUnvoiced.append(stay >= enter ? -1 : bestArg)
        let top = max(vDSP.maximum(next), nextUnvoiced)
        voiced = vDSP.add(-top, next)
        unvoiced = nextUnvoiced - top
        back.append(row)
    }
    var path = [Int](repeating: -1, count: scores.count)
    let final = vDSP.indexOfMaximum(voiced)
    var state = final.1 >= unvoiced ? Int(final.0) : -1
    for t in stride(from: scores.count - 1, through: 0, by: -1) {
        path[t] = state
        state = Int(state >= 0 ? back[t][state] : backUnvoiced[t])
    }
    return path
}

func trackBassLine(_ mono: [Float], rate: Double, settings s: BassLineSettings = BassLineSettings()) -> BassLine {
    let stft = STFT(log2n: s.log2n, hopDivisor: s.hopDivisor)
    let binHz = stft.binHz(rate: rate)
    let grid = PitchGrid(s)
    let topBin = min(stft.half, Int(s.analysisCeilingHz / binHz) + 2 * s.whitenMinBins)
    var rows: [[Float]] = []
    rows.reserveCapacity(stft.frameCount(samples: mono.count))
    let whiten = Whitener(count: topBin + 1, settings: s)
    _ = stft.run([mono], synthesize: false) { _, spectra in
        let power = vDSP.add(vDSP.square(spectra[0].re[0...topBin]), vDSP.square(spectra[0].im[0...topBin]))
        rows.append(salience(whiten(power), grid: grid, binHz: binHz, settings: s))
    }
    let path = viterbi(rows, settings: s)
    return BassLine(
        hz: path.map { $0 >= 0 ? grid.hz[$0] : 0 },
        salience: zip(path, rows).map { $0 >= 0 ? $1[$0] : 0 },
        hopSeconds: Double(stft.hop) / rate,
        firstFrameSeconds: stft.frameCenterSeconds(0, rate: rate))
}

private func comb(_ f0: Double, power: [Float], into mask: inout [Float], binHz: Double, settings s: BassLineSettings) {
    vDSP.fill(&mask, with: 0)
    guard f0 > 0 else { return }
    let top = s.maskCeilingHz + s.maskFadeHz
    let count = Int(top / f0)
    guard count > 0 else { return }
    let centres = (1...count).map { Double($0) * f0 / binHz }
    let amplitudes = centres.map { centre -> Float in
        let k = Int(centre.rounded())
        let lo = max(0, k - 1), hi = min(power.count - 1, k + 1)
        return lo <= hi ? vDSP.maximum(power[lo...hi]).squareRoot() : 0
    }
    for (i, centre) in centres.enumerated() {
        let previous = i > 0 ? amplitudes[i - 1] : nil
        let next = i + 1 < amplitudes.count ? amplitudes[i + 1] : nil
        let neighbour: Float
        switch (previous, next) {
        case let (p?, n?): neighbour = (p * n).squareRoot()
        case let (p?, nil): neighbour = p
        case let (nil, n?): neighbour = n
        case (nil, nil): neighbour = amplitudes[i]
        }
        let gain = amplitudes[i] > 0 ? min(1, s.smoothnessAllowance * neighbour / amplitudes[i]) : 0
        let reach = 3 * s.maskWidthBins
        let lo = max(0, Int(centre - reach)), hi = min(mask.count - 1, Int(centre + reach) + 1)
        guard lo <= hi else { continue }
        for k in lo...hi {
            let z = (Double(k) - centre) / s.maskWidthBins
            mask[k] = max(mask[k], gain * Float(exp(-0.5 * z * z)))
        }
    }
    for k in mask.indices {
        let f = Double(k) * binHz
        if f > s.maskCeilingHz {
            let x = min(1, (f - s.maskCeilingHz) / s.maskFadeHz)
            mask[k] *= Float(0.5 + 0.5 * cos(.pi * x))
        }
    }
}

func separateBassLine(_ channels: [[Float]], rate: Double, settings s: BassLineSettings = BassLineSettings(), line given: BassLine? = nil) -> (bass: [[Float]], rest: [[Float]], line: BassLine, report: BassLineReport) {
    let mono = vDSP.multiply(1 / Float(channels.count), channels.dropFirst().reduce(channels[0]) { vDSP.add($0, $1) })
    let line = given ?? trackBassLine(mono, rate: rate, settings: s)
    let stft = STFT(log2n: s.log2n, hopDivisor: s.hopDivisor)
    let binHz = stft.binHz(rate: rate)
    let maskBins = min(stft.half, Int((s.maskCeilingHz + s.maskFadeHz) / binHz) + 4)
    let shuffleOffset = max(1, line.hz.count / 3)
    var mask = [Float](repeating: 0, count: maskBins + 1)
    var decoy = mask
    var captured = 0.0, tritone = 0.0, shuffled = 0.0, total = 0.0
    var power = mask

    let bass = stft.run(channels, synthesize: true) { frame, spectra in
        let f0 = frame < line.hz.count ? line.hz[frame] : 0
        vDSP.fill(&power, with: 0)
        for c in spectra.indices {
            vDSP.add(power, vDSP.add(vDSP.square(spectra[c].re[0...maskBins]), vDSP.square(spectra[c].im[0...maskBins])), result: &power)
        }
        comb(f0, power: power, into: &mask, binHz: binHz, settings: s)
        if f0 > 0 {
            captured += Double(vDSP.dot(power, mask))
            total += Double(vDSP.sum(power))
            comb(f0 * pow(2, 0.5), power: power, into: &decoy, binHz: binHz, settings: s)
            tritone += Double(vDSP.dot(power, decoy))
            let other = line.hz[(frame + shuffleOffset) % line.hz.count]
            comb(other > 0 ? other : f0 * pow(2, 7.0 / 12), power: power, into: &decoy, binHz: binHz, settings: s)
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
    var octaveJumps = 0
    for t in 1..<max(1, line.hz.count) where line.hz[t] > 0 && line.hz[t - 1] > 0 {
        if abs(abs(12 * log2(line.hz[t] / line.hz[t - 1])) - 12) < 0.6 { octaveJumps += 1 }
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

func readTrack(_ path: String, like line: BassLine) throws -> BassLine {
    let rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").dropFirst()
    var copy = line
    copy.hz = try rows.map { row in
        let fields = row.split(separator: ",")
        guard fields.count >= 2 else { throw CommandError.usage("bad track row: \(row)") }
        return try number(String(fields[1]))
    }
    return copy
}

func runBassLine(args: [String]) throws {
    let usage = "revival bassline <in> <bass.wav> <rest.wav> [track.csv] [use-track.csv]"
    guard args.count >= 3 else { throw CommandError.usage(usage) }
    let input = try readAudio(URL(fileURLWithPath: args[0]))
    var given: BassLine?
    if args.count > 4 {
        let stft = STFT(log2n: BassLineSettings().log2n, hopDivisor: BassLineSettings().hopDivisor)
        let template = BassLine(hz: [], salience: [], hopSeconds: Double(stft.hop) / input.rate, firstFrameSeconds: stft.frameCenterSeconds(0, rate: input.rate))
        given = try readTrack(args[4], like: template)
    }
    let result = separateBassLine(input.ch, rate: input.rate, line: given)
    try writeAudio(Audio(ch: result.bass, rate: input.rate), URL(fileURLWithPath: args[1]))
    try writeAudio(Audio(ch: result.rest, rate: input.rate), URL(fileURLWithPath: args[2]))
    if args.count > 3, given == nil {
        let rows = result.line.hz.indices.map { t in
            String(format: "%.4f,%.2f,%.3f", result.line.firstFrameSeconds + Double(t) * result.line.hopSeconds, result.line.hz[t], result.line.salience[t])
        }
        try (["seconds,hz,salience"] + rows).joined(separator: "\n").write(toFile: args[3], atomically: true, encoding: .utf8)
    }
    let r = result.report
    print(String(format: "voiced %.0f%%, median %.1f Hz, octave jumps %.1f/min, bass share of voiced low band %.1f dB, vs tritone decoy %+.1f dB, vs shuffled decoy %+.1f dB",
                 r.voicedFraction * 100, r.medianHz, r.octaveJumpsPerMinute, r.bassShareDB, r.tritoneDecoyDB, r.shuffledDecoyDB))
}
