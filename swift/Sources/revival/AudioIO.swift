import AVFoundation
import Accelerate

package struct Audio {
    package var channels: [[Float]]
    package let rate: Double

    package init(channels: [[Float]], rate: Double) {
        self.channels = channels
        self.rate = rate
    }

    var frameCount: Int { channels.first?.count ?? 0 }

    var mono: [Float] { monoMix(channels) }
}

func monoMix(_ channels: [[Float]]) -> [Float] {
    guard let first = channels.first else { return [] }
    let sum = channels.dropFirst().reduce(first) { vDSP.add($0, $1) }
    return vDSP.multiply(1 / Float(channels.count), sum)
}

enum AudioError: Error, CustomStringConvertible {
    case cannotAllocate(frames: AVAudioFrameCount)
    case notFloat(URL)
    case conversionFailed(URL)
    case formatMismatch(String, expected: String, found: String)

    var description: String {
        switch self {
        case .cannotAllocate(let frames): "cannot allocate an audio buffer of \(frames) frames"
        case .notFloat(let url): "\(url.lastPathComponent) did not decode to float samples"
        case .conversionFailed(let url): "sample-rate conversion failed for \(url.lastPathComponent)"
        case .formatMismatch(let name, let expected, let found): "\(name) is \(found), expected \(expected)"
        }
    }
}

func requireRate(_ rate: Double, of audio: Audio, _ path: String) throws(AudioError) {
    guard audio.rate == rate else {
        throw .formatMismatch(path, expected: "\(rate) Hz", found: "\(audio.rate) Hz")
    }
}

func excerpt(_ x: [Float], from start: Int, count: Int) -> [Float] {
    let lo = min(max(0, start), x.count)
    let hi = min(max(lo, start + count), x.count)
    let lead = min(count, max(0, -start))
    let body = [Float](repeating: 0, count: lead) + x[lo..<hi]
    return zeroPadded(body, to: count)
}

func makeBuffer(_ format: AVAudioFormat, frames: AVAudioFrameCount) throws(AudioError) -> AVAudioPCMBuffer {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
        throw .cannotAllocate(frames: frames)
    }
    return buffer
}

func createAudioFile(_ url: URL, rate: Double, channels: Int) throws -> AVAudioFile {
    var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
    if url.pathExtension.lowercased() == "flac" {
        settings[AVFormatIDKey] = kAudioFormatFLAC
        settings[AVEncoderBitDepthHintKey] = 24
    } else {
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMBitDepthKey] = 32
        settings[AVLinearPCMIsFloatKey] = true
    }
    return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
}

func readAudio(_ url: URL, start: Double = 0, duration: Double? = nil) throws -> Audio {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let first = AVAudioFramePosition(max(0, start) * format.sampleRate)
    let available = max(0, file.length - first)
    let total = Int(duration.map { min(Int64($0 * format.sampleRate), available) } ?? available)
    file.framePosition = first
    var channels = [[Float]](repeating: [], count: Int(format.channelCount))
    for c in channels.indices { channels[c].reserveCapacity(total) }
    var remaining = total
    while remaining > 0 {
        let chunk = try file.read(frameCount: AVAudioFrameCount(min(remaining, 1 << 20)))
        guard chunk.frameLength > 0 else { break }
        for c in channels.indices {
            guard case .float(let samples) = chunk.channelData(c) else { throw AudioError.notFloat(url) }
            channels[c].append(addingCapacity: samples.count) { out in
                for i in samples.indices { out.append(samples[i]) }
            }
        }
        remaining -= chunk.frameLength
    }
    return Audio(channels: channels, rate: format.sampleRate)
}

func fill(_ buffer: AVAudioPCMBuffer, with channels: [[Float]], source url: URL) throws(AudioError) {
    let frames = channels.first?.count ?? 0
    buffer.frameLength = AVAudioFrameCount(frames)
    for (c, samples) in channels.enumerated() {
        switch buffer.mutableChannelData(c) {
        case .float(var span):
            for i in span.indices { span[i] = samples[i] }
        default:
            throw .notFloat(url)
        }
    }
}

func writeAudio(_ audio: Audio, to url: URL) throws {
    let file = try createAudioFile(url, rate: audio.rate, channels: audio.channels.count)
    let buffer = try makeBuffer(file.processingFormat, frames: AVAudioFrameCount(audio.frameCount))
    try fill(buffer, with: audio.channels, source: url)
    try file.write(from: buffer)
}
