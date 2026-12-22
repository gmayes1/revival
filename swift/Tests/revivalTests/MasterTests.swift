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
        let quiet = noise(seconds: 20, level: 0.05, seed: 32)
        let loud = noise(seconds: 20, level: 0.4, seed: 33)
        let audio = Audio(channels: zip(quiet.channels, loud.channels).map { $0 + $1 }, rate: rate)
        let loudness = try await measureLoudness(audio)
        #expect(abs(gatedLoudness(loudness.momentary.map(\.lufs)) - loudness.integrated) < 0.1)
        #expect(loudness.integrated(from: 20, to: 40) - loudness.integrated(from: 0, to: 20) > 15)
    }

    @Test func `master meets the loudness target and the peak ceiling`() async throws {
        let audio = noise(seconds: 30, level: 0.9, seed: 34)
        let (output, _) = try await master(audio, targetLUFS: -16, peakDBTP: -1)
        let measured = try await measureLoudness(output)
        #expect(measured.truePeak <= -1 + 1e-3)
        #expect(measured.samplePeak <= measured.truePeak)
        #expect(measured.integrated <= -16 + 0.05)
        #expect(measured.integrated > -16 - 0.05 || measured.truePeak > -1 - 0.01)
    }

    @Test func `true peak reads the analytic peak or slightly above`() {
        let quarterRate = (0..<4410).map { Float(sin(Double.pi / 2 * Double($0) + .pi / 4)) }
        #expect(abs(20 * log10(Double(vDSP.maximumMagnitude(quarterRate))) - -3.01) < 0.01)
        #expect((-0.01...0.15).contains(truePeak([quarterRate])))
        let step = 2 * Double.pi * 5000 / rate
        let fiveKilohertz = (0..<44100).map { Float(sin(step * (Double($0) + 0.5))) }
        #expect((-0.01...0.05).contains(truePeak([fiveKilohertz])))
    }

    @Test func `true peak covers the last sample`() {
        #expect(abs(truePeak([[Float](repeating: 0, count: 99) + [1]])) < 0.01)
    }

    @Test func `every full minute is reported`() {
        #expect(fullMinutes(seconds: 45).isEmpty)
        #expect(fullMinutes(seconds: 60) == [0])
        #expect(fullMinutes(seconds: 125) == [0, 60])
    }

    @Test func `the limiter keeps the audio in time`() throws {
        let audio = noise(seconds: 1, level: 0.1, seed: 35)
        let limited = try peakLimit(audio, gainDB: 0)
        #expect(limited.frameCount == audio.frameCount)
        #expect(alignmentLag(limited.channels[0], audio.channels[0], rate: rate, maxLag: 4000) == 0)
        #expect(levelDB(vDSP.subtract(limited.channels[0], audio.channels[0])) < -80)
    }
}
