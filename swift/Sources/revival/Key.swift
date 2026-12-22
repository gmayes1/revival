import AVFoundation
import Accelerate
import MusicUnderstanding

let pitchNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

func pitchClass(hz: Double) -> Int {
    let midi = 69 + 12 * log2(hz / 440)
    return ((Int(midi.rounded()) % 12) + 12) % 12
}

func chroma(_ audio: Audio, start: Double, duration: Double, lowHz: Double = 60, highHz: Double = 2500) -> [Double] {
    let stft = STFT(log2n: 14, hopDivisor: 4)
    let from = min(audio.frameCount, max(0, Int(start * audio.rate)))
    let count = min(audio.frameCount - from, max(0, Int(duration * audio.rate)))
    let mono = Array(audio.mono[from..<(from + count)])
    let binHz = stft.binHz(rate: audio.rate)
    let lo = Int(lowHz / binHz)
    let hi = Int(highHz / binHz)
    let classes = (0...hi).map { $0 < lo ? -1 : pitchClass(hz: Double($0) * binHz) }
    var sums = [Double](repeating: 0, count: 12)
    stft.analyze([mono]) { _, spectra in
        let magnitude = vForce.sqrt(spectra[0].power(through: hi))
        for k in lo...hi { sums[classes[k]] += Double(magnitude[k]) }
    }
    let total = sums.reduce(0, +)
    return sums.map { $0 / max(total, 1e-12) }
}

func bassHistogram(_ url: URL, from start: Double, to end: Double) throws -> [Double] {
    var sums = [Double](repeating: 0, count: 12)
    let text = try String(contentsOf: url, encoding: .utf8)
    for line in text.split(separator: "\n").dropFirst() {
        let fields = line.split(separator: ",").compactMap { Double($0) }
        guard fields.count >= 3, fields[0] >= start, fields[0] < end, fields[1] > 0 else { continue }
        sums[pitchClass(hz: fields[1])] += fields[2]
    }
    let total = sums.reduce(0, +)
    return sums.map { $0 / max(total, 1e-12) }
}

func runKey(args: [String]) async throws {
    guard args.count == 3 || args.count >= 5 else {
        throw CommandError.usage(
            "revival key <audio> <harmonicStem> <stemOffsetSeconds> [bassTrack.csv bassOffsetSeconds]")
    }
    let url = URL(fileURLWithPath: args[0])
    let session = try await MusicUnderstandingSession(asset: AVURLAsset(url: url))
    let result = try await session.analyze(for: [.key, .rhythm, .structure])
    for range in result.key?.ranges ?? [] {
        print(
            String(
                format: "key %.2f–%.2f s: %@ %@", range.range.start.seconds, range.range.end.seconds,
                range.value.tonic.rawValue, range.value.mode.rawValue))
    }
    func list(_ ranges: [CMTimeRange]) -> String {
        ranges.map { String(format: "%.2f", $0.start.seconds) }.joined(separator: " ")
    }
    if let structure = result.structure {
        print("sections: " + list(structure.sections))
        print("segments: " + list(structure.segments))
        print("phrases: " + list(structure.phrases))
    }
    if let rhythm = result.rhythm {
        print("bars: " + rhythm.bars.map { String(format: "%.2f", $0.seconds) }.joined(separator: " "))
    }
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let stem = try readAudio(URL(fileURLWithPath: args[1]))
    let profile = chroma(stem, start: try number(args[2]), duration: duration)
    print(
        "chroma (per mille): "
            + (0..<12).map { "\(pitchNames[$0]) \(Int((profile[$0] * 1000).rounded()))" }.joined(separator: " "))
    if args.count >= 5 {
        let offset = try number(args[4])
        let bass = try bassHistogram(URL(fileURLWithPath: args[3]), from: offset, to: offset + duration)
        print(
            "bass (per mille): "
                + (0..<12).map { "\(pitchNames[$0]) \(Int((bass[$0] * 1000).rounded()))" }.joined(separator: " "))
    }
}
