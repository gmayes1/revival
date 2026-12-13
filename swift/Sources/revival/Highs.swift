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

func extendHighs(_ x: [Float], rate: Double, settings s: HighsSettings) -> [Float] {
    let fft = CFFT(log2n: s.log2n)
    let n = fft.n
    let hop = n / s.hopDivisor
    let half = n / 2
    let window = periodicHann(n)
    let norm = Float(n) * Float(s.hopDivisor) * 0.375
    let binHz = rate / Double(n)
    func bin(_ f: Double) -> Int { min(half - 1, max(1, Int((f / binHz).rounded()))) }
    let refRange = bin(1500)..<bin(3000)
    let refCenter = 2121.0
    let k0 = bin(s.crossLow)
    let k1 = bin(s.crossHigh)
    let kTop = bin(s.ceiling)
    let kFade = bin(s.ceiling - 2000)
    let order = (k0...kTop).map { k -> Int in max(2, Int((Double(k) * binHz / s.sourceTop).rounded(.up))) }
    let source = (k0...kTop).enumerated().map { i, k in max(1, Int((Double(k) / Double(order[i])).rounded())) }
    let mix = (k0...kTop).map { k -> Float in
        if k >= k1 { return 1 }
        let t = Double(k - k0) / Double(max(1, k1 - k0))
        return Float(0.5 - 0.5 * cos(.pi * t))
    }
    let fade = (k0...kTop).map { k -> Float in
        if k <= kFade { return 1 }
        let t = Double(k - kFade) / Double(max(1, kTop - kFade))
        return Float(0.5 + 0.5 * cos(.pi * t))
    }
    let kneeOctaves = log2(s.kneeHz / refCenter)
    let shape = (k0...kTop).map { k -> Double in
        let o = log2(Double(k) * binHz / refCenter)
        let below = min(o, kneeOctaves), above = max(0, o - kneeOctaves)
        return pow(10, ((s.slope + s.extraTilt) * below + (s.slopeAboveKnee + s.extraTilt) * above) / 10)
    }
    let groups = Set(order).sorted().map { t in (0..<order.count).filter { order[$0] == t } }
    let amount = Float(pow(10, s.amountDB / 20))

    let balanceAlpha = 1 - exp(-Double(hop) / rate / s.balanceSeconds)
    var rawAverage = [Double](repeating: 0, count: kTop - k0 + 1)
    var warm = false
    var out = [Float](repeating: 0, count: x.count + n)
    let padded = [Float](repeating: 0, count: n) + x + [Float](repeating: 0, count: n)
    var re = [Float](repeating: 0, count: n), im = re
    var fr = re, fi = re
    var yr = re, yi = re
    var frame = 0
    while frame * hop + n <= padded.count {
        let start = frame * hop
        vDSP.multiply(padded[start..<start + n], window, result: &re)
        re = Array(re[half..<n] + re[0..<half])
        vDSP.fill(&im, with: 0)
        fft.run(re, im, &fr, &fi, inverse: false)
        let power = vDSP.add(vDSP.square(fr[0..<half]), vDSP.square(fi[0..<half]))
        let ref = Double(vDSP.mean(power[refRange])) + 1e-20

        var genR = [Float](repeating: 0, count: kTop - k0 + 1), genI = genR
        for i in 0..<genR.count {
            let src = source[i]
            let mag = sqrt(power[src])
            let phase = atan2(fi[src], fr[src]) * Float(order[i])
            genR[i] = mag * cos(phase)
            genI[i] = mag * sin(phase)
        }
        var raw = [Double](repeating: 0, count: genR.count)
        for i in 0..<genR.count { raw[i] = Double(genR[i] * genR[i] + genI[i] * genI[i]) }
        if !warm { rawAverage = raw; warm = raw.reduce(0, +) > 1e-12 }
        for i in 0..<raw.count { rawAverage[i] += balanceAlpha * (raw[i] - rawAverage[i]) }
        var balance = [Double](repeating: 1, count: genR.count)
        for idx in groups {
            let ratio = idx.map { shape[$0] / (rawAverage[$0] + 1e-20) }
            let mean = ratio.reduce(0, +) / Double(ratio.count)
            for (j, i) in idx.enumerated() { balance[i] = min(10, max(0.1, ratio[j] / mean)) }
        }
        for i in 0..<genR.count {
            let b = Float(sqrt(balance[i]))
            genR[i] *= b; genI[i] *= b
        }
        var gain = [Float](repeating: 0, count: genR.count)
        for idx in groups {
            var raw = 0.0, target = 0.0
            for i in idx {
                raw += Double(genR[i] * genR[i] + genI[i] * genI[i])
                target += ref * shape[i]
            }
            let g = Float(min(pow(10, 1.5), sqrt(target / (raw + 1e-20))))
            for i in idx { gain[i] = g * amount * fade[i] * mix[i] }
        }

        yr = fr; yi = fi
        for i in 0..<genR.count {
            let k = k0 + i
            let keep = 1 - mix[i]
            yr[k] = keep * fr[k] + gain[i] * genR[i]
            yi[k] = keep * fi[k] + gain[i] * genI[i]
        }
        for k in (kTop + 1)..<half { yr[k] = 0; yi[k] = 0 }
        yr[half] = 0; yi[half] = 0
        for k in 1..<half { yr[n - k] = yr[k]; yi[n - k] = -yi[k] }
        fft.run(yr, yi, &re, &im, inverse: true)
        re = Array(re[half..<n] + re[0..<half])
        vDSP.multiply(re, window, result: &re)
        vDSP.multiply(1 / norm, re, result: &re)
        let outStart = start - n
        for j in 0..<n where outStart + j >= 0 && outStart + j < out.count {
            out[outStart + j] += re[j]
        }
        frame += 1
    }
    return Array(out[0..<x.count])
}

func runHighs(args: [String]) throws {
    guard args.count >= 2 else { throw CommandError.usage("revival highs <in> <out.wav> [amountDB] [extraTiltDBPerOctave] [crossoverHz]") }
    var s = HighsSettings()
    if args.count > 2 { s.amountDB = try number(args[2]) }
    if args.count > 3 { s.extraTilt = try number(args[3]) }
    if args.count > 4 {
        let c = try number(args[4])
        s.crossLow = c - 400; s.crossHigh = c + 400; s.sourceTop = c
    }
    var audio = try readAudio(URL(fileURLWithPath: args[0]))
    audio.ch = audio.ch.map { extendHighs($0, rate: audio.rate, settings: s) }
    try writeAudio(audio, URL(fileURLWithPath: args[1]))
}
