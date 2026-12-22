import AVFoundation
import Accelerate
import Foundation

struct TuningSegment {
    let start: Double
    let cents: Double
    let confidence: Double
}

func tuning(samples: [Float], rate: Double, segmentSeconds: Double) -> [TuningSegment] {
    let log2n = 15
    let fft = ComplexFFT(log2n: log2n)
    let n = fft.count
    let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let binHz = rate / Double(n)
    let lo = Int(80 / binHz)
    let hi = min(n / 2 - 2, Int(2500 / binHz))
    let framesPerSegment = max(1, Int(segmentSeconds * rate) / n)
    let zero = [Float](repeating: 0, count: n)
    var windowed = zero
    var re = zero
    var im = zero
    var segments: [TuningSegment] = []
    var c = 0.0
    var s = 0.0
    var w = 0.0
    var frameIndex = 0
    var segmentStart = 0
    var offset = 0
    func closeSegment() {
        if w > 0 {
            segments.append(
                TuningSegment(
                    start: Double(segmentStart) / rate, cents: atan2(s, c) * 100 / (2 * Double.pi),
                    confidence: sqrt(c * c + s * s) / w))
        }
        c = 0
        s = 0
        w = 0
        segmentStart = offset
    }
    while offset + n <= samples.count {
        vDSP.multiply(samples[offset..<offset + n], window, result: &windowed)
        fft.forward(windowed, zero, re: &re, im: &im)
        let power = vDSP.add(vDSP.square(re[0...hi + 1]), vDSP.square(im[0...hi + 1]))
        let floor = power[lo...hi].sorted()[(hi - lo + 1) / 2] * 100
        for k in (lo + 1)..<hi where power[k] > floor && power[k] > power[k - 1] && power[k] >= power[k + 1] {
            let a = log(Double(power[k - 1]) + 1e-20)
            let b = log(Double(power[k]) + 1e-20)
            let g = log(Double(power[k + 1]) + 1e-20)
            let denominator = a - 2 * b + g
            let shift = denominator == 0 ? 0 : 0.5 * (a - g) / denominator
            let cents = 1200 * log2((Double(k) + shift) * binHz / 440)
            let deviation = cents - (cents / 100).rounded() * 100
            let weight = sqrt(Double(power[k]))
            let angle = 2 * Double.pi * deviation / 100
            c += weight * cos(angle)
            s += weight * sin(angle)
            w += weight
        }
        frameIndex += 1
        offset += n
        if frameIndex % framesPerSegment == 0 { closeSegment() }
    }
    if segments.isEmpty || 2 * (frameIndex % framesPerSegment) >= framesPerSegment { closeSegment() }
    return segments
}

func resampleSpeed(input: URL, output: URL, cents: Double) throws {
    let format = try AVAudioFile(forReading: input).processingFormat
    let audio = try readAudio(input)
    let ratio = pow(2, cents / 1200)
    guard
        let relabeledFormat = AVAudioFormat(
            standardFormatWithSampleRate: format.sampleRate / ratio, channels: format.channelCount),
        let converter = AVAudioConverter(from: relabeledFormat, to: format)
    else { throw AudioError.conversionFailed(input) }
    let relabeled = try makeBuffer(relabeledFormat, frames: AVAudioFrameCount(audio.frameCount))
    try fill(relabeled, with: audio.channels, source: input)
    converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
    converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
    let out = try makeBuffer(format, frames: AVAudioFrameCount(Double(audio.frameCount) * ratio) + 4096)
    var fed = false
    var error: NSError?
    let status = converter.convert(to: out, error: &error) { _, inputStatus in
        guard !fed else {
            inputStatus.pointee = .endOfStream
            return nil
        }
        fed = true
        inputStatus.pointee = .haveData
        return relabeled
    }
    if status == .error { throw error ?? AudioError.conversionFailed(input) }
    try createAudioFile(output, rate: format.sampleRate, channels: Int(format.channelCount)).write(from: out)
}

func runTuning(args: [String]) throws {
    guard let path = args.first else { throw CommandError.usage("revival tuning <file> [segmentSeconds]") }
    let audio = try readAudio(URL(fileURLWithPath: path))
    let segments = tuning(samples: audio.mono, rate: audio.rate, segmentSeconds: try number(args, 1, default: 30))
    print("start_s,cents,confidence")
    for segment in segments {
        print(String(format: "%.1f,%.2f,%.3f", segment.start, segment.cents, segment.confidence))
    }
    let confident = segments.filter { $0.confidence > 0.15 }.map(\.cents).sorted()
    guard !confident.isEmpty else { return }
    let median = confident[confident.count / 2]
    printError(
        String(
            format: "median %.2f cents over %d/%d segments, speed ratio %.5f", median, confident.count, segments.count,
            pow(2, median / 1200)))
}

func runSpeed(args: [String]) throws {
    guard args.count >= 3 else { throw CommandError.usage("revival speed <in> <out.wav> <cents>") }
    try resampleSpeed(
        input: URL(fileURLWithPath: args[0]), output: URL(fileURLWithPath: args[1]), cents: try number(args[2]))
}
