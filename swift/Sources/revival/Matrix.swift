import AVFoundation
import Accelerate
import Foundation

struct Audio {
    var ch: [[Float]]
    let rate: Double
    var count: Int { ch[0].count }
    var mono: [Float] {
        var m = [Float](repeating: 0, count: count)
        for c in ch { vDSP.add(m, c, result: &m) }
        vDSP.multiply(1 / Float(ch.count), m, result: &m)
        return m
    }
}

func readAudio(_ url: URL, start: Double = 0, duration: Double? = nil) throws -> Audio {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let first = AVAudioFramePosition(max(0, start) * format.sampleRate)
    let total = file.length - first
    let frames = AVAudioFrameCount(duration.map { min(Int64($0 * format.sampleRate), total) } ?? total)
    file.framePosition = first
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw CocoaError(.fileReadUnknown) }
    try file.read(into: buffer, frameCount: frames)
    let n = Int(buffer.frameLength)
    let chans = (0..<Int(format.channelCount)).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: n)) }
    return Audio(ch: chans, rate: format.sampleRate)
}

func writeAudio(_ a: Audio, _ url: URL) throws {
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: a.rate, AVNumberOfChannelsKey: a.ch.count, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]
    let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(a.count))!
    buffer.frameLength = AVAudioFrameCount(a.count)
    for (i, c) in a.ch.enumerated() { buffer.floatChannelData![i].update(from: c, count: a.count) }
    try file.write(from: buffer)
}

final class CFFT {
    let n: Int
    let fwd: vDSP.DiscreteFourierTransform<Float>
    let inv: vDSP.DiscreteFourierTransform<Float>
    init(log2n: Int) {
        n = 1 << log2n
        fwd = try! vDSP.DiscreteFourierTransform(count: n, direction: .forward, transformType: .complexComplex, ofType: Float.self)
        inv = try! vDSP.DiscreteFourierTransform(count: n, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
    }
    func run(_ re: [Float], _ im: [Float], _ ore: inout [Float], _ oim: inout [Float], inverse: Bool) {
        (inverse ? inv : fwd).transform(inputReal: re, inputImaginary: im, outputReal: &ore, outputImaginary: &oim)
    }
}

func crossCorrelate(_ a: [Float], _ b: [Float], phat: Bool) -> [Float] {
    let log2n = Int(ceil(log2(Double(a.count + b.count))))
    let f = CFFT(log2n: log2n)
    let n = f.n
    let zero = [Float](repeating: 0, count: n)
    var ar = a + [Float](repeating: 0, count: n - a.count), br = b + [Float](repeating: 0, count: n - b.count)
    var Ar = zero, Ai = zero, Br = zero, Bi = zero
    f.run(ar, zero, &Ar, &Ai, inverse: false)
    f.run(br, zero, &Br, &Bi, inverse: false)
    var Cr = zero, Ci = zero
    for k in 0..<n {
        var re = Ar[k] * Br[k] + Ai[k] * Bi[k]
        var im = Ar[k] * Bi[k] - Ai[k] * Br[k]
        if phat {
            let m = sqrt(re * re + im * im) + 1e-12
            re /= m; im /= m
        }
        Cr[k] = re; Ci[k] = im
    }
    f.run(Cr, Ci, &ar, &br, inverse: true)
    vDSP.multiply(1 / Float(n), ar, result: &ar)
    return ar
}

func biquad(_ x: [Float], b: [Double], a: [Double]) -> [Float] {
    var y = [Float](repeating: 0, count: x.count)
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in 0..<x.count {
        let xi = Double(x[i])
        let yi = b[0] * xi + b[1] * x1 + b[2] * x2 - a[1] * y1 - a[2] * y2
        x2 = x1; x1 = xi; y2 = y1; y1 = yi
        y[i] = Float(yi)
    }
    return y
}

func rbj(_ kind: String, f: Double, rate: Double, q: Double = 0.7071) -> ([Double], [Double]) {
    let w = 2 * Double.pi * f / rate, alpha = sin(w) / (2 * q), c = cos(w)
    let a0 = 1 + alpha
    let b = kind == "hp" ? [(1 + c) / 2, -(1 + c), (1 + c) / 2] : [(1 - c) / 2, 1 - c, (1 - c) / 2]
    return (b.map { $0 / a0 }, [1, -2 * c / a0, (1 - alpha) / a0])
}

func onsetEnvelope(_ x: [Float], rate: Double) -> [Float] {
    var y = x
    for (k, f) in [("hp", 200.0), ("hp", 200.0), ("lp", 4000.0), ("lp", 4000.0)] {
        let (b, a) = rbj(k, f: f, rate: rate)
        y = biquad(y, b: b, a: a)
    }
    let block = Int(rate / 100)
    let m = y.count / block
    var e = [Float](repeating: 0, count: m)
    y.withUnsafeBufferPointer { p in
        for i in 0..<m { e[i] = log(vDSP.meanSquare(UnsafeBufferPointer(rebasing: p[(i * block)..<((i + 1) * block)])) + 1e-9) }
    }
    var prefix = [Float](repeating: 0, count: m + 1)
    for i in 0..<m { prefix[i + 1] = prefix[i] + e[i] }
    var d = [Float](repeating: 0, count: m)
    var prev: Float = 0
    for i in 0..<m {
        let lo = max(0, i - 50), hi = min(m, i + 51)
        let v = e[i] - (prefix[hi] - prefix[lo]) / Float(hi - lo)
        d[i] = max(0, v - prev)
        prev = v
    }
    let mean = vDSP.mean(d)
    vDSP.add(-mean, d, result: &d)
    let sd = sqrt(vDSP.meanSquare(d)) + 1e-9
    vDSP.multiply(1 / sd, d, result: &d)
    return d
}

func stretch(_ e: [Float], ratio: Double) -> [Float] {
    let n = Int(Double(e.count - 1) / ratio)
    return (0..<n).map { i in
        let p = Double(i) * ratio, k = Int(p), f = Float(p - Double(k))
        return e[k] * (1 - f) + e[min(k + 1, e.count - 1)] * f
    }
}

func locate(ref: [Float], src: [Float], rate: Double, ratioRange: ClosedRange<Double> = 0.985...1.015) -> (offset: Double, ratio: Double, score: Float) {
    let er = onsetEnvelope(ref, rate: rate), es = onsetEnvelope(src, rate: rate)
    func scan(_ ratios: [Double]) -> (Double, Double, Float) {
        var best = (0.0, 1.0, -Float.infinity)
        for r in ratios {
            let s = stretch(es, ratio: r)
            let c = crossCorrelate(er, s, phat: false)
            let valid = Array(c[0..<s.count])
            let i = vDSP.indexOfMaximum(valid).0
            let score = valid[Int(i)] / (vDSP.meanMagnitude(valid) + 1e-9)
            if score > best.2 { best = (Double(i) * r, r, score) }
        }
        return best
    }
    let coarse = scan(Array(stride(from: ratioRange.lowerBound, through: ratioRange.upperBound, by: 0.0005)))
    let fine = scan(Array(stride(from: coarse.1 - 0.0005, through: coarse.1 + 0.0005, by: 0.00005)))
    return (fine.0 * rate / 100, fine.1, fine.2)
}

struct DelayTrack {
    var times: [Int]
    var delays: [Double]
    var confidence: [Float]
}

func trackDelay(ref: [Float], src: [Float], offset: Double, ratio: Double, rate: Double, window: Int = 1 << 15, hop: Int = 11025, search: Int = 1500) -> DelayTrack {
    let f = CFFT(log2n: Int(log2(Double(window))))
    let n = window
    let han = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let zero = [Float](repeating: 0, count: n)
    let loBin = Int(150 / rate * Double(n)), hiBin = Int(3500 / rate * Double(n))
    var track = DelayTrack(times: [], delays: [], confidence: [])
    var t = 0
    var Ar = zero, Ai = zero, Br = zero, Bi = zero, Cr = zero, Ci = zero, cr = zero, ci = zero
    while t + n <= ref.count {
        let center = Double(t + n / 2)
        let pred = offset + (ratio - 1) * center
        let s0 = t + Int(pred.rounded())
        if s0 < 0 || s0 + n > src.count {
            track.times.append(t + n / 2); track.delays.append(pred); track.confidence.append(0)
            t += hop; continue
        }
        let r = vDSP.multiply(han, Array(ref[t..<(t + n)]))
        let s = vDSP.multiply(han, Array(src[s0..<(s0 + n)]))
        f.run(r, zero, &Ar, &Ai, inverse: false)
        f.run(s, zero, &Br, &Bi, inverse: false)
        for k in 0..<n {
            let kk = k <= n / 2 ? k : n - k
            if kk < loBin || kk > hiBin { Cr[k] = 0; Ci[k] = 0; continue }
            let re = Ar[k] * Br[k] + Ai[k] * Bi[k]
            let im = Ar[k] * Bi[k] - Ai[k] * Br[k]
            let m = sqrt(re * re + im * im) + 1e-12
            Cr[k] = re / m; Ci[k] = im / m
        }
        f.run(Cr, Ci, &cr, &ci, inverse: true)
        var best = 0, bv: Float = -.infinity
        for lag in -search...search {
            let idx = lag >= 0 ? lag : n + lag
            if cr[idx] > bv { bv = cr[idx]; best = lag }
        }
        let at = { (l: Int) -> Float in cr[l >= 0 ? l : n + l] }
        let y0 = at(best - 1), y1 = at(best), y2 = at(best + 1)
        let den = y0 - 2 * y1 + y2
        let frac = den == 0 ? 0 : Double(0.5 * (y0 - y2) / den)
        var noise: Float = 0
        for lag in stride(from: search + 200, to: n / 2, by: 7) { noise += abs(cr[lag]) }
        noise /= Float((n / 2 - search - 200) / 7)
        let conf = bv / (noise + 1e-12)
        let measured = Double(s0) - Double(t) + Double(best) + frac
        track.times.append(t + n / 2)
        track.delays.append(measured)
        track.confidence.append(conf)
        t += hop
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
        let prev = idx.last { $0 < i }, next = idx.first { $0 > i }
        switch (prev, next) {
        case let (p?, n?): out[i] = cleaned[p] + (cleaned[n] - cleaned[p]) * Double(i - p) / Double(n - p)
        case let (p?, nil): out[i] = cleaned[p]
        case let (nil, n?): out[i] = cleaned[n]
        default: break
        }
    }
    var smooth = out
    for i in 0..<m {
        var s = 0.0, c = 0.0
        for j in max(0, i - 4)...min(m - 1, i + 4) { s += out[j]; c += 1 }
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
            let w = 0.42 - 0.5 * cos(2 * Double.pi * (Double(k) + 1 - frac) / Double(taps)) + 0.08 * cos(4 * Double.pi * (Double(k) + 1 - frac) / Double(taps))
            return Float(sinc * w)
        }
        let s = vDSP.sum(h)
        vDSP.multiply(1 / s, h, result: &h)
        return h
    }
}

func applyDelay(_ src: [Float], times: [Int], delays: [Double], count: Int, table: [[Float]]) -> [Float] {
    let taps = table[0].count, phases = table.count
    var out = [Float](repeating: 0, count: count)
    var seg = 0
    src.withUnsafeBufferPointer { sp in
        for n in 0..<count {
            while seg + 1 < times.count && times[seg + 1] <= n { seg += 1 }
            let d: Double
            if n <= times[0] { d = delays[0] }
            else if seg + 1 >= times.count { d = delays[times.count - 1] }
            else { d = delays[seg] + (delays[seg + 1] - delays[seg]) * Double(n - times[seg]) / Double(times[seg + 1] - times[seg]) }
            let p = Double(n) + d
            let ip = Int(floor(p))
            let ph = min(phases - 1, Int((p - Double(ip)) * Double(phases)))
            let base = ip - taps / 2 + 1
            if base < 0 || base + taps > sp.count { continue }
            out[n] = vDSP.dot(UnsafeBufferPointer(rebasing: sp[base..<(base + taps)]), table[ph])
        }
    }
    return out
}

func validityMask(times: [Int], valid: [Bool], count: Int) -> [Bool] {
    var mask = [Bool](repeating: false, count: count)
    for (i, t) in times.enumerated() where valid[i] {
        let lo = max(0, t - 11025), hi = min(count, t + 11025)
        if lo < hi { for k in lo..<hi { mask[k] = true } }
    }
    return mask
}

struct Channel {
    let tape: Int
    let x: [Float]
    let mask: [Bool]
}

func coherentCombine(channels: [Channel], refIndex: Int, rate: Double, tau: Double, floorDB: Float) -> (direct: [Float], residual: [[Float]], snr: [Float]) {
    let log2n = 12
    let n = 1 << log2n, hop = n / 4, bins = n / 2 + 1
    let f = CFFT(log2n: log2n)
    let count = channels[0].x.count
    let m = channels.count
    let han = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let alpha = Float(exp(-Double(hop) / rate / tau))
    let bias = 0.886 * sqrt((1 - alpha) / (1 + alpha)) * 1.5
    var pr = [Float](repeating: 0, count: bins * m * m), pi = pr
    var direct = [Float](repeating: 0, count: count + n)
    var resid = [[Float]](repeating: [Float](repeating: 0, count: count + n), count: m)
    var norm = [Float](repeating: 0, count: count + n)
    let zero = [Float](repeating: 0, count: n)
    var xr = [[Float]](repeating: zero, count: m), xi = xr
    var snrAcc = [Float](repeating: 0, count: bins)
    var frames = 0
    var pairs: [[(Int, Int)]] = []
    for i in 0..<m {
        var p: [(Int, Int)] = []
        for j in 0..<m where channels[j].tape != channels[i].tape {
            for l in (j + 1)..<m where channels[l].tape != channels[i].tape { p.append((j, l)) }
        }
        pairs.append(p)
    }
    var start = 0
    var yr = zero, yi = zero, outR = zero, outI = zero
    var rr = [[Float]](repeating: zero, count: m), ri = rr
    var active = [Bool](repeating: true, count: m)
    while start + n <= count {
        for c in 0..<m {
            active[c] = channels[c].mask[start + n / 2]
            let seg = vDSP.multiply(han, Array(channels[c].x[start..<(start + n)]))
            f.run(seg, zero, &xr[c], &xi[c], inverse: false)
        }
        for k in 0..<bins {
            let base = k * m * m
            for i in 0..<m {
                for j in i..<m {
                    let re = xr[i][k] * xr[j][k] + xi[i][k] * xi[j][k]
                    let im = xi[i][k] * xr[j][k] - xr[i][k] * xi[j][k]
                    let idx = base + i * m + j
                    pr[idx] = alpha * pr[idx] + (1 - alpha) * re
                    pi[idx] = alpha * pi[idx] + (1 - alpha) * im
                }
            }
            func mag(_ a: Int, _ b: Int) -> Float {
                let (i, j) = a <= b ? (a, b) : (b, a)
                let idx = base + i * m + j
                let raw = sqrt(pr[idx] * pr[idx] + pi[idx] * pi[idx])
                let scale = sqrt(pr[base + i * m + i] * pr[base + j * m + j]) + 1e-20
                let gamma = max(0, (raw / scale - bias) / (1 - bias))
                return gamma * scale + 1e-20 * scale
            }
            func cross(_ a: Int, _ b: Int) -> (Float, Float) {
                if a <= b { let idx = base + a * m + b; return (pr[idx], pi[idx]) }
                let idx = base + b * m + a
                return (pr[idx], -pi[idx])
            }
            var num_r: Float = 0, num_i: Float = 0, den: Float = 0, sSum: Float = 0, sCount: Float = 0
            var ar = [Float](repeating: 0, count: m), ai = ar
            for i in 0..<m where active[i] {
                var logSum: Float = 0, cnt: Float = 0
                for (j, l) in pairs[i] where active[j] && active[l] && channels[j].tape != channels[l].tape {
                    let v = mag(i, j) * mag(i, l) / (mag(j, l) + 1e-20)
                    logSum += log(v + 1e-20); cnt += 1
                }
                let pii = pr[base + i * m + i]
                var est: Float
                if cnt > 0 {
                    est = exp(logSum / cnt)
                } else {
                    var gs: [Float] = []
                    for j in 0..<m where active[j] && channels[j].tape != channels[i].tape {
                        gs.append(mag(i, j) / (sqrt(pii * pr[base + j * m + j]) + 1e-20))
                    }
                    guard !gs.isEmpty else { continue }
                    gs.sort()
                    est = pii * gs[gs.count / 2]
                }
                let s = min(est, pii * 0.98)
                let noise = max(pii - s, pii * 0.02) + 1e-12
                var phr: Float = 1, phi: Float = 0
                if i != refIndex {
                    let (cr, ci) = cross(refIndex, i)
                    let mm = sqrt(cr * cr + ci * ci) + 1e-20
                    phr = cr / mm; phi = -ci / mm
                }
                let amp = sqrt(s)
                ar[i] = amp * phr; ai[i] = amp * phi
                num_r += (ar[i] * xr[i][k] + ai[i] * xi[i][k]) / noise
                num_i += (ar[i] * xi[i][k] - ai[i] * xr[i][k]) / noise
                den += s / noise
                sSum += s; sCount += 1
            }
            if den > 0 {
                let zr = num_r / den, zi = num_i / den
                let snr = den
                let g = max(snr / (1 + snr), pow(10, floorDB / 20))
                let c = sqrt(sSum / sCount) * g
                yr[k] = c * zr; yi[k] = c * zi
                snrAcc[k] += snr
                for i in 0..<m {
                    rr[i][k] = xr[i][k] - g * (ar[i] * zr - ai[i] * zi)
                    ri[i][k] = xi[i][k] - g * (ar[i] * zi + ai[i] * zr)
                }
            } else {
                yr[k] = xr[refIndex][k]; yi[k] = xi[refIndex][k]
                for i in 0..<m { rr[i][k] = 0; ri[i][k] = 0 }
            }
        }
        func synth(_ re: [Float], _ im: [Float], into out: inout [Float]) {
            var fr = zero, fi = zero
            for k in 0..<bins { fr[k] = re[k]; fi[k] = im[k] }
            for k in 1..<(n / 2) { fr[n - k] = re[k]; fi[n - k] = -im[k] }
            f.run(fr, fi, &outR, &outI, inverse: true)
            for t in 0..<n { out[start + t] += outR[t] * han[t] / Float(n) }
        }
        synth(yr, yi, into: &direct)
        for i in 0..<m { synth(rr[i], ri[i], into: &resid[i]) }
        for t in 0..<n { norm[start + t] += han[t] * han[t] }
        frames += 1
        start += hop
    }
    for t in 0..<count where norm[t] > 1e-6 {
        direct[t] /= norm[t]
        for i in 0..<m { resid[i][t] /= norm[t] }
    }
    return (Array(direct[0..<count]), resid.map { Array($0[0..<count]) }, snrAcc.map { $0 / Float(max(frames, 1)) })
}

func runMatrix(args: [String]) throws {
    let outDir = URL(fileURLWithPath: args[0])
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let refURL = URL(fileURLWithPath: args[1])
    let refStart = Double(args[2])!
    let dur = Double(args[3])!
    let sources = Array(args.dropFirst(4)).map { URL(fileURLWithPath: $0) }
    let ref = try readAudio(refURL, start: refStart, duration: dur)
    let rate = ref.rate
    let refMono = ref.mono
    let table = sincTable(taps: 32, phases: 1024)
    var channels: [Channel] = ref.ch.map { Channel(tape: 0, x: $0, mask: [Bool](repeating: true, count: ref.count)) }
    for (si, url) in sources.enumerated() {
        let src = try readAudio(url)
        let sm = src.mono
        let (offsetD, ratio, conf) = locate(ref: refMono, src: sm, rate: rate)
        let offset = Int(offsetD)
        FileHandle.standardError.write(String(format: "%@: located %.2f s, ratio %.5f, score %.1f\n", url.lastPathComponent, offsetD / rate, ratio, conf).data(using: .utf8)!)
        guard conf > 15 else { continue }
        let track = trackDelay(ref: refMono, src: sm, offset: offsetD, ratio: ratio, rate: rate)
        let (delays, valid) = smoothTrack(track, minConfidence: 8)
        let validFrac = Double(valid.filter { $0 }.count) / Double(max(valid.count, 1))
        let dMin = delays.min() ?? 0, dMax = delays.max() ?? 0
        FileHandle.standardError.write(String(format: "%@: offset %.2f s, locate confidence %.2f, valid %.0f%%, drift %.1f..%.1f samples\n", url.lastPathComponent, Double(offset) / rate, conf, validFrac * 100, dMin - Double(offset), dMax - Double(offset)).data(using: .utf8)!)
        guard validFrac > 0.3 else { continue }
        let mask = validityMask(times: track.times, valid: valid, count: ref.count)
        var csv = "t_s,delay,conf,valid\n"
        for i in 0..<track.times.count { csv += String(format: "%.2f,%.2f,%.2f,%.1f,%d\n", Double(track.times[i]) / rate, delays[i] - Double(offset), track.delays[i] - Double(offset), track.confidence[i], valid[i] ? 1 : 0) }
        try csv.write(to: outDir.appending(path: "track_\(si + 1).csv"), atomically: true, encoding: .utf8)
        var aligned: [[Float]] = []
        for c in src.ch { aligned.append(applyDelay(c, times: track.times, delays: delays, count: ref.count, table: table)) }
        try writeAudio(Audio(ch: aligned, rate: rate), outDir.appending(path: "aligned_\(si + 1).wav"))
        let lr = vDSP.dot(aligned[0], aligned[aligned.count - 1]) / (sqrt(vDSP.sumOfSquares(aligned[0]) * vDSP.sumOfSquares(aligned[aligned.count - 1])) + 1e-12)
        if aligned.count == 1 || lr > 0.97 {
            channels.append(Channel(tape: si + 1, x: vDSP.multiply(0.5, vDSP.add(aligned[0], aligned[aligned.count - 1])), mask: mask))
        } else {
            for c in aligned { channels.append(Channel(tape: si + 1, x: c, mask: mask)) }
        }
    }
    let env = ProcessInfo.processInfo.environment
    let tau = Double(env["MATRIX_TAU"] ?? "0.25")!
    let floorDB = Float(env["MATRIX_FLOOR"] ?? "-18")!
    let (direct, residual, snr) = coherentCombine(channels: channels, refIndex: 0, rate: rate, tau: tau, floorDB: floorDB)
    try writeAudio(Audio(ch: [direct, direct], rate: rate), outDir.appending(path: "direct.wav"))
    try writeAudio(Audio(ch: [residual[0], residual[1]], rate: rate), outDir.appending(path: "room.wav"))
    var line = "mean coherent SNR by band (dB):"
    let binHz = rate / 4096
    for (lo, hi) in [(60.0, 250.0), (250, 1000), (1000, 2500), (2500, 4500), (4500, 8000), (8000, 16000)] {
        let a = Int(lo / binHz), b = Int(hi / binHz)
        line += String(format: " %.0f-%.0f:%.1f", lo, hi, 10 * log10(vDSP.mean(Array(snr[a..<b])) + 1e-9))
    }
    print(line)
    print("channels: \(channels.count) from \(Set(channels.map(\.tape)).count) tapes")
}
