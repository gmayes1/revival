import Accelerate
import Configuration
import Foundation

func zeroPadded(_ x: [Float], to count: Int) -> [Float] {
    x + [Float](repeating: 0, count: count - x.count)
}

func crossSpectrum(_ ar: [Float], _ ai: [Float], _ br: [Float], _ bi: [Float], phaseOnly: Bool) -> (
    re: [Float], im: [Float]
) {
    var re = vDSP.add(vDSP.multiply(ar, br), vDSP.multiply(ai, bi))
    var im = vDSP.subtract(vDSP.multiply(ar, bi), vDSP.multiply(ai, br))
    if phaseOnly {
        let magnitude = vDSP.add(1e-12, vForce.sqrt(vDSP.add(vDSP.square(re), vDSP.square(im))))
        re = vDSP.divide(re, magnitude)
        im = vDSP.divide(im, magnitude)
    }
    return (re, im)
}

func crossCorrelate(_ a: [Float], _ b: [Float], phat: Bool) -> [Float] {
    let fft = ComplexFFT(log2n: Int(ceil(log2(Double(a.count + b.count)))))
    let n = fft.count
    let zero = [Float](repeating: 0, count: n)
    var ar = zero
    var ai = zero
    var br = zero
    var bi = zero
    fft.forward(zeroPadded(a, to: n), zero, re: &ar, im: &ai)
    fft.forward(zeroPadded(b, to: n), zero, re: &br, im: &bi)
    let cross = crossSpectrum(ar, ai, br, bi, phaseOnly: phat)
    var out = zero
    var scratch = zero
    fft.inverse(cross.re, cross.im, re: &out, im: &scratch)
    return vDSP.multiply(1 / Float(n), out)
}

enum FilterResponse {
    case highpass, lowpass
}

struct Biquad {
    let b: (Double, Double, Double)
    let a: (Double, Double)

    init(_ response: FilterResponse, frequency: Double, rate: Double, q: Double = 0.7071) {
        let w = 2 * Double.pi * frequency / rate
        let alpha = sin(w) / (2 * q)
        let c = cos(w)
        let a0 = 1 + alpha
        let numerator =
            switch response {
            case .highpass: ((1 + c) / 2, -(1 + c), (1 + c) / 2)
            case .lowpass: ((1 - c) / 2, 1 - c, (1 - c) / 2)
            }
        b = (numerator.0 / a0, numerator.1 / a0, numerator.2 / a0)
        a = (-2 * c / a0, (1 - alpha) / a0)
    }

    func apply(_ x: [Float]) -> [Float] {
        var y = [Float](repeating: 0, count: x.count)
        var x1 = 0.0
        var x2 = 0.0
        var y1 = 0.0
        var y2 = 0.0
        for i in x.indices {
            let xi = Double(x[i])
            let yi = b.0 * xi + b.1 * x1 + b.2 * x2 - a.0 * y1 - a.1 * y2
            x2 = x1
            x1 = xi
            y2 = y1
            y1 = yi
            y[i] = Float(yi)
        }
        return y
    }
}

func onsetEnvelope(_ x: [Float], rate: Double) -> [Float] {
    let filters = [
        Biquad(.highpass, frequency: 200, rate: rate), Biquad(.highpass, frequency: 200, rate: rate),
        Biquad(.lowpass, frequency: 4000, rate: rate), Biquad(.lowpass, frequency: 4000, rate: rate),
    ]
    let y = filters.reduce(x) { $1.apply($0) }
    let block = Int(rate / 100)
    let m = y.count / block
    let energy = (0..<m).map { log(vDSP.meanSquare(y[$0 * block..<($0 + 1) * block]) + 1e-9) }
    var prefix = [Float](repeating: 0, count: m + 1)
    for i in 0..<m { prefix[i + 1] = prefix[i] + energy[i] }
    var d = [Float](repeating: 0, count: m)
    var previous: Float = 0
    for i in 0..<m {
        let lo = max(0, i - 50)
        let hi = min(m, i + 51)
        let v = energy[i] - (prefix[hi] - prefix[lo]) / Float(hi - lo)
        d[i] = max(0, v - previous)
        previous = v
    }
    let mean = vDSP.mean(d)
    vDSP.add(-mean, d, result: &d)
    let deviation = sqrt(vDSP.meanSquare(d)) + 1e-9
    vDSP.multiply(1 / deviation, d, result: &d)
    return d
}

func stretch(_ e: [Float], ratio: Double) -> [Float] {
    let n = Int(Double(e.count - 1) / ratio)
    return (0..<n).map { i in
        let p = Double(i) * ratio
        let k = Int(p)
        let f = Float(p - Double(k))
        return e[k] * (1 - f) + e[min(k + 1, e.count - 1)] * f
    }
}

package func locate(ref: [Float], src: [Float], rate: Double, ratioRange: ClosedRange<Double> = 0.985...1.015) -> (
    offset: Double, ratio: Double, score: Float
) {
    let referenceEnvelope = onsetEnvelope(ref, rate: rate)
    let sourceEnvelope = onsetEnvelope(src, rate: rate)
    func scan(_ ratios: some Sequence<Double>) -> (offset: Double, ratio: Double, score: Float) {
        var best = (offset: 0.0, ratio: 1.0, score: -Float.infinity)
        for ratio in ratios {
            let stretched = stretch(sourceEnvelope, ratio: ratio)
            let valid = Array(crossCorrelate(referenceEnvelope, stretched, phat: false)[0..<stretched.count])
            let (i, peak) = vDSP.indexOfMaximum(valid)
            let score = peak / (vDSP.meanMagnitude(valid) + 1e-9)
            if score > best.score { best = (Double(i) * ratio, ratio, score) }
        }
        return best
    }
    let coarse = scan(stride(from: ratioRange.lowerBound, through: ratioRange.upperBound, by: 0.0005))
    let fine = scan(stride(from: coarse.ratio - 0.0005, through: coarse.ratio + 0.0005, by: 0.00005))
    return (fine.offset * Double(Int(rate / 100)), fine.ratio, fine.score)
}

struct DelayTrack {
    var times: [Int] = []
    var delays: [Double] = []
    var confidence: [Float] = []

    mutating func append(time: Int, delay: Double, confidence value: Float) {
        times.append(time)
        delays.append(delay)
        confidence.append(value)
    }
}

func trackDelay(
    ref: [Float], src: [Float], offset: Double, ratio: Double, rate: Double, window: Int = 1 << 15, hop: Int = 11025,
    search: Int = 1500
) -> DelayTrack {
    let fft = ComplexFFT(log2n: Int(log2(Double(window))))
    let n = window
    let hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let zero = [Float](repeating: 0, count: n)
    let loBin = Int(150 / rate * Double(n))
    let hiBin = Int(3500 / rate * Double(n))
    let band = (0..<n).map { k -> Float in
        let folded = k <= n / 2 ? k : n - k
        return folded < loBin || folded > hiBin ? 0 : 1
    }
    let noiseLags = Array(stride(from: search + 200, to: n / 2, by: 7))
    var track = DelayTrack()
    var ar = zero
    var ai = zero
    var br = zero
    var bi = zero
    var cr = zero
    var ci = zero
    var t = 0
    while t + n <= ref.count {
        defer { t += hop }
        let predicted = offset + (ratio - 1) * Double(t + n / 2)
        let s0 = t + Int(predicted.rounded())
        guard s0 >= 0, s0 + n <= src.count else {
            track.append(time: t + n / 2, delay: predicted, confidence: 0)
            continue
        }
        fft.forward(vDSP.multiply(hann, ref[t..<t + n]), zero, re: &ar, im: &ai)
        fft.forward(vDSP.multiply(hann, src[s0..<s0 + n]), zero, re: &br, im: &bi)
        let cross = crossSpectrum(ar, ai, br, bi, phaseOnly: true)
        fft.inverse(vDSP.multiply(cross.re, band), vDSP.multiply(cross.im, band), re: &cr, im: &ci)
        func at(_ lag: Int) -> Float { cr[lag >= 0 ? lag : n + lag] }
        let lags = Array(cr[(n - search)...]) + Array(cr[0...search])
        let (peakIndex, peak) = vDSP.indexOfMaximum(lags)
        let best = Int(peakIndex) - search
        let y0 = at(best - 1)
        let y1 = at(best)
        let y2 = at(best + 1)
        let denominator = y0 - 2 * y1 + y2
        let fraction = denominator == 0 ? 0 : Double(0.5 * (y0 - y2) / denominator)
        let noise = noiseLags.reduce(Float(0)) { $0 + abs(cr[$1]) } / Float(noiseLags.count)
        track.append(time: t + n / 2, delay: Double(s0 - t + best) + fraction, confidence: peak / (noise + 1e-12))
    }
    return track
}

func smoothTrack(_ tr: DelayTrack, minConfidence: Float) -> (delays: [Double], valid: [Bool]) {
    let m = tr.delays.count
    var valid = tr.confidence.map { $0 >= minConfidence }
    var cleaned = tr.delays
    for i in 0..<m where valid[i] {
        var neigh: [Double] = []
        for j in max(0, i - 6)...min(m - 1, i + 6) where valid[j] { neigh.append(tr.delays[j]) }
        neigh.sort()
        let med = neigh[neigh.count / 2]
        if abs(tr.delays[i] - med) > 60 { valid[i] = false } else { cleaned[i] = med }
    }
    var out = cleaned
    let idx = (0..<m).filter { valid[$0] }
    if idx.isEmpty { return (out, valid) }
    for i in 0..<m where !valid[i] {
        let prev = idx.last { $0 < i }
        let next = idx.first { $0 > i }
        switch (prev, next) {
        case (let p?, let n?): out[i] = cleaned[p] + (cleaned[n] - cleaned[p]) * Double(i - p) / Double(n - p)
        case (let p?, nil): out[i] = cleaned[p]
        case (nil, let n?): out[i] = cleaned[n]
        default: break
        }
    }
    var smooth = out
    for i in 0..<m {
        var s = 0.0
        var c = 0.0
        for j in max(0, i - 4)...min(m - 1, i + 4) {
            s += out[j]
            c += 1
        }
        smooth[i] = s / c
    }
    return (smooth, valid)
}

func sincTable(taps: Int, phases: Int) -> [[Float]] {
    (0..<phases).map { p in
        let frac = Double(p) / Double(phases)
        var h = (0..<taps).map { k -> Float in
            let x = Double(k - taps / 2 + 1) - frac
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            let w =
                0.42 - 0.5 * cos(2 * Double.pi * (Double(k) + 1 - frac) / Double(taps)) + 0.08
                * cos(4 * Double.pi * (Double(k) + 1 - frac) / Double(taps))
            return Float(sinc * w)
        }
        let s = vDSP.sum(h)
        vDSP.multiply(1 / s, h, result: &h)
        return h
    }
}

func applyDelay(_ src: [Float], times: [Int], delays: [Double], count: Int, table: [[Float]]) -> [Float] {
    let taps = table[0].count
    let phases = table.count
    var out = [Float](repeating: 0, count: count)
    var segment = 0
    for i in 0..<count {
        while segment + 1 < times.count && times[segment + 1] <= i { segment += 1 }
        let delay =
            if i <= times[0] {
                delays[0]
            } else if segment + 1 >= times.count {
                delays[times.count - 1]
            } else {
                delays[segment] + (delays[segment + 1] - delays[segment]) * Double(i - times[segment])
                    / Double(times[segment + 1] - times[segment])
            }
        let position = Double(i) + delay
        let whole = Int(floor(position))
        let phase = min(phases - 1, Int((position - Double(whole)) * Double(phases)))
        let base = whole - taps / 2 + 1
        guard base >= 0, base + taps <= src.count else { continue }
        out[i] = vDSP.dot(src[base..<base + taps], table[phase])
    }
    return out
}

func validityMask(times: [Int], valid: [Bool], count: Int) -> [Bool] {
    var mask = [Bool](repeating: false, count: count)
    for (i, t) in times.enumerated() where valid[i] {
        let lo = max(0, t - 11025)
        let hi = min(count, t + 11025)
        if lo < hi { for k in lo..<hi { mask[k] = true } }
    }
    return mask
}

package struct Channel {
    let tape: Int
    let samples: [Float]
    let mask: [Bool]

    package init(tape: Int, samples: [Float], mask: [Bool]) {
        self.tape = tape
        self.samples = samples
        self.mask = mask
    }
}

private struct CrossSpectra {
    let count: Int
    let bins: Int
    var re: [[Float]]
    var im: [[Float]]

    init(count: Int, bins: Int) {
        self.count = count
        self.bins = bins
        re = [[Float]](repeating: [Float](repeating: 0, count: bins), count: count * count)
        im = re
    }

    func power(_ i: Int) -> [Float] { re[i * count + i] }

    func cross(_ a: Int, _ b: Int) -> (re: [Float], im: [Float]) {
        a <= b ? (re[a * count + b], im[a * count + b]) : (re[b * count + a], vDSP.negative(im[b * count + a]))
    }

    mutating func update(_ xr: [[Float]], _ xi: [[Float]], alpha: Float) {
        for i in 0..<count {
            for j in i..<count {
                let frameRe = vDSP.add(
                    vDSP.multiply(xr[i][0..<bins], xr[j][0..<bins]), vDSP.multiply(xi[i][0..<bins], xi[j][0..<bins]))
                let frameIm = vDSP.subtract(
                    vDSP.multiply(xi[i][0..<bins], xr[j][0..<bins]), vDSP.multiply(xr[i][0..<bins], xi[j][0..<bins]))
                let k = i * count + j
                re[k] = vDSP.add(vDSP.multiply(alpha, re[k]), vDSP.multiply(1 - alpha, frameRe))
                im[k] = vDSP.add(vDSP.multiply(alpha, im[k]), vDSP.multiply(1 - alpha, frameIm))
            }
        }
    }

    func coherentMagnitude(_ a: Int, _ b: Int, bias: Float) -> [Float] {
        let (i, j) = a <= b ? (a, b) : (b, a)
        let k = i * count + j
        let raw = vForce.sqrt(vDSP.add(vDSP.square(re[k]), vDSP.square(im[k])))
        let scale = vDSP.add(1e-20, vForce.sqrt(vDSP.multiply(power(i), power(j))))
        let excess = vDSP.add(-bias, vDSP.divide(raw, scale))
        let gamma = vDSP.threshold(
            vDSP.divide(excess, [Float](repeating: 1 - bias, count: bins)), to: 0, with: .zeroFill)
        return vDSP.add(vDSP.multiply(gamma, scale), vDSP.multiply(1e-20, scale))
    }
}

private func median(_ columns: [[Float]]) -> [Float] {
    var sorted = columns
    for pass in 0..<sorted.count {
        for k in 0..<(sorted.count - 1 - pass) {
            let low = vDSP.minimum(sorted[k], sorted[k + 1])
            sorted[k + 1] = vDSP.maximum(sorted[k], sorted[k + 1])
            sorted[k] = low
        }
    }
    return sorted[sorted.count / 2]
}

package func coherentCombine(channels: [Channel], refIndex: Int, rate: Double, tau: Double, floorDB: Float) -> (
    direct: [Float], residual: [[Float]], snr: [Float]
) {
    let fft = ComplexFFT(log2n: 12)
    let n = fft.count
    let hop = n / 4
    let half = n / 2
    let bins = half + 1
    let count = channels[0].samples.count
    let m = channels.count
    let hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let hannSquared = vDSP.square(hann)
    let size = [Float](repeating: Float(n), count: n)
    let alpha = Float(exp(-Double(hop) / rate / tau))
    let bias = 0.886 * sqrt((1 - alpha) / (1 + alpha)) * 1.5
    let floorGain = [Float](repeating: pow(10, floorDB / 20), count: bins)
    let pairs = (0..<m).map { i in
        (0..<m).flatMap { j in
            channels[j].tape == channels[i].tape
                ? [] : ((j + 1)..<m).filter { channels[$0].tape != channels[i].tape }.map { (j, $0) }
        }
    }
    let zero = [Float](repeating: 0, count: n)
    let zeroBins = [Float](repeating: 0, count: bins)
    var spectra = CrossSpectra(count: m, bins: bins)
    var direct = [Float](repeating: 0, count: count + n)
    var residual = [[Float]](repeating: [Float](repeating: 0, count: count + n), count: m)
    var norm = [Float](repeating: 0, count: count + n)
    var xr = [[Float]](repeating: zero, count: m)
    var xi = xr
    var fullRe = zero
    var fullIm = zero
    var outRe = zero
    var outIm = zero
    var snrSum = zeroBins
    var frames = 0

    func synthesize(_ re: [Float], _ im: [Float], start: Int, into out: inout [Float]) {
        fullRe.replaceSubrange(0..<bins, with: re[0..<bins])
        fullIm.replaceSubrange(0..<bins, with: im[0..<bins])
        fullRe.replaceSubrange((half + 1)..<n, with: re[1..<half])
        fullIm.replaceSubrange((half + 1)..<n, with: vDSP.negative(im[1..<half]))
        vDSP.reverse(&fullRe[(half + 1)..<n])
        vDSP.reverse(&fullIm[(half + 1)..<n])
        fft.inverse(fullRe, fullIm, re: &outRe, im: &outIm)
        let previous = Array(out[start..<start + n])
        vDSP.add(previous, vDSP.divide(vDSP.multiply(outRe, hann), size), result: &out[start..<start + n])
    }

    let padded = channels.map { zeroPadded($0.samples, to: count + n) }
    var start = 0
    while start < count {
        let active = channels.map { $0.mask[min(start + n / 2, count - 1)] }
        for c in 0..<m {
            fft.forward(vDSP.multiply(hann, padded[c][start..<start + n]), zero, re: &xr[c], im: &xi[c])
        }
        spectra.update(xr, xi, alpha: alpha)
        var coherent: [Int: [Float]] = [:]
        func magnitude(_ a: Int, _ b: Int) -> [Float] {
            let key = min(a, b) * m + max(a, b)
            if let cached = coherent[key] { return cached }
            let value = spectra.coherentMagnitude(a, b, bias: bias)
            coherent[key] = value
            return value
        }

        var numeratorRe = zeroBins
        var numeratorIm = zeroBins
        var denominator = zeroBins
        var signalSum = zeroBins
        var signalCount = 0
        var weightRe = [[Float]](repeating: zeroBins, count: m)
        var weightIm = weightRe
        for i in 0..<m where active[i] {
            let own = spectra.power(i)
            let usable = pairs[i].filter { j, l in active[j] && active[l] && channels[j].tape != channels[l].tape }
            let estimate: [Float]
            if !usable.isEmpty {
                var logSum = zeroBins
                for (j, l) in usable {
                    let ratio = vDSP.divide(
                        vDSP.multiply(magnitude(i, j), magnitude(i, l)), vDSP.add(1e-20, magnitude(j, l)))
                    logSum = vDSP.add(logSum, vForce.log(vDSP.add(1e-20, ratio)))
                }
                estimate = vForce.exp(vDSP.divide(logSum, [Float](repeating: Float(usable.count), count: bins)))
            } else {
                let others = (0..<m).filter { active[$0] && channels[$0].tape != channels[i].tape }
                guard !others.isEmpty else { continue }
                let gains = others.map { j in
                    vDSP.divide(magnitude(i, j), vDSP.add(1e-20, vForce.sqrt(vDSP.multiply(own, spectra.power(j)))))
                }
                estimate = vDSP.multiply(own, median(gains))
            }
            let signal = vDSP.minimum(estimate, vDSP.multiply(0.98, own))
            let noise = vDSP.add(1e-12, vDSP.maximum(vDSP.subtract(own, signal), vDSP.multiply(0.02, own)))
            let amplitude = vForce.sqrt(signal)
            if i == refIndex {
                weightRe[i] = amplitude
                weightIm[i] = vDSP.multiply(amplitude, zeroBins)
            } else {
                let cross = spectra.cross(refIndex, i)
                let crossMagnitude = vDSP.add(
                    1e-20, vForce.sqrt(vDSP.add(vDSP.square(cross.re), vDSP.square(cross.im))))
                weightRe[i] = vDSP.multiply(amplitude, vDSP.divide(cross.re, crossMagnitude))
                weightIm[i] = vDSP.multiply(amplitude, vDSP.divide(vDSP.negative(cross.im), crossMagnitude))
            }
            let projectedRe = vDSP.add(
                vDSP.multiply(weightRe[i], xr[i][0..<bins]), vDSP.multiply(weightIm[i], xi[i][0..<bins]))
            let projectedIm = vDSP.subtract(
                vDSP.multiply(weightRe[i], xi[i][0..<bins]), vDSP.multiply(weightIm[i], xr[i][0..<bins]))
            numeratorRe = vDSP.add(numeratorRe, vDSP.divide(projectedRe, noise))
            numeratorIm = vDSP.add(numeratorIm, vDSP.divide(projectedIm, noise))
            denominator = vDSP.add(denominator, vDSP.divide(signal, noise))
            signalSum = vDSP.add(signalSum, signal)
            signalCount += 1
        }

        let zr = vDSP.divide(numeratorRe, denominator)
        let zi = vDSP.divide(numeratorIm, denominator)
        let g = vDSP.maximum(vDSP.divide(denominator, vDSP.add(1, denominator)), floorGain)
        let c = vDSP.multiply(
            vForce.sqrt(vDSP.divide(signalSum, [Float](repeating: Float(signalCount), count: bins))), g)
        var yr = vDSP.multiply(c, zr)
        var yi = vDSP.multiply(c, zi)
        snrSum = vDSP.add(snrSum, denominator)
        var rr = (0..<m).map { i in
            vDSP.subtract(
                xr[i][0..<bins],
                vDSP.multiply(g, vDSP.subtract(vDSP.multiply(weightRe[i], zr), vDSP.multiply(weightIm[i], zi))))
        }
        var ri = (0..<m).map { i in
            vDSP.subtract(
                xi[i][0..<bins],
                vDSP.multiply(g, vDSP.add(vDSP.multiply(weightRe[i], zi), vDSP.multiply(weightIm[i], zr))))
        }
        if vDSP.minimum(denominator) <= 0 {
            for k in denominator.indices where denominator[k] <= 0 {
                yr[k] = xr[refIndex][k]
                yi[k] = xi[refIndex][k]
                for i in 0..<m {
                    rr[i][k] = 0
                    ri[i][k] = 0
                }
            }
        }
        synthesize(yr, yi, start: start, into: &direct)
        for i in 0..<m { synthesize(rr[i], ri[i], start: start, into: &residual[i]) }
        let previousNorm = Array(norm[start..<start + n])
        vDSP.add(previousNorm, hannSquared, result: &norm[start..<start + n])
        frames += 1
        start += hop
    }
    if let first = norm[0..<count].firstIndex(where: { $0 > 1e-6 }),
        let last = norm[0..<count].lastIndex(where: { $0 > 1e-6 })
    {
        let covered = first...last
        precondition(vDSP.minimum(norm[covered]) > 1e-6, "overlap-add coverage has a gap")
        direct.replaceSubrange(covered, with: vDSP.divide(direct[covered], norm[covered]))
        for i in 0..<m { residual[i].replaceSubrange(covered, with: vDSP.divide(residual[i][covered], norm[covered])) }
    }
    return (
        Array(direct[0..<count]), residual.map { Array($0[0..<count]) },
        vDSP.divide(snrSum, [Float](repeating: Float(max(frames, 1)), count: bins))
    )
}

func runMatrix(args: [String]) throws {
    guard args.count >= 5 else {
        throw CommandError.usage("revival matrix <outDir> <ref> <refStart> <seconds> <source>...")
    }
    let outDir = URL(fileURLWithPath: args[0])
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let ref = try readAudio(URL(fileURLWithPath: args[1]), start: try number(args[2]), duration: try number(args[3]))
    let sources = args.dropFirst(4).map { URL(fileURLWithPath: $0) }
    let config = ConfigReader(provider: EnvironmentVariablesProvider())
    let tau = try number(config.string(forKey: "matrix.tau", default: "0.25"))
    let floorDB = Float(try number(config.string(forKey: "matrix.floor", default: "-18")))
    let rate = ref.rate
    let refMono = ref.mono
    let table = sincTable(taps: 32, phases: 1024)
    var channels = ref.channels.map {
        Channel(tape: 0, samples: $0, mask: [Bool](repeating: true, count: ref.frameCount))
    }
    for (index, url) in sources.enumerated() {
        let tape = index + 1
        let name = url.lastPathComponent
        let src = try readAudio(url)
        try requireRate(rate, of: src, name)
        let srcMono = src.mono
        let (offset, ratio, score) = locate(ref: refMono, src: srcMono, rate: rate)
        printError(String(format: "%@: located %.2f s, ratio %.5f, score %.1f", name, offset / rate, ratio, score))
        guard score > 15 else { continue }
        let track = trackDelay(ref: refMono, src: srcMono, offset: offset, ratio: ratio, rate: rate)
        let (delays, valid) = smoothTrack(track, minConfidence: 8)
        let validFraction = Double(valid.count { $0 }) / Double(max(valid.count, 1))
        let whole = Double(Int(offset))
        printError(
            String(
                format: "%@: offset %.2f s, locate confidence %.2f, valid %.0f%%, drift %.1f..%.1f samples", name,
                whole / rate, score, validFraction * 100, (delays.min() ?? 0) - whole, (delays.max() ?? 0) - whole))
        guard validFraction > 0.3 else { continue }
        let mask = validityMask(times: track.times, valid: valid, count: ref.frameCount)
        let rows = track.times.indices.map { i in
            String(
                format: "%.2f,%.2f,%.2f,%.1f,%d", Double(track.times[i]) / rate, delays[i] - whole,
                track.delays[i] - whole, track.confidence[i], valid[i] ? 1 : 0)
        }
        try (["t_s,delay,raw_delay,conf,valid"] + rows).joined(separator: "\n").write(
            to: outDir.appending(path: "track_\(tape).csv"), atomically: true, encoding: .utf8)
        let aligned = src.channels.map {
            applyDelay($0, times: track.times, delays: delays, count: ref.frameCount, table: table)
        }
        try writeAudio(Audio(channels: aligned, rate: rate), to: outDir.appending(path: "aligned_\(tape).wav"))
        guard let first = aligned.first, let last = aligned.last else { continue }
        let correlation = vDSP.dot(first, last) / (sqrt(vDSP.sumOfSquares(first) * vDSP.sumOfSquares(last)) + 1e-12)
        if aligned.count == 1 || correlation > 0.97 {
            channels.append(Channel(tape: tape, samples: vDSP.multiply(0.5, vDSP.add(first, last)), mask: mask))
        } else {
            channels += aligned.map { Channel(tape: tape, samples: $0, mask: mask) }
        }
    }
    let (direct, residual, snr) = coherentCombine(
        channels: channels, refIndex: 0, rate: rate, tau: tau, floorDB: floorDB)
    try writeAudio(Audio(channels: [direct, direct], rate: rate), to: outDir.appending(path: "direct.wav"))
    try writeAudio(
        Audio(channels: Array(residual.prefix(min(2, ref.channels.count))), rate: rate),
        to: outDir.appending(path: "room.wav"))
    let binHz = rate / 4096
    let bands = [(60.0, 250.0), (250, 1000), (1000, 2500), (2500, 4500), (4500, 8000), (8000, 16000)].map { lo, hi in
        String(format: " %.0f-%.0f:%.1f", lo, hi, 10 * log10(vDSP.mean(snr[Int(lo / binHz)..<Int(hi / binHz)]) + 1e-9))
    }
    print("mean coherent SNR by band (dB):" + bands.joined())
    print("channels: \(channels.count) from \(Set(channels.map(\.tape)).count) tapes")
}
