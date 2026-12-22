import Accelerate
import Foundation
import Testing

@testable import revival

struct STFTTests {
    @Test(arguments: [4, 8, 32])
    func `unmodified frames reconstruct the input`(hopDivisor: Int) {
        var generator = SeededGenerator(seed: 5)
        let noise = (0..<Int(rate / 2)).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        let out = STFT(log2n: 10, hopDivisor: hopDivisor).process([noise]) { _, _ in }
        #expect(out[0].count == noise.count)
        #expect(levelDB(vDSP.subtract(out[0], noise)) - levelDB(noise) < -100)
    }

    @Test func `analysis visits every frame the synthesis would`() {
        let stft = STFT(log2n: 10, hopDivisor: 4)
        let samples = 5000
        var frames = 0
        stft.analyze([[Float](repeating: 0, count: samples)]) { _, _ in frames += 1 }
        #expect(frames == stft.frameCount(samples: samples))
    }
}

struct AlignmentTests {
    @Test func `cross-correlation finds an integer lag`() {
        var generator = SeededGenerator(seed: 9)
        let a = (0..<4096).map { _ in Float.random(in: -1...1, using: &generator) }
        let b = [Float](repeating: 0, count: 37) + a.dropLast(37)
        let c = crossCorrelate(a, b, phat: true)
        #expect(vDSP.indexOfMaximum(c).0 == 37)
    }

    @Test func `delay tracking recovers a constant offset`() {
        var generator = SeededGenerator(seed: 13)
        let source = (0..<Int(rate * 4)).map { _ in Float.random(in: -1...1, using: &generator) }
        let reference = Array(source.dropFirst(250))
        let track = trackDelay(ref: reference, src: source, offset: 250, ratio: 1, rate: rate)
        #expect(track.confidence.count { $0 > 8 } >= 3)
        for (delay, confidence) in zip(track.delays, track.confidence) where confidence > 0 {
            #expect(abs(delay - 250) < 0.05)
            #expect(confidence > 8)
        }
    }

    @Test func `fractional delay matches the analytic signal`() {
        let hz = 440.0
        let delay = 10.25
        let source = (0..<8192).map { Float(sin(2 * .pi * hz * Double($0) / rate)) }
        let out = applyDelay(
            source, times: [0, 8191], delays: [delay, delay], count: 8192, table: sincTable(taps: 32, phases: 1024))
        let expected = (0..<8192).map { Float(sin(2 * .pi * hz * (Double($0) + delay) / rate)) }
        let middle = 100..<8000
        #expect(levelDB(vDSP.subtract(Array(out[middle]), Array(expected[middle]))) < -50)
    }
}

struct CombineTests {
    @Test(arguments: [44100, 44100 + 900])
    func `a lone reference comes back whole`(count: Int) {
        var generator = SeededGenerator(seed: 17)
        let x = (0..<count).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        let reference = Channel(tape: 0, samples: x, mask: [Bool](repeating: true, count: count))
        let out = coherentCombine(channels: [reference], refIndex: 0, rate: rate, tau: 0.25, floorDB: -18).direct
        #expect(out.count == count)
        let tail = 2048..<count
        #expect(vDSP.maximumMagnitude(vDSP.subtract(Array(out[tail]), Array(x[tail]))) < 1e-3)
    }
}

struct MixSpecTests {
    @Test func `decodes the bold spec format`() throws {
        let json =
            #"{"stems":[{"file":"a.wav","gain":5,"eq":[{"type":"highpass","f":120},{"type":"parametric","f":2800,"g":5,"bw":1.2}]}],"master":[{"type":"highshelf","f":4200,"g":7}],"limiter":false,"out":"x.wav"}"#
        let spec = try JSONDecoder().decode(MixSpec.self, from: Data(json.utf8))
        let eq = try #require(spec.stems.first?.eq)
        #expect(eq.map(\.kind) == [.highpass, .parametric])
        #expect(eq[1].bandwidth == 1.2)
        #expect(spec.master.first?.kind == .highshelf)
    }

    @Test func `rejects an unknown filter type`() {
        let json = #"{"stems":[],"master":[{"type":"notch","f":100}],"limiter":true,"out":"x.wav"}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(MixSpec.self, from: Data(json.utf8)) }
    }
}
