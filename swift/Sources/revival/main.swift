import AVFoundation
import Accelerate
import Foundation

struct TuningSegment {
    let start: Double
    let cents: Double
    let confidence: Double
}

func readMono(_ url: URL) throws -> (samples: [Float], rate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let frames = AVAudioFrameCount(file.length)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw CocoaError(.fileReadUnknown) }
    try file.read(into: buffer)
    let count = Int(buffer.frameLength)
    let channels = Int(format.channelCount)
    var mono = [Float](repeating: 0, count: count)
    for c in 0..<channels {
        let ch = UnsafeBufferPointer(start: buffer.floatChannelData![c], count: count)
        vDSP.add(mono, ch, result: &mono)
    }
    vDSP.multiply(1 / Float(channels), mono, result: &mono)
    return (mono, format.sampleRate)
}

func tuning(samples: [Float], rate: Double, segmentSeconds: Double) -> [TuningSegment] {
    let log2n = 15
    let n = 1 << log2n
    let half = n / 2
    guard let fft = vDSP.FFT(log2n: vDSP_Length(log2n), radix: .radix2, ofType: DSPSplitComplex.self) else { return [] }
    let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
    let binHz = rate / Double(n)
    let lo = Int(80 / binHz), hi = min(half - 2, Int(2500 / binHz))
    let framesPerSegment = max(1, Int(segmentSeconds * rate) / n)
    var segments: [TuningSegment] = []
    var real = [Float](repeating: 0, count: half)
    var imag = [Float](repeating: 0, count: half)
    var mags = [Float](repeating: 0, count: half)
    var windowed = [Float](repeating: 0, count: n)
    var c = 0.0, s = 0.0, w = 0.0
    var frameIndex = 0
    var segStart = 0
    var offset = 0
    while offset + n <= samples.count {
        samples.withUnsafeBufferPointer { src in
            vDSP.multiply(UnsafeBufferPointer(rebasing: src[offset..<(offset + n)]), window, result: &windowed)
        }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                fft.forward(input: split, output: &split)
                vDSP.squareMagnitudes(split, result: &mags)
            }
        }
        let band = Array(mags[lo...hi])
        let sorted = band.sorted()
        let floor = sorted[sorted.count / 2] * 100
        for k in (lo + 1)..<hi where mags[k] > floor && mags[k] > mags[k - 1] && mags[k] >= mags[k + 1] {
            let a = log(Double(mags[k - 1]) + 1e-20), b = log(Double(mags[k]) + 1e-20), g = log(Double(mags[k + 1]) + 1e-20)
            let denom = a - 2 * b + g
            let p = denom == 0 ? 0 : 0.5 * (a - g) / denom
            let freq = (Double(k) + p) * binHz
            let cents = 1200 * log2(freq / 440)
            let dev = cents - (cents / 100).rounded() * 100
            let weight = sqrt(Double(mags[k]))
            let angle = 2 * Double.pi * dev / 100
            c += weight * cos(angle)
            s += weight * sin(angle)
            w += weight
        }
        frameIndex += 1
        offset += n
        if frameIndex % framesPerSegment == 0 {
            if w > 0 {
                segments.append(TuningSegment(start: Double(segStart) / rate, cents: atan2(s, c) * 100 / (2 * Double.pi), confidence: sqrt(c * c + s * s) / w))
            }
            c = 0; s = 0; w = 0
            segStart = offset
        }
    }
    return segments
}

func resampleSpeed(input: URL, output: URL, cents: Double) throws {
    let file = try AVAudioFile(forReading: input)
    let inFormat = file.processingFormat
    guard let buffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length)) else { throw CocoaError(.fileReadUnknown) }
    try file.read(into: buffer)
    let ratio = pow(2, cents / 1200)
    guard let asIfFormat = AVAudioFormat(standardFormatWithSampleRate: inFormat.sampleRate / ratio, channels: inFormat.channelCount),
          let relabeled = AVAudioPCMBuffer(pcmFormat: asIfFormat, frameCapacity: buffer.frameLength) else { throw CocoaError(.fileReadUnknown) }
    relabeled.frameLength = buffer.frameLength
    for ch in 0..<Int(inFormat.channelCount) {
        relabeled.floatChannelData![ch].update(from: buffer.floatChannelData![ch], count: Int(buffer.frameLength))
    }
    guard let converter = AVAudioConverter(from: asIfFormat, to: inFormat) else { throw CocoaError(.fileReadUnknown) }
    converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
    converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
    let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 4096
    guard let out = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: outCapacity) else { throw CocoaError(.fileReadUnknown) }
    nonisolated(unsafe) var fed = false
    var error: NSError?
    let status = converter.convert(to: out, error: &error) { _, outStatus in
        if fed { outStatus.pointee = .endOfStream; return nil }
        fed = true
        outStatus.pointee = .haveData
        return relabeled
    }
    if status == .error, let error { throw error }
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: inFormat.sampleRate, AVNumberOfChannelsKey: inFormat.channelCount, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]
    let outFile = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    try outFile.write(from: out)
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: revival tuning <file> [segmentSeconds] | revival speed <in> <out.wav> <cents>")
    exit(1)
}
switch args[1] {
case "tuning":
    let (samples, rate) = try readMono(URL(fileURLWithPath: args[2]))
    let seg = args.count > 3 ? Double(args[3])! : 30
    let segments = tuning(samples: samples, rate: rate, segmentSeconds: seg)
    print("start_s,cents,confidence")
    for t in segments { print(String(format: "%.1f,%.2f,%.3f", t.start, t.cents, t.confidence)) }
    let confident = segments.filter { $0.confidence > 0.15 }.map(\.cents).sorted()
    if !confident.isEmpty {
        let median = confident[confident.count / 2]
        FileHandle.standardError.write(String(format: "median %.2f cents over %d/%d segments, speed ratio %.5f\n", median, confident.count, segments.count, pow(2, median / 1200)).data(using: .utf8)!)
    }
case "speed":
    try resampleSpeed(input: URL(fileURLWithPath: args[2]), output: URL(fileURLWithPath: args[3]), cents: Double(args[4])!)
case "matrix":
    try runMatrix(args: Array(args.dropFirst(2)))
case "bass":
    try runBass(args: Array(args.dropFirst(2)))
case "bassline":
    try runBassLine(args: Array(args.dropFirst(2)))
case "highs":
    try runHighs(args: Array(args.dropFirst(2)))
case "mix":
    try renderMix(specURL: URL(fileURLWithPath: args[2]))
default:
    exit(1)
}
