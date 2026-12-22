import Accelerate
import Foundation
import Testing

@testable import revival

struct SoundFieldTests {
    @Test(arguments: [-9.0, 2.0, 7.0])
    func `band readouts report the gain that was applied`(gainDB: Double) {
        let bands = 64
        let before = tone(440)
        let after = vDSP.multiply(Float(pow(10, gainDB / 20)), before)
        let analysis = MultiResolution(bands: bands, lowHz: 40, highHz: 4500, rate: rate)
        func levels(_ x: [Float]) -> [Float] {
            powerLevels(analysis.energies(x, startSeconds: 1, rows: 1, fps: 60))
        }
        #expect(abs(Double(levelChange(levels(after), levels(before), bands: 0...(bands - 1))) - gainDB) < 0.01)
    }
}

struct SoundtrackTests {
    @Test func `an excerpt past either end is padded with silence`() {
        let x: [Float] = [1, 2, 3, 4]
        #expect(excerpt(x, from: 1, count: 2) == [2, 3])
        #expect(excerpt(x, from: -2, count: 4) == [0, 0, 1, 2])
        #expect(excerpt(x, from: 3, count: 3) == [4, 0, 0])
        #expect(excerpt(x, from: 9, count: 2) == [0, 0])
        #expect(excerpt(x, from: -9, count: 2) == [0, 0])
    }

    @Test(arguments: [1.0, 6.0])
    func `alignment finds the lag in short and long clips`(seconds: Double) {
        var generator = SeededGenerator(seed: 41)
        let tape = (0..<Int(rate * seconds)).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        let restored = [Float](repeating: 0, count: 120) + tape.dropLast(120)
        #expect(alignmentLag(restored, tape, rate: rate) == 120)
    }
}

struct TimelineCacheTests {
    @Test func `a cache older than its audio is not used`() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "revival-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let audio = directory.appending(path: "a.wav")
        let cache = directory.appending(path: "a.wav.timeline.json")
        #expect(!isCurrent(cache, for: audio))
        try Data([1]).write(to: audio)
        try Data([1]).write(to: cache)
        func date(_ url: URL, _ seconds: Double) throws {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
        }
        try date(audio, 1000)
        try date(cache, 2000)
        #expect(isCurrent(cache, for: audio))
        try date(audio, 3000)
        #expect(!isCurrent(cache, for: audio))
    }
}

struct TuningTests {
    @Test func `a file shorter than one segment still gets a reading`() {
        let sharp = 440 * pow(2, 20.0 / 1200)
        let segments = tuning(samples: tone(sharp, seconds: 5), rate: rate, segmentSeconds: 30)
        #expect(segments.count == 1)
        #expect(abs((segments.first?.cents ?? 0) - 20) < 1)
    }
}
