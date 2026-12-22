import AVFoundation
import MusicUnderstanding

struct MusicTimeline: Sendable, Codable {
    let beats: [Double]
    let bars: [Double]
    let bpm: Float?
    let sections: [Double]
    let phrases: [Double]
    let vocals: [ClosedRange<Double>]
    let drums: [ClosedRange<Double>]
}

func isCurrent(_ cache: URL, for source: URL) -> Bool {
    func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
    guard let cached = modified(cache), let written = modified(source) else { return false }
    return cached >= written
}

func analyzeTimeline(_ url: URL) async throws -> MusicTimeline {
    let cache = URL(fileURLWithPath: url.path + ".timeline.json")
    if isCurrent(cache, for: url), let data = try? Data(contentsOf: cache),
        let timeline = try? JSONDecoder().decode(MusicTimeline.self, from: data)
    {
        return timeline
    }
    let timeline = try await analyzeTimelineFresh(url)
    try JSONEncoder().encode(timeline).write(to: cache, options: .atomic)
    return timeline
}

func analyzeTimelineFresh(_ url: URL) async throws -> MusicTimeline {
    let session = try await MusicUnderstandingSession(asset: AVURLAsset(url: url))
    let result = try await session.analyze(for: [.rhythm, .structure, .instrumentActivity])
    guard let rhythm = result.rhythm else { throw RenderError.setup("no rhythm result") }
    func ranges(_ instrument: InstrumentActivityResult.Instrument) -> [ClosedRange<Double>] {
        (result.instrumentActivity?.ranges[instrument] ?? []).map { $0.start.seconds...$0.end.seconds }
    }
    return MusicTimeline(
        beats: rhythm.beats.map(\.seconds),
        bars: rhythm.bars.map(\.seconds),
        bpm: rhythm.beatsPerMinute,
        sections: result.structure?.sections.map(\.start.seconds) ?? [],
        phrases: result.structure?.phrases.map(\.start.seconds) ?? [],
        vocals: ranges(.vocal),
        drums: ranges(.drum))
}

func runRhythm(args: [String]) async throws {
    guard let path = args.first else { throw CommandError.usage("revival rhythm <audio>") }
    let t = try await analyzeTimelineFresh(URL(fileURLWithPath: path))
    func list(_ v: [Double]) -> String { v.map { String(format: "%.2f", $0) }.joined(separator: " ") }
    print("bpm \(t.bpm.map { String($0) } ?? "none")  beats \(t.beats.count)  bars \(t.bars.count)")
    print("bars: \(list(t.bars))")
    print("sections: \(list(t.sections))")
    print("phrases: \(list(t.phrases))")
    print(
        "vocals: \(t.vocals.map { String(format: "%.2f–%.2f", $0.lowerBound, $0.upperBound) }.joined(separator: " "))")
    print("drums: \(t.drums.map { String(format: "%.2f–%.2f", $0.lowerBound, $0.upperBound) }.joined(separator: " "))")
    print("beats: \(list(t.beats))")
}
