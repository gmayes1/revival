import Foundation

struct Song {
    let title: String
    let part: String?

    var credit: String { part.map { "\(title) (\($0))" } ?? title }

    static func parse(_ args: [String]) -> (Song, [String]) {
        var title = "St. Stephen"
        var part: String?
        var rest = [String]()
        var i = 0
        while i < args.count {
            if args[i] == "--title", i + 1 < args.count {
                title = args[i + 1]
                i += 2
                continue
            }
            if args[i] == "--part", i + 1 < args.count {
                part = args[i + 1]
                i += 2
                continue
            }
            rest.append(args[i])
            i += 1
        }
        return (Song(title: title, part: part), rest)
    }
}

struct ShowPlan {
    let hits: [Double]
    let tapeStarts: [Double]
    let phraseFallbacks: Int
    let explodeStart: Double
    let gainStart: Double
    let collapseEnd: Double
    let panels: [PanelWindow]

    init(timeline: MusicTimeline, seconds: Double) {
        let bars = timeline.bars
        let phrases = timeline.phrases
        func nearestPhrase(_ a: Double, _ b: Double, edge: Double) -> Double? {
            let middle = (a + b) / 2
            return phrases.filter { $0 > a + edge && $0 < b - edge }.min { abs($0 - middle) < abs($1 - middle) }
        }
        let latest = seconds - 9.4
        var picks = [Double]()
        for section in timeline.sections where section >= 4.5 && section <= latest + 0.5 {
            if let last = picks.last, section - last < 8 { continue }
            picks.append(section)
        }
        if picks.isEmpty { picks = [nearestPhrase(0, seconds, edge: 4.5) ?? seconds / 3] }
        if let first = picks.first, first > 16, let phrase = nearestPhrase(0, first, edge: 5) {
            picks.insert(phrase, at: 0)
        }
        var i = 0
        while i + 1 < picks.count {
            if picks[i + 1] - picks[i] > 32, let phrase = nearestPhrase(picks[i], picks[i + 1], edge: 8) {
                picks.insert(phrase, at: i + 1)
            } else {
                i += 1
            }
        }
        let hits = picks.map { Double(snap(Float($0), to: bars)) }
        var fallbacks = 0
        let tapeStarts = zip(hits.dropLast(), hits.dropFirst()).map { previous, hit -> Double in
            if let phrase = phrases.last(where: { $0 < hit - 0.05 && $0 > previous + 4 }) { return phrase }
            fallbacks += 1
            return hit - 2.7
        }
        self.hits = hits
        self.tapeStarts = tapeStarts
        phraseFallbacks = fallbacks

        let stretches = hits.indices.map { (start: hits[$0], end: $0 < tapeStarts.count ? tapeStarts[$0] : seconds) }
        let chosen =
            stretches.indices.first { $0 >= 2 && stretches[$0].end - stretches[$0].start >= 10 }
            ?? stretches.indices.dropFirst().max {
                stretches[$0].end - stretches[$0].start < stretches[$1].end - stretches[$1].start
            }
            ?? 0
        let stretch = stretches[chosen]
        let barsAfter = bars.filter { $0 > stretch.start + 1 }
        collapseEnd = min(stretch.end, seconds) - 0.15
        explodeStart = min(barsAfter.first ?? stretch.start + 2.7, max(stretch.start, collapseEnd - 2.8))
        gainStart = barsAfter.dropFirst().first ?? explodeStart + 2.6

        let blockedFrom = Float(explodeStart) - 0.6
        let blockedTo = Float(collapseEnd) + 0.6
        let windows = [
            PanelWindow(panel: .speed, start: snap(9.5, to: bars), end: snap(20, to: bars)),
            PanelWindow(panel: .spectrum, start: snap(27, to: bars), end: 43.1),
            PanelWindow(panel: .stems, start: snap(80.9, to: bars), end: snap(94.6, to: bars)),
            PanelWindow(panel: .spectrum, start: snap(99.9, to: bars), end: snap(107.9, to: bars)),
            PanelWindow(panel: .summary, start: snap(110.6, to: bars), end: Float(seconds) - 3),
        ]
        panels = windows.compactMap { w -> PanelWindow? in
            var start = w.start
            var end = w.end
            if end > blockedFrom && start < blockedTo {
                if start < blockedFrom { end = blockedFrom } else { start = max(start, blockedTo) }
            }
            guard end - start >= 4 else { return nil }
            return PanelWindow(panel: w.panel, start: start - 0.3, end: end - 0.3)
        }
    }

    func cameraAnchors(seconds: Double) -> [(Double, Double)] {
        [(0, 0), (43.29, explodeStart), (50.93, collapseEnd), (120, seconds)]
    }

    func describe() -> String {
        func list(_ v: [Double]) -> String { v.map { String(format: "%.2f", $0) }.joined(separator: " ") }
        let panelText = panels.map { String(format: "%@ %.1f–%.1f", "\($0.panel)", $0.start, $0.end) }.joined(
            separator: ", ")
        return """
            restorations: \(list(hits))
            tape returns: \(list(tapeStarts)) (\(phraseFallbacks) not on a phrase start)
            stems view: \(String(format: "%.2f–%.2f", explodeStart, collapseEnd))
            panels: \(panelText)
            """
    }
}
