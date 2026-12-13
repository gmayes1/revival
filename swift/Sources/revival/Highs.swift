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
    let bins: ClosedRange<Int>
    let referenceBins: Range<Int>
    let order: [Float]
    let sourceIndices: [UInt]
    let keep: [Float]
    let crossfade: [Float]
    let fade: [Float]
    let shape: [Double]
    let groups: [Range<Int>]
    let groupShape: [Double]

    init(_ s: HighsSettings, binHz: Double, half: Int) {
        func bin(_ f: Double) -> Int { min(half - 1, max(1, Int((f / binHz).rounded()))) }
        let referenceCenter = 2121.0
        let k0 = bin(s.crossLow)
        let k1 = bin(s.crossHigh)
        let kTop = bin(s.ceiling)
        let kFade = bin(s.ceiling - 2000)
        bins = k0...kTop
        referenceBins = bin(1500)..<bin(3000)
        let orders = bins.map { max(2, Int((Double($0) * binHz / s.sourceTop).rounded(.up))) }
        order = orders.map(Float.init)
        sourceIndices = zip(bins, orders).map { k, o in UInt(max(1, Int((Double(k) / Double(o)).rounded())) + 1) }
        crossfade = bins.map { k in
            guard k < k1 else { return 1 }
            return Float(0.5 - 0.5 * cos(.pi * Double(k - k0) / Double(max(1, k1 - k0))))
        }
        keep = vDSP.add(1, vDSP.negative(crossfade))
        fade = bins.map { k in
            guard k > kFade else { return 1 }
            return Float(0.5 + 0.5 * cos(.pi * Double(k - kFade) / Double(max(1, kTop - kFade))))
        }
        let kneeOctaves = log2(s.kneeHz / referenceCenter)
        shape = bins.map { k in
            let octave = log2(Double(k) * binHz / referenceCenter)
            let below = min(octave, kneeOctaves)
            let above = max(0, octave - kneeOctaves)
            return pow(10, ((s.slope + s.extraTilt) * below + (s.slopeAboveKnee + s.extraTilt) * above) / 10)
        }
        var groups: [Range<Int>] = []
        var start = 0
        for i in 1...orders.count where i == orders.count || orders[i] != orders[i - 1] {
            groups.append(start..<i)
            start = i
        }
        self.groups = groups
        let shape = shape
        groupShape = groups.map { vDSP.sum(shape[$0]) }
    }
}

func extendHighs(_ x: [Float], rate: Double, settings s: HighsSettings) -> [Float] {
    let stft = STFT(log2n: s.log2n, hopDivisor: s.hopDivisor)
    let half = stft.half
    let plan = HighsPlan(s, binHz: stft.binHz(rate: rate), half: half)
    let width = plan.bins.count
    let amount = Float(pow(10, s.amountDB / 20))
    let balanceAlpha = 1 - exp(-stft.hopSeconds(rate: rate) / s.balanceSeconds)
    var rawAverage = [Double](repeating: 0, count: width)
    var warm = false
    var balance = rawAverage
    var gain = [Float](repeating: 0, count: width)
    var sines = gain
    var cosines = gain

    return stft.process([x]) { _, spectra in
        let fr = spectra[0].re
        let fi = spectra[0].im
        let power = vDSP.add(vDSP.square(fr[0..<half]), vDSP.square(fi[0..<half]))
        let reference = Double(vDSP.mean(power[plan.referenceBins])) + 1e-20

        let magnitude = vForce.sqrt(vDSP.gather(power, indices: plan.sourceIndices))
        let phase = vDSP.multiply(
            vForce.atan2(
                x: vDSP.gather(fr, indices: plan.sourceIndices), y: vDSP.gather(fi, indices: plan.sourceIndices)),
            plan.order)
        vForce.sincos(phase, sinResult: &sines, cosResult: &cosines)
        var genR = vDSP.multiply(magnitude, cosines)
        var genI = vDSP.multiply(magnitude, sines)
        let raw = vDSP.floatToDouble(vDSP.add(vDSP.square(genR), vDSP.square(genI)))

        if !warm {
            rawAverage = raw
            warm = vDSP.sum(raw) > 1e-12
        }
        rawAverage = vDSP.add(rawAverage, vDSP.multiply(balanceAlpha, vDSP.subtract(raw, rawAverage)))
        let ratio = vDSP.divide(plan.shape, vDSP.add(1e-20, rawAverage))
        for group in plan.groups {
            balance.replaceSubrange(
                group, with: vDSP.clip(vDSP.divide(ratio[group], vDSP.mean(ratio[group])), to: 0.1...10))
        }
        let balanceGain = vDSP.doubleToFloat(vForce.sqrt(balance))
        genR = vDSP.multiply(genR, balanceGain)
        genI = vDSP.multiply(genI, balanceGain)

        let generatedPower = vDSP.floatToDouble(vDSP.add(vDSP.square(genR), vDSP.square(genI)))
        for (group, shapeSum) in zip(plan.groups, plan.groupShape) {
            let g = Float(min(pow(10, 1.5), sqrt(reference * shapeSum / (vDSP.sum(generatedPower[group]) + 1e-20))))
            gain.replaceSubrange(
                group, with: vDSP.multiply(vDSP.multiply(g * amount, plan.fade[group]), plan.crossfade[group]))
        }

        spectra[0].re.replaceSubrange(
            plan.bins, with: vDSP.add(vDSP.multiply(plan.keep, fr[plan.bins]), vDSP.multiply(gain, genR)))
        spectra[0].im.replaceSubrange(
            plan.bins, with: vDSP.add(vDSP.multiply(plan.keep, fi[plan.bins]), vDSP.multiply(gain, genI)))
        vDSP.fill(&spectra[0].re[(plan.bins.upperBound + 1)...half], with: 0)
        vDSP.fill(&spectra[0].im[(plan.bins.upperBound + 1)...half], with: 0)
    }[0]
}

func runHighs(args: [String]) throws {
    guard args.count >= 2 else {
        throw CommandError.usage("revival highs <in> <out.wav> [amountDB] [extraTiltDBPerOctave] [crossoverHz]")
    }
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
