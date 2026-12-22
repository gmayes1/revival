import Accelerate
import Foundation

enum AlignError: Error, CustomStringConvertible {
    case notFound(Float)

    var description: String { String(format: "source not found in the reference window (score %.1f)", self.score) }

    private var score: Float {
        switch self {
        case .notFound(let s): s
        }
    }
}

func bandEnvelope(
    _ x: [Float], rate: Double, low: Double, high: Double, blockRate: Double, smoothSeconds: Double = 0.03,
    baselineSeconds: Double = 0.4
) -> [Float] {
    let filters = [
        Biquad(.highpass, frequency: low, rate: rate), Biquad(.highpass, frequency: low, rate: rate),
        Biquad(.lowpass, frequency: high, rate: rate), Biquad(.lowpass, frequency: high, rate: rate),
    ]
    let y = filters.reduce(x) { $1.apply($0) }
    let block = Int((rate / blockRate).rounded())
    let m = y.count / block
    let energy = (0..<m).map { vDSP.meanSquare(y[$0 * block..<($0 + 1) * block]) }
    func centered(_ v: [Float], _ kernel: [Float]) -> [Float] {
        let pad = kernel.count / 2
        let padded =
            [Float](repeating: v.first ?? 0, count: pad) + v
            + [Float](repeating: v.last ?? 0, count: kernel.count - pad)
        return Array(vDSP.convolve(padded, withKernel: kernel).prefix(v.count))
    }
    let taps = max(3, Int(smoothSeconds * blockRate))
    var hann = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: taps, isHalfWindow: false)
    hann = vDSP.multiply(1 / vDSP.sum(hann), hann)
    let level = vForce.log(vDSP.add(1e-10, centered(energy, hann)))
    let width = Int(baselineSeconds * blockRate) | 1
    let baseline = centered(level, [Float](repeating: 1 / Float(width), count: width))
    return vDSP.subtract(level, baseline)
}

func bandLevel(_ x: [Float], rate: Double, low: Double, high: Double, blockRate: Double) -> [Float] {
    let filters = [
        Biquad(.highpass, frequency: low, rate: rate), Biquad(.highpass, frequency: low, rate: rate),
        Biquad(.lowpass, frequency: high, rate: rate), Biquad(.lowpass, frequency: high, rate: rate),
    ]
    let y = filters.reduce(x) { $1.apply($0) }
    let block = Int((rate / blockRate).rounded())
    return (0..<(y.count / block)).map { 10 * log10(vDSP.meanSquare(y[$0 * block..<($0 + 1) * block]) + 1e-12) }
}

func normalizedCorrelation(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
    let ma = vDSP.mean(a)
    let mb = vDSP.mean(b)
    let da = vDSP.add(-ma, a)
    let db = vDSP.add(-mb, b)
    return vDSP.dot(da, db) / (sqrt(vDSP.sumOfSquares(da) * vDSP.sumOfSquares(db)) + 1e-12)
}

struct EnvelopeTrack {
    var centers: [Int] = []
    var lags: [Double] = []
    var peaks: [Float] = []
    var margins: [Float] = []
}

func trackEnvelopeLag(
    ref: [Float], src: [Float], predicted: (Int) -> Double, blockRate: Double, windowSeconds: Double,
    hopSeconds: Double, searchSeconds: Double
) -> EnvelopeTrack {
    let half = Int(windowSeconds * blockRate / 2)
    let hop = Int(hopSeconds * blockRate)
    let search = Int(searchSeconds * blockRate)
    let exclusion = Int(0.012 * blockRate)
    var track = EnvelopeTrack()
    var center = half
    while center + half <= ref.count {
        defer { center += hop }
        let guess = Int(predicted(center).rounded())
        let window = ref[(center - half)..<(center + half)]
        var scores = [Float](repeating: -1, count: 2 * search + 1)
        for (k, lag) in (-search...search).enumerated() {
            let s = center - half + guess + lag
            guard s >= 0, s + 2 * half <= src.count else { continue }
            scores[k] = normalizedCorrelation(window, src[s..<(s + 2 * half)])
        }
        let (index, peak) = vDSP.indexOfMaximum(scores)
        let k = Int(index)
        let fraction: Double
        if k > 0, k < scores.count - 1 {
            let y0 = scores[k - 1]
            let y1 = scores[k]
            let y2 = scores[k + 1]
            let d = y0 - 2 * y1 + y2
            fraction = d == 0 ? 0 : Double(0.5 * (y0 - y2) / d)
        } else {
            fraction = 0
        }
        let rival =
            (1..<(scores.count - 1)).filter {
                abs($0 - k) > exclusion && scores[$0] >= scores[$0 - 1] && scores[$0] >= scores[$0 + 1]
            }.map { scores[$0] }.max() ?? -1
        track.centers.append(center)
        track.lags.append(Double(guess + k - search) + fraction)
        track.peaks.append(peak)
        track.margins.append(peak - rival)
    }
    return track
}

func cleanTrack(_ track: EnvelopeTrack, minPeak: Float, minMargin: Float, toleranceBlocks: Double) -> (
    lags: [Double], valid: [Bool]
) {
    let m = track.lags.count
    var valid = (0..<m).map { track.peaks[$0] >= minPeak && track.margins[$0] >= minMargin }
    for i in 0..<m where valid[i] {
        let neighbours = (max(0, i - 5)...min(m - 1, i + 5)).filter { valid[$0] }.map { track.lags[$0] }.sorted()
        if abs(track.lags[i] - neighbours[neighbours.count / 2]) > toleranceBlocks { valid[i] = false }
    }
    let kept = (0..<m).filter { valid[$0] }
    guard !kept.isEmpty else { return (track.lags, valid) }
    var filled = track.lags
    for i in 0..<m where !valid[i] {
        let previous = kept.last { $0 < i }
        let next = kept.first { $0 > i }
        switch (previous, next) {
        case (let p?, let n?):
            filled[i] = track.lags[p] + (track.lags[n] - track.lags[p]) * Double(i - p) / Double(n - p)
        case (let p?, nil): filled[i] = track.lags[p]
        case (nil, let n?): filled[i] = track.lags[n]
        default: break
        }
    }
    let smooth = (0..<m).map { i -> Double in
        let range = max(0, i - 2)...min(m - 1, i + 2)
        return range.map { filled[$0] }.reduce(0, +) / Double(range.count)
    }
    return (smooth, valid)
}

func runAlign(args: [String]) throws {
    guard args.count >= 6 else {
        throw CommandError.usage(
            "revival align <ref> <refStart> <seconds> <src> <aligned.wav> <coverage.wav> [track.csv]")
    }
    let ref = try readAudio(URL(fileURLWithPath: args[0]), start: try number(args[1]), duration: try number(args[2]))
    let src = try readAudio(URL(fileURLWithPath: args[3]))
    let rate = ref.rate
    try requireRate(rate, of: src, args[3])
    guard Double(ref.frameCount) / rate > 10.5 else { throw CommandError.usage("align needs at least 11 seconds") }
    let refMono = ref.mono
    let srcMono = src.mono
    let (offset, ratio, score) = locate(ref: refMono, src: srcMono, rate: rate, ratioRange: 0.996...1.004)
    printError(String(format: "located at %.3f s in the source, ratio %.5f, score %.1f", offset / rate, ratio, score))
    guard score > 8 else { throw AlignError.notFound(score) }

    let samplesPerBlock = (rate / 1000).rounded()
    let blockRate = rate / samplesPerBlock
    func envelope(_ x: [Float]) -> [Float] { bandEnvelope(x, rate: rate, low: 1500, high: 4000, blockRate: blockRate) }
    let refEnvelope = envelope(refMono)
    let predicted = { (block: Int) -> Double in
        (offset + (ratio - 1) * Double(block) * samplesPerBlock) / samplesPerBlock
    }
    let table = sincTable(taps: 32, phases: 1024)
    func warp(_ channels: [[Float]], _ centers: [Int], _ lags: [Double]) -> [[Float]] {
        let times = centers.map { Int(Double($0) * samplesPerBlock) }
        let delays = lags.map { $0 * samplesPerBlock }
        return channels.map { applyDelay($0, times: times, delays: delays, count: ref.frameCount, table: table) }
    }
    func summary(_ name: String, _ track: EnvelopeTrack, _ lags: [Double], _ valid: [Bool], _ base: (Int) -> Double) {
        let validFraction = Double(valid.count { $0 }) / Double(max(valid.count, 1))
        let kept = lags.indices.filter { valid[$0] }.map { lags[$0] - base(track.centers[$0]) }
        let residual = track.lags.indices.filter { valid[$0] }.map { abs(track.lags[$0] - lags[$0]) }.sorted()
        printError(
            String(
                format:
                    "%@: %d windows, %.0f%% valid, lag %.1f..%.1f ms, median peak %.2f, scatter about the smoothed path median %.2f ms, 90th %.2f ms",
                name, lags.count, validFraction * 100, kept.min() ?? 0, kept.max() ?? 0,
                track.peaks.sorted()[track.peaks.count / 2],
                residual.isEmpty ? 0 : residual[residual.count / 2],
                residual.isEmpty ? 0 : residual[Int(Double(residual.count) * 0.9)]))
    }

    let first = trackEnvelopeLag(
        ref: refEnvelope, src: envelope(srcMono), predicted: predicted, blockRate: blockRate, windowSeconds: 10,
        hopSeconds: 0.5, searchSeconds: 0.2)
    let (firstLags, firstValid) = cleanTrack(first, minPeak: 0.3, minMargin: 0.05, toleranceBlocks: 6)
    summary("pass 1", first, firstLags, firstValid, predicted)
    let rough = warp(src.channels, first.centers, firstLags)
    let second = trackEnvelopeLag(
        ref: refEnvelope, src: envelope(monoMix(rough)), predicted: { _ in 0 }, blockRate: blockRate, windowSeconds: 10,
        hopSeconds: 0.5, searchSeconds: 0.04)
    let (secondLags, secondValid) = cleanTrack(second, minPeak: 0.3, minMargin: 0.05, toleranceBlocks: 3)
    summary("pass 2", second, secondLags, secondValid, { _ in 0 })
    let lags = zip(firstLags, secondLags).map { $0 + $1 }
    let valid = zip(firstValid, secondValid).map { $0 && $1 }
    let track = first
    let aligned = warp(src.channels, first.centers, lags)
    try writeAudio(Audio(channels: aligned, rate: rate), to: URL(fileURLWithPath: args[4]))
    let check = trackEnvelopeLag(
        ref: refEnvelope, src: envelope(monoMix(aligned)), predicted: { _ in 0 }, blockRate: blockRate,
        windowSeconds: 10, hopSeconds: 0.5, searchSeconds: 0.04)
    let residual = check.lags.indices.filter { valid[$0] && check.peaks[$0] >= 0.25 }.map { abs(check.lags[$0]) }
        .sorted()
    if !residual.isEmpty {
        printError(
            String(
                format:
                    "check on the final warp: residual lag median %.2f ms, 90th %.2f ms, max %.2f ms over %d windows",
                residual[residual.count / 2], residual[Int(Double(residual.count) * 0.9)], residual.last!,
                residual.count))
    }
    let times = track.centers.map { Int(Double($0) * samplesPerBlock) }

    var coverage = [Float](repeating: 0, count: ref.frameCount)
    let span = Int(0.5 * rate)
    for (i, t) in times.enumerated() where valid[i] {
        let lo = max(0, t - span)
        let hi = min(ref.frameCount, t + span)
        if lo < hi { vDSP.fill(&coverage[lo..<hi], with: 1) }
    }
    if let first = aligned.first {
        for i in coverage.indices where coverage[i] > 0 && first[i] == 0 { coverage[i] = 0 }
    }
    let ramp = Int(0.25 * rate)
    let kernel = [Float](repeating: 1 / Float(2 * ramp + 1), count: 2 * ramp + 1)
    let padded = [Float](repeating: 0, count: ramp) + coverage + [Float](repeating: 0, count: ramp)
    let smoothed = vDSP.convolve(padded, withKernel: kernel)
    let fade =
        Array(smoothed.prefix(ref.frameCount)) + [Float](repeating: 0, count: max(0, ref.frameCount - smoothed.count))
    try writeAudio(Audio(channels: [fade], rate: rate), to: URL(fileURLWithPath: args[5]))
    printError(
        String(format: "coverage %.1f%% of %.1f s", Double(vDSP.mean(fade)) * 100, Double(ref.frameCount) / rate))

    let alignedMono = monoMix(aligned)
    let leeLow = bandLevel(refMono, rate: rate, low: 2000, high: 4500, blockRate: 100)
    let cooperHigh = bandLevel(alignedMono, rate: rate, low: 4800, high: 6800, blockRate: 100)
    let leeHigh = bandLevel(refMono, rate: rate, low: 4800, high: 6800, blockRate: 100)
    let n = min(leeLow.count, cooperHigh.count) - 200
    func agreement(_ a: [Float], _ b: [Float], shift: Int) -> Float {
        normalizedCorrelation(a[100..<(100 + n - shift)], b[(100 + shift)..<(100 + n)])
    }
    printError(
        String(
            format:
                "envelope agreement with Lee 2-4.5 kHz: Cooper 4.8-6.8 kHz %.3f (decoy 1.37 s later %.3f), Lee's own 4.8-6.8 kHz %.3f",
            agreement(leeLow, cooperHigh, shift: 0), agreement(leeLow, cooperHigh, shift: 137),
            agreement(leeLow, leeHigh, shift: 0)))

    if args.count > 6 {
        let rows = track.centers.indices.map { i in
            String(
                format: "%.3f,%.3f,%.3f,%.3f,%.3f,%d", Double(track.centers[i]) / blockRate,
                lags[i] - predicted(track.centers[i]), track.lags[i] - predicted(track.centers[i]), track.peaks[i],
                track.margins[i], valid[i] ? 1 : 0)
        }
        try (["t_s,lag_ms,raw_lag_ms,peak,margin,valid"] + rows).joined(separator: "\n").write(
            to: URL(fileURLWithPath: args[6]), atomically: true, encoding: .utf8)
    }
}

struct SpliceBand {
    var seamLow = 3900.0
    var seamHigh = 4700.0
    var topLow = 6800.0
    var topHigh = 7800.0

    func cooperWeight(_ hz: Double) -> Float {
        func rise(_ x: Double, _ a: Double, _ b: Double) -> Double {
            x <= a ? 0 : x >= b ? 1 : sin(0.5 * Double.pi * (x - a) / (b - a))
        }
        return Float(rise(hz, seamLow, seamHigh) * (1 - rise(hz, topLow, topHigh)))
    }
}

func runSplice(args: [String]) throws {
    guard args.count >= 4 else {
        throw CommandError.usage("revival splice <lee.wav> <cooper.wav> <coverage.wav> <out.wav> [gain.csv]")
    }
    let lee = try readAudio(URL(fileURLWithPath: args[0]))
    let cooper = try readAudio(URL(fileURLWithPath: args[1]))
    let coverage = try readAudio(URL(fileURLWithPath: args[2])).channels[0]
    let rate = lee.rate
    try requireRate(rate, of: cooper, args[1])
    guard cooper.channels.count == lee.channels.count, !coverage.isEmpty else {
        throw AudioError.formatMismatch(
            args[1], expected: "\(lee.channels.count) channels", found: "\(cooper.channels.count) channels")
    }
    let stft = STFT(log2n: 12, hopDivisor: 4)
    let band = SpliceBand()
    let binHz = stft.binHz(rate: rate)
    let bins = stft.half + 1
    let weight = (0..<bins).map { band.cooperWeight(Double($0) * binHz) }
    let keep = weight.map { sqrt(max(0, 1 - $0 * $0)) }
    let seamLo = Int(band.seamLow / binHz)
    let seamHi = Int(band.seamHigh / binHz)
    let count = min(lee.frameCount, cooper.frameCount)
    let leeChannels = lee.channels.map { Array($0.prefix(count)) }
    let cooperChannels = cooper.channels.map { Array($0.prefix(count)) }

    var leeSeam = [Float]()
    var cooperSeam = [Float]()
    stft.analyze(leeChannels + cooperChannels) { _, spectra in
        let c = leeChannels.count
        leeSeam.append((0..<c).map { vDSP.sum(spectra[$0].power(through: seamHi)[seamLo...]) }.reduce(0, +))
        cooperSeam.append((c..<(2 * c)).map { vDSP.sum(spectra[$0].power(through: seamHi)[seamLo...]) }.reduce(0, +))
    }
    let frames = leeSeam.count
    let reach = Int(2.0 / stft.hopSeconds(rate: rate))
    var leeSum = [Double](repeating: 0, count: frames + 1)
    var cooperSum = leeSum
    for i in 0..<frames {
        leeSum[i + 1] = leeSum[i] + Double(leeSeam[i])
        cooperSum[i + 1] = cooperSum[i] + Double(cooperSeam[i])
    }
    var gains = (0..<frames).map { i -> Float in
        let lo = max(0, i - reach)
        let hi = min(frames, i + reach + 1)
        let ratio = (leeSum[hi] - leeSum[lo]) / max(cooperSum[hi] - cooperSum[lo], 1e-12)
        return Float(sqrt(min(max(ratio, 1e-3), 1e3)))
    }
    func cover(at frame: Int) -> Float {
        coverage[min(count - 1, coverage.count - 1, max(0, frame * stft.hop - stft.n / 2))]
    }
    let coveredDB = gains.indices.filter { cover(at: $0) > 0.5 }.map {
        20 * log10(gains[$0])
    }.sorted()
    let centre = coveredDB.isEmpty ? 0 : coveredDB[coveredDB.count / 2]
    gains = gains.map { pow(10, min(max(20 * log10($0), centre - 6), centre + 6) / 20) }
    printError(String(format: "seam gain held within %.1f dB of the clip median %.1f dB", 6.0, centre))
    let processed = stft.process(leeChannels + cooperChannels) { frame, spectra in
        let c = leeChannels.count
        let cover = cover(at: frame)
        let g = gains[frame] * cover
        let leeWeight = vDSP.add(
            vDSP.multiply(1 - cover, [Float](repeating: 1, count: bins)), vDSP.multiply(cover, keep))
        let cooperWeight = vDSP.multiply(g, weight)
        for ch in 0..<c {
            let re = vDSP.add(
                vDSP.multiply(leeWeight, spectra[ch].re[0..<bins]),
                vDSP.multiply(cooperWeight, spectra[c + ch].re[0..<bins]))
            let im = vDSP.add(
                vDSP.multiply(leeWeight, spectra[ch].im[0..<bins]),
                vDSP.multiply(cooperWeight, spectra[c + ch].im[0..<bins]))
            spectra[ch].re.replaceSubrange(0..<bins, with: re)
            spectra[ch].im.replaceSubrange(0..<bins, with: im)
        }
    }
    try writeAudio(
        Audio(channels: Array(processed.prefix(leeChannels.count)), rate: rate), to: URL(fileURLWithPath: args[3]))
    let db = gains.map { 20 * log10($0) }.sorted()
    printError(
        String(
            format: "Cooper gain at the seam: median %.1f dB, 10th-90th %.1f..%.1f dB", db[db.count / 2],
            db[db.count / 10], db[db.count * 9 / 10]))
    if args.count > 4 {
        let rows = gains.indices.map {
            String(format: "%.3f,%.2f", stft.frameCenterSeconds($0, rate: rate), 20 * log10(gains[$0]))
        }
        try (["t_s,gain_db"] + rows).joined(separator: "\n").write(
            to: URL(fileURLWithPath: args[4]), atomically: true, encoding: .utf8)
    }
}

func runMatchHighs(args: [String]) throws {
    guard args.count >= 3 else { throw CommandError.usage("revival matchhighs <lee.wav> <target.wav> <out.wav>") }
    let lee = try readAudio(URL(fileURLWithPath: args[0]))
    let target = try readAudio(URL(fileURLWithPath: args[1]))
    let rate = lee.rate
    try requireRate(rate, of: target, args[1])
    guard target.channels.count == lee.channels.count else {
        throw AudioError.formatMismatch(
            args[1], expected: "\(lee.channels.count) channels", found: "\(target.channels.count) channels")
    }
    let stft = STFT(log2n: 12, hopDivisor: 4)
    let bins = stft.half + 1
    let binHz = stft.binHz(rate: rate)
    let count = min(lee.frameCount, target.frameCount)
    var leePower = [Float](repeating: 0, count: bins)
    var targetPower = leePower
    stft.analyze(lee.channels.map { Array($0.prefix(count)) } + target.channels.map { Array($0.prefix(count)) }) {
        _, spectra in
        let c = lee.channels.count
        for ch in 0..<c {
            leePower = vDSP.add(leePower, spectra[ch].power(through: bins - 1))
            targetPower = vDSP.add(targetPower, spectra[c + ch].power(through: bins - 1))
        }
    }
    let gain = (0..<bins).map { k -> Float in
        let hz = Double(k) * binHz
        guard hz > 3900 else { return 1 }
        let lo = max(1, Int(hz / pow(2, 1.0 / 12) / binHz))
        let hi = min(bins - 1, Int(hz * pow(2, 1.0 / 12) / binHz))
        let ratio = vDSP.sum(targetPower[lo...hi]) / max(vDSP.sum(leePower[lo...hi]), 1e-20)
        return sqrt(min(max(ratio, 0.01), 100))
    }
    let out = stft.process(lee.channels.map { Array($0.prefix(count)) }) { _, spectra in
        for ch in spectra.indices {
            spectra[ch].re.replaceSubrange(0..<bins, with: vDSP.multiply(gain, spectra[ch].re[0..<bins]))
            spectra[ch].im.replaceSubrange(0..<bins, with: vDSP.multiply(gain, spectra[ch].im[0..<bins]))
        }
    }
    try writeAudio(Audio(channels: out, rate: rate), to: URL(fileURLWithPath: args[2]))
    for hz in [4500.0, 5000, 5500, 6000, 6500, 7000, 8000] {
        printError(String(format: "%.0f Hz: %+.1f dB", hz, 20 * log10(gain[Int(hz / binHz)])))
    }
}
