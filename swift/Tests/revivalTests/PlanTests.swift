import Foundation
import Testing

@testable import revival

struct PlanTests {
    func timeline(sections: [Double], phrases: [Double] = [], barSeconds: Double = 2.4, seconds: Double)
        -> MusicTimeline
    {
        MusicTimeline(
            beats: [], bars: Array(stride(from: 0, to: seconds, by: barSeconds)), bpm: nil, sections: sections,
            phrases: phrases, vocals: [], drums: [])
    }

    @Test(arguments: [12.0, 30, 60, 120])
    func `a song without usable sections still gets a restoration`(seconds: Double) {
        for phrases in [[], [seconds / 2]] {
            let plan = ShowPlan(timeline: timeline(sections: [0], phrases: phrases, seconds: seconds), seconds: seconds)
            #expect(!plan.hits.isEmpty)
            #expect(plan.tapeStarts.count == plan.hits.count - 1)
            let wave = RestorationWave(hits: plan.hits, tapeStarts: plan.tapeStarts, fps: 60, behindRows: 480)
            #expect(restoredWeight(wave.lead(at: seconds)) == 1)
        }
    }

    @Test(arguments: [2.4, 4.5, 9.0])
    func `the stem view opens before it closes`(barSeconds: Double) {
        let seconds = 45.1
        let plan = ShowPlan(
            timeline: timeline(sections: [9, 18, 27, 36], barSeconds: barSeconds, seconds: seconds), seconds: seconds)
        #expect(plan.collapseEnd - plan.explodeStart > 2.7)
        let path = retimed(flightPath, anchors: plan.cameraAnchors(seconds: seconds))
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.time < $1.time })
    }
}
