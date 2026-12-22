import AVFoundation
import Accelerate
import MusicUnderstanding
import Synchronization

package struct Loudness {
    let integrated: Double
    let samplePeak: Double
    let truePeak: Double
    let momentary: [(seconds: Double, lufs: Double)]

    func integrated(from start: Double, to end: Double) -> Double {
        gatedLoudness(momentary.filter { $0.seconds > start && $0.seconds <= end }.map(\.lufs))
    }
}

package func truePeak(_ channels: [[Float]], taps: Int = 49, factor: Int = 4) -> Double {
    var phases = [[Float]](repeating: [], count: factor)
    for j in 0..<taps {
        let x: Double = (Double(j) - Double(taps - 1) / 2) * Double.pi / Double(factor)
        let sinc: Double = x == 0 ? 1 : sin(x) / x
        let window: Double = 0.5 * (1 - cos(2 * Double.pi * Double(j) / Double(taps - 1)))
        let c = sinc * window
        if abs(c) > 1e-9 { phases[j % factor].append(Float(c)) }
    }
    var peak: Float = 0
    for channel in channels {
        for phase in phases {
            let zeros = [Float](repeating: 0, count: phase.count - 1)
            let padded: [Float] = zeros + channel + zeros + [0]
            peak = max(peak, vDSP.maximumMagnitude(vDSP.convolve(padded, withKernel: phase)))
        }
    }
    return 20 * log10(Double(peak))
}

func gatedLoudness(_ blocks: [Double]) -> Double {
    func mean(_ values: [Double]) -> Double {
        -0.691 + 10 * log10(values.map { pow(10, ($0 + 0.691) / 10) }.reduce(0, +) / Double(values.count))
    }
    let audible = blocks.filter { $0 > -70 }
    guard !audible.isEmpty else { return -.infinity }
    let threshold = mean(audible) - 10
    return mean(audible.filter { $0 > threshold })
}

private final class ChunkCursor: Sendable {
    let next = Mutex(0)
}

enum MasterError: Error, CustomStringConvertible {
    case noLoudness
    case silent
    case badFormat(channels: Int)
    case renderFailed(AVAudioEngineManualRenderingStatus)

    var description: String {
        switch self {
        case .noLoudness: "MusicUnderstanding returned no loudness result"
        case .silent: "the input is silent, so it has no loudness to match"
        case .badFormat(let channels): "no standard audio format for \(channels) channels"
        case .renderFailed(let status): "limiter render stopped with status \(status.rawValue)"
        }
    }
}

func standardFormat(_ audio: Audio) throws(MasterError) -> AVAudioFormat {
    guard
        let format = AVAudioFormat(
            standardFormatWithSampleRate: audio.rate, channels: AVAudioChannelCount(audio.channels.count))
    else {
        throw .badFormat(channels: audio.channels.count)
    }
    return format
}

func readOnlyChunks(_ audio: Audio, frames: Int = 1 << 18) throws -> [AVReadOnlyAudioPCMBuffer] {
    let format = try standardFormat(audio)
    return try stride(from: 0, to: audio.frameCount, by: frames).map { start in
        let end = min(start + frames, audio.frameCount)
        let buffer = try makeBuffer(format, frames: AVAudioFrameCount(end - start))
        try fill(buffer, with: audio.channels.map { Array($0[start..<end]) }, source: URL(fileURLWithPath: "memory"))
        return AVReadOnlyAudioPCMBuffer(copying: buffer)
    }
}

package func measureLoudness(_ audio: Audio) async throws -> Loudness {
    let chunks = try readOnlyChunks(audio)
    let cursor = ChunkCursor()
    let provider = AsyncStream<AVReadOnlyAudioPCMBuffer> {
        cursor.next.withLock { index in
            guard index < chunks.count else { return nil }
            defer { index += 1 }
            return chunks[index]
        }
    }
    let session = MusicUnderstandingSession(audioProvider: provider)
    guard let result = try await session.analyze(for: [.loudness]).loudness else { throw MasterError.noLoudness }
    let peak = audio.channels.map { vDSP.maximumMagnitude($0) }.max() ?? 0
    return Loudness(
        integrated: Double(result.integrated.value),
        samplePeak: 20 * log10(Double(peak)),
        truePeak: truePeak(audio.channels),
        momentary: result.momentary.map { ($0.time.seconds, Double($0.value)) })
}

func peakLimit(_ audio: Audio, gainDB: Double) throws -> Audio {
    let format = try standardFormat(audio)
    let engine = AVAudioEngine()
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    let player = AVAudioPlayerNode()
    let bus = AVAudioMixerNode()
    let limiter = makePeakLimiter()
    engine.attach(player)
    engine.attach(bus)
    engine.attach(limiter)
    try engine.connectNode(player, to: bus, format: format)
    try engine.connectNode(bus, to: limiter, format: format)
    try engine.connectNode(limiter, to: engine.mainMixerNode, format: format)
    player.volume = pow(10, Float(gainDB) / 20)
    let source = try makeBuffer(format, frames: AVAudioFrameCount(audio.frameCount))
    try fill(source, with: audio.channels, source: URL(fileURLWithPath: "memory"))
    player.scheduleBuffer(source)
    try engine.start()
    defer { engine.stop() }
    try player.playAudio()

    var channels = [[Float]](repeating: [], count: audio.channels.count)
    for c in channels.indices { channels[c].reserveCapacity(audio.frameCount) }
    let rendered = try makeBuffer(engine.manualRenderingFormat, frames: engine.manualRenderingMaximumFrameCount)
    while engine.manualRenderingSampleTime < audio.frameCount {
        let count = min(
            AVAudioFrameCount(Int64(audio.frameCount) - engine.manualRenderingSampleTime), rendered.frameCapacity)
        let status = try engine.renderOffline(count, to: rendered)
        guard status == .success else { throw MasterError.renderFailed(status) }
        let chunk = AVReadOnlyAudioPCMBuffer(copying: rendered)
        for c in channels.indices {
            guard case .float(let samples) = chunk.channelData(c) else {
                throw AudioError.notFloat(URL(fileURLWithPath: "memory"))
            }
            channels[c].append(addingCapacity: samples.count) { out in
                for i in samples.indices { out.append(samples[i]) }
            }
        }
    }
    return Audio(channels: channels, rate: audio.rate)
}

func master(_ input: Audio, targetLUFS: Double, peakDBTP: Double) async throws -> (audio: Audio, preGainDB: Double) {
    let before = try await measureLoudness(input)
    guard before.integrated.isFinite else { throw MasterError.silent }
    let preGain = targetLUFS - before.integrated + 1
    let limited = try peakLimit(input, gainDB: preGain)
    let after = try await measureLoudness(limited)
    let scale = Float(min(pow(10, (targetLUFS - after.integrated) / 20), pow(10, (peakDBTP - after.truePeak) / 20)))
    return (Audio(channels: limited.channels.map { vDSP.multiply(scale, $0) }, rate: input.rate), preGain)
}

func fullMinutes(seconds: Double) -> [Double] {
    (0..<Int(max(0, seconds) / 60)).map { Double($0) * 60 }
}

func runMaster(args: [String]) async throws {
    guard args.count >= 2 else {
        throw CommandError.usage("revival master <in> <out.flac|out.wav> [targetLUFS] [truePeakDBTP]")
    }
    let target = try number(args, 2, default: -16)
    let peak = try number(args, 3, default: -1)
    let (output, preGain) = try await master(
        try readAudio(URL(fileURLWithPath: args[0])), targetLUFS: target, peakDBTP: peak)
    try writeAudio(output, to: URL(fileURLWithPath: args[1]))
    let result = try await measureLoudness(output)
    let minutes = fullMinutes(seconds: Double(output.frameCount) / output.rate).map {
        String(format: "%.0f", result.integrated(from: $0, to: $0 + 60))
    }
    print(
        String(
            format: "%@: %.1f LUFS, true peak %.2f dBTP, sample peak %.2f dBFS, pre-gain %+.2f dB",
            URL(fileURLWithPath: args[1]).lastPathComponent, result.integrated, result.truePeak, result.samplePeak,
            preGain))
    print("  per-minute LUFS " + minutes.joined(separator: " "))
}
