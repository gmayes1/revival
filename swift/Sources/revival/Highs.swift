import Accelerate
import Foundation

struct HighsSettings {
    var crossLow = 3600.0
    var crossHigh = 4400.0
    var sourceTop = 3400.0
    var balanceSeconds = 3.0
    var ceiling = 18000.0
    var amountDB = 0.0
    var slope = -8.0
    var kneeHz = 8000.0
    var slopeAboveKnee = -12.0
    var extraTilt = 0.0
    var log2n = 10
    var hopDivisor = 32
}

private struct HighsPlan {
    let k0: Int
    let kTop: Int
    let referenceBins: Range<Int>
    let order: [Int]
    let source: [Int]
    let crossfade: [Float]
    let fade: [Float]
    let shape: [Double]
    let groups: [[Int]]

    init(_ s: HighsSettings, binHz: Double, half: Int) {
        func bin(_ f: Double) -> Int { min(half - 1, max(1, Int((f / binHz).rounded()))) }
        let referenceCenter = 2121.0
        let k0 = bin(s.crossLow)
        let k1 = bin(s.crossHigh)
        let kTop = bin(s.ceiling)
        self.k0 = k0
        self.kTop = kTop
        let kFade = bin(s.ceiling - 2000)
        referenceBins = bin(1500)..<bin(3000)
        let bins = Array(k0...kTop)
        order = bins.map { max(2, Int((Double($0) * binHz / s.sourceTop).rounded(.up))) }
        source = zip(bins, order).map { k, o in max(1, Int((Double(k) / Double(o)).rounded())) }
        crossfade = bins.map { k in
            guard k < k1 else { return 1 }
            return Float(0.5 - 0.5 * cos(.pi * Double(k - k0) / Double(max(1, k1 - k0))))
        }
        fade = bins.map { k in
            guard k > kFade else { return 1 }
            return Float(0.5 + 0.5 * cos(.pi * Double(k - kFade) / Double(max(1, kTop - kFade))))
        }
        let kneeOctaves = log2(s.kneeHz / referenceCenter)
        shape = bins.map { k in
            let octave = log2(Double(k) * binHz / referenceCenter)
            let below = min(octave, kneeOctaves), above = max(0, octave - kneeOctaves)
            return pow(10, ((s.slope + s.extraTilt) * below + (s.slopeAboveKnee + s.extraTilt) * above) / 10)
        }
        let order = order
        groups = Set(order).sorted().map { t in order.indices.filter { order[$0] == t } }
    }
}

func extendHighs(_ x: [Float], rate: Double, settings s: HighsSettings) -> [Float] {
    let stft = STFT(log2n: s.log2n, hopDivisor: s.hopDivisor)
    let half = stft.half
    let plan = HighsPlan(s, binHz: stft.binHz(rate: rate), half: half)
    let width = plan.kTop - plan.k0 + 1
    let amount = Float(pow(10, s.amountDB / 20))
    let balanceAlpha = 1 - exp(-stft.hopSeconds(rate: rate) / s.balanceSeconds)
    var rawAverage = [Double](repeating: 0, count: width)
    var warm = false
    var genR = [Float](repeating: 0, count: width), genI = genR, gain = genR
    var raw = [Double](repeating: 0, count: width), balance = raw

    return stft.process([x]) { _, spectra in
        let fr = spectra[0].re, fi = spectra[0].im
        let power = vDSP.add(vDSP.square(fr[0..<half]), vDSP.square(fi[0..<half]))
        let reference = Double(vDSP.mean(power[plan.referenceBins])) + 1e-20

        for i in 0..<width {
            let src = plan.source[i]
            let magnitude = sqrt(power[src])
            let phase = atan2(fi[src], fr[src]) * Float(plan.order[i])
            genR[i] = magnitude * cos(phase)
            genI[i] = magnitude * sin(phase)
            raw[i] = Double(genR[i] * genR[i] + genI[i] * genI[i])
        }
        if !warm {
            rawAverage = raw
            warm = raw.reduce(0, +) > 1e-12
        }
        for i in 0..<width { rawAverage[i] += balanceAlpha * (raw[i] - rawAverage[i]) }
        for group in plan.groups {
            let ratio = group.map { plan.shape[$0] / (rawAverage[$0] + 1e-20) }
            let mean = ratio.reduce(0, +) / Double(ratio.count)
            for (j, i) in group.enumerated() { balance[i] = min(10, max(0.1, ratio[j] / mean)) }
        }
        for i in 0..<width {
            let b = Float(sqrt(balance[i]))
            genR[i] *= b
            genI[i] *= b
        }
        for group in plan.groups {
            var generated = 0.0, target = 0.0
            for i in group {
                generated += Double(genR[i] * genR[i] + genI[i] * genI[i])
                target += reference * plan.shape[i]
            }
            let g = Float(min(pow(10, 1.5), sqrt(target / (generated + 1e-20))))
            for i in group { gain[i] = g * amount * plan.fade[i] * plan.crossfade[i] }
        }

        for i in 0..<width {
            let k = plan.k0 + i
            let keep = 1 - plan.crossfade[i]
            spectra[0].re[k] = keep * fr[k] + gain[i] * genR[i]
            spectra[0].im[k] = keep * fi[k] + gain[i] * genI[i]
        }
        vDSP.fill(&spectra[0].re[(plan.kTop + 1)...half], with: 0)
        vDSP.fill(&spectra[0].im[(plan.kTop + 1)...half], with: 0)
    }[0]
}

func runHighs(args: [String]) throws {
    guard args.count >= 2 else { throw CommandError.usage("revival highs <in> <out.wav> [amountDB] [extraTiltDBPerOctave] [crossoverHz]") }
    var s = HighsSettings()
    s.amountDB = try number(args, 2, default: s.amountDB)
    s.extraTilt = try number(args, 3, default: s.extraTilt)
    if args.count > 4 {
        let crossover = try number(args[4])
        s.crossLow = crossover - 400
        s.crossHigh = crossover + 400
        s.sourceTop = crossover
    }
    var audio = try readAudio(URL(fileURLWithPath: args[0]))
    audio.channels = audio.channels.map { extendHighs($0, rate: audio.rate, settings: s) }
    try writeAudio(audio, to: URL(fileURLWithPath: args[1]))
}
