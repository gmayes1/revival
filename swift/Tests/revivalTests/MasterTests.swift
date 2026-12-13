import Accelerate
import Foundation
import Testing
@testable import revival

struct MasterTests {
    func noise(seconds: Double, level: Float, seed: UInt64) -> Audio {
        var generator = SeededGenerator(seed: seed)
        let channel = { (0..<Int(rate * seconds)).map { _ in Float.random(in: -level...level, using: &generator) } }
        return Audio(channels: [channel(), channel()], rate: rate)
    }

    @Test func `FLAC round trip stays within 24-bit quantisation`() throws {
        let audio = noise(seconds: 2, level: 0.5, seed: 31)
        let url = FileManager.default.temporaryDirectory.appending(path: "revival-\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeAudio(audio, to: url)
        let back = try readAudio(url)
        #expect(back.frameCount == audio.frameCount)
        for (a, b) in zip(audio.channels, back.channels) {
            #expect(vDSP.maximumMagnitude(vDSP.subtract(a, b)) < 1e-6)
        }
    }

    @Test func `gated momentary blocks reproduce the integrated loudness`() async throws {
        let quiet = noise(seconds: 20, level: 0.05, seed: 32), loud = noise(seconds: 20, level: 0.4, seed: 33)
        let audio = Audio(channels: zip(quiet.channels, loud.channels).map { $0 + $1 }, rate: rate)
        let loudness = try await measureLoudness(audio)
        #expect(abs(gatedLoudness(loudness.momentary.map(\.lufs)) - loudness.integrated) < 0.1)
        #expect(loudness.integrated(from: 20, to: 40) - loudness.integrated(from: 0, to: 20) > 15)
    }

    @Test func `master meets the loudness target and the peak ceiling`() async throws {
        let audio = noise(seconds: 30, level: 0.9, seed: 34)
        let (output, _) = try await master(audio, targetLUFS: -16, peakDBFS: -1)
        let measured = try await measureLoudness(output)
        #expect(measured.samplePeak <= -1 + 1e-3)
        #expect(measured.integrated <= -16 + 0.05)
        #expect(measured.integrated > -16 - 0.05 || measured.samplePeak > -1 - 0.01)
    }
}
