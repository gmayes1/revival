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
    let frames = AVAudioFrameCount(duration.map { min(Int64($0 * format.sampleRate), available) } ?? available)
    file.framePosition = first
    let buffer = try makeBuffer(format, frames: frames)
    try file.read(into: buffer, frameCount: frames)
    guard let data = buffer.floatChannelData else { throw AudioError.notFloat(url) }
    let count = Int(buffer.frameLength)
    let channels = (0..<Int(format.channelCount)).map { Array(UnsafeBufferPointer(start: data[$0], count: count)) }
    return Audio(channels: channels, rate: format.sampleRate)
}

func writeAudio(_ audio: Audio, to url: URL) throws {
    let file = try createFloatFile(url, rate: audio.rate, channels: audio.channels.count)
    let buffer = try makeBuffer(file.processingFormat, frames: AVAudioFrameCount(audio.frameCount))
    buffer.frameLength = AVAudioFrameCount(audio.frameCount)
    guard let data = buffer.floatChannelData else { throw AudioError.notFloat(url) }
    for (i, channel) in audio.channels.enumerated() { data[i].update(from: channel, count: audio.frameCount) }
    try file.write(from: buffer)
}
