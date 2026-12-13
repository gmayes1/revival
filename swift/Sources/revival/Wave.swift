import Foundation

struct WaveSample {
    var front: Float
    var crest: Float
}

func restoredWeight(_ lead: Double) -> Double {
    let x = min(1, max(0, (lead + 3) / 17))
    return x * x * (3 - 2 * x)
}

struct RestorationWave {
    struct Segment {
        let surgeStart: Double
        let from: Double
        let reach: Double
        let holdEnd: Double
    }

    let hits: [Double]
    let tapeStarts: [Double]
    let segments: [Segment]
    let opening: Double
    let surgeSeconds = 3.4
    static let ceiling = 18.0
    let ebb = 1.0
    let rate: Double
    let peakCrest: Float = 0.34
    static let midpoint = 5.5

    init(hits: [Double], tapeStarts: [Double], fps: Double, behindRows: Int) {
        precondition(tapeStarts.count == hits.count - 1)
        self.hits = hits
        self.tapeStarts = tapeStarts
        rate = fps
        opening = -Double(behindRows) - 30
        let surge = 3.4
        let ceiling = Self.ceiling
        let ebb = 1.0
        var segments = [Segment]()
        for (i, hit) in hits.enumerated() {
            let previous = segments.last
            let next = i + 1 < hits.count ? tapeStarts[i] : nil
            func from(_ s: Double) -> Double {
                previous.map { Self.tail($0, at: s, surge: surge, ebb: ebb, rate: fps) } ?? -Double(behindRows) - 30
            }
            var reach = ceiling
            var segment = Segment(surgeStart: hit, from: from(hit), reach: reach, holdEnd: .infinity)
            for _ in 0..<40 {
                var lo = hit - surge
                var hi = hit
                for _ in 0..<60 {
                    let s = (lo + hi) / 2
                    let lead = from(s) + (reach - from(s)) * Self.ease((hit - s) / surge)
                    if lead > Self.midpoint { lo = s } else { hi = s }
                }
                let start = (lo + hi) / 2
                guard let next else {
                    segment = Segment(surgeStart: start, from: from(start), reach: reach, holdEnd: .infinity)
                    break
                }
                let surgeEnd = start + surge
                let span = next - surgeEnd
                let fit = Self.midpoint + fps * span - fps * ebb * (1 - exp(-span / ebb))
                let newReach = min(ceiling, fit)
                let decay = Self.decaySeconds(reach: newReach, ebb: ebb, rate: fps)
                segment = Segment(
                    surgeStart: start, from: from(start), reach: newReach, holdEnd: max(surgeEnd, next - decay))
                if abs(newReach - reach) < 1e-7 { break }
                reach = newReach
            }
            segments.append(segment)
        }
        self.segments = segments
    }

    static func ease(_ u: Double) -> Double {
        let v = min(1, max(0, u))
        return 1 - pow(1 - v, 3)
    }

    static func decaySeconds(reach: Double, ebb: Double, rate: Double) -> Double {
        var lo = 0.0
        var hi = 120.0
        for _ in 0..<80 {
            let d = (lo + hi) / 2
            let lead = reach - rate * d + rate * ebb * (1 - exp(-d / ebb))
            if lead > midpoint { lo = d } else { hi = d }
        }
        return (lo + hi) / 2
    }

    static func tail(_ s: Segment, at t: Double, surge: Double, ebb: Double, rate: Double) -> Double {
        let end = s.surgeStart + surge
        if t < end { return s.from + (s.reach - s.from) * ease((t - s.surgeStart) / surge) }
        if t <= s.holdEnd { return s.reach }
        let d = t - s.holdEnd
        return s.reach - rate * d + rate * ebb * (1 - exp(-d / ebb))
    }

    func lead(at t: Double) -> Double {
        guard let i = segments.lastIndex(where: { $0.surgeStart <= t }) else { return opening }
        return Self.tail(segments[i], at: t, surge: surgeSeconds, ebb: ebb, rate: rate)
    }

    func crest(at t: Double) -> Float {
        guard let s = segments.last(where: { $0.surgeStart <= t }) else { return 0 }
        let u = (t - s.surgeStart) / surgeSeconds
        guard u < 1 else { return 0 }
        let attack = min(1, u / 0.04)
        return peakCrest * Float(pow(1 - u, 1.2) * attack * attack * (3 - 2 * attack))
    }

    func track(frames: Int, nowRow: Int) -> [WaveSample] {
        (-1..<frames).map { frame in
            let t = Double(frame) / rate
            return WaveSample(front: Float(Double(frame + nowRow) + lead(at: t)), crest: crest(at: t))
        }
    }

    func switches(until end: Double) -> [(time: Double, toRestored: Bool)] {
        var result = [(time: Double, toRestored: Bool)]()
        var t = 0.0
        var previous = restoredWeight(lead(at: 0)) >= 0.5
        let step = 1 / 48000.0
        while t < end {
            t += step
            let now = restoredWeight(lead(at: t)) >= 0.5
            if now != previous { result.append((t, now)) }
            previous = now
        }
        return result
    }
}
