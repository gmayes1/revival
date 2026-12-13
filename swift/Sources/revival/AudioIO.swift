import AVFoundation
import Accelerate

struct Audio {
    var channels: [[Float]]
    let rate: Double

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

    var description: String {
        switch self {
        case .cannotAllocate(let frames): "cannot allocate an audio buffer of \(frames) frames"
        case .notFloat(let url): "\(url.lastPathComponent) did not decode to float samples"
        case .conversionFailed(let url): "sample-rate conversion failed for \(url.lastPathComponent)"
        }
    }
}

func makeBuffer(_ format: AVAudioFormat, frames: AVAudioFrameCount) throws(AudioError) -> AVAudioPCMBuffer {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw .cannotAllocate(frames: frames) }
    return buffer
}

func createFloatFile(_ url: URL, rate: Double, channels: Int) throws -> AVAudioFile {
    let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: rate,
        AVNumberOfChannelsKey: channels,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
    ]
    return try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
}

func readAudio(_ url: URL, start: Double = 0, duration: Double? = nil) throws -> Audio {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    let first = AVAudioFramePosition(max(0, start) * format.sampleRate)
    let available = max(0, file.length - first)
    let total = Int(duration.map { min(Int64($0 * format.sampleRate), available) } ?? available)
    file.framePosition = first
    let chunk = try makeBuffer(format, frames: AVAudioFrameCount(min(max(total, 1), 1 << 20)))
    var channels = [[Float]](repeating: [], count: Int(format.channelCount))
    for c in channels.indices { channels[c].reserveCapacity(total) }
    var remaining = total
    while remaining > 0 {
        try file.read(into: chunk, frameCount: AVAudioFrameCount(min(remaining, Int(chunk.frameCapacity))))
        guard chunk.frameLength > 0 else { break }
        let copy = AVReadOnlyAudioPCMBuffer(copying: chunk)
        for c in channels.indices {
            guard case .float(let samples) = copy.channelData(c) else { throw AudioError.notFloat(url) }
            channels[c].append(addingCapacity: samples.count) { out in
                for i in samples.indices { out.append(samples[i]) }
            }
        }
        remaining -= Int(chunk.frameLength)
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
    let file = try createFloatFile(url, rate: audio.rate, channels: audio.channels.count)
    let buffer = try makeBuffer(file.processingFormat, frames: AVAudioFrameCount(audio.frameCount))
    try fill(buffer, with: audio.channels, source: url)
    try file.write(from: buffer)
}
