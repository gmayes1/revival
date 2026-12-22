import Accelerate
import Foundation
import Testing

@testable import revival

struct OnsetTests {
    func hits(_ times: [Double], noise: Float, seed: UInt64) -> Audio {
        var generator = SeededGenerator(seed: seed)
        var samples = (0..<Int(rate * 12)).map { _ in Float.random(in: -noise...noise, using: &generator) }
        for t in times {
            let start = Int(t * rate)
            for i in 0..<Int(0.08 * rate) where start + i < samples.count {
                let decay = exp(-Float(i) / Float(0.012 * rate))
                samples[start + i] += decay * Float.random(in: -0.8...0.8, using: &generator)
            }
        }
        return Audio(channels: [samples], rate: rate)
    }

    @Test func `drum onsets land within 3 ms of each hit`() {
        let times = stride(from: 0.5, to: 11.5, by: 0.37).map { $0 }
        let found = detectDrumOnsets(hits(times, noise: 0.002, seed: 3))
        #expect(found.count == times.count)
        for t in times {
            let nearest = found.map { abs($0.time - t) }.min() ?? 1
            #expect(nearest < 0.003)
        }
    }

    @Test func `silent drums hand the whole show to the mix`() {
        let mix = hits(stride(from: 0.5, to: 11.5, by: 0.5).map { $0 }, noise: 0.002, seed: 5)
        let silent = Audio(channels: [[Float](repeating: 0, count: mix.frameCount)], rate: rate)
        let found = detectShowOnsets(mix: mix, drums: silent, drumsOffset: 0)
        #expect(found.count == detectOnsets(mix).count)
        #expect(found.count >= 20)
    }

    @Test func `mix onsets fill in where the drums drop out`() {
        let early = stride(from: 0.5, to: 2, by: 0.5).map { $0 }
        let mix = hits(stride(from: 0.5, to: 11.5, by: 0.5).map { $0 }, noise: 0.002, seed: 6)
        let found = detectShowOnsets(mix: mix, drums: hits(early, noise: 0.0001, seed: 7), drumsOffset: 0)
        #expect(found.count { $0.time > 3 } >= 15)
    }

    @Test func `very short audio has no onsets`() {
        let blip = Audio(channels: [[Float](repeating: 0.1, count: 64)], rate: rate)
        #expect(detectOnsets(blip).isEmpty)
        #expect(detectDrumOnsets(blip).isEmpty)
    }

    @Test func `multi-resolution bands keep each band's average energy`() {
        var generator = SeededGenerator(seed: 4)
        let noise = (0..<Int(rate * 4)).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        let analysis = MultiResolution(bands: 64, lowHz: 40, highHz: 4500, rate: rate)
        let rows = 400
        let mixed = analysis.energies(noise, startSeconds: 0.5, rows: rows, fps: 120)
        let reference = bandEnergies(
            noise, rate: rate, startSeconds: 0.5, rows: rows, fps: 120, filterbank: analysis.windows[0].filterbank,
            bands: 64)
        let a = columnSums(mixed, rows: rows, bands: 64)
        let b = columnSums(reference, rows: rows, bands: 64)
        for band in 0..<64 {
            #expect(abs(10 * log10(a[band] / b[band])) < 0.01)
        }
    }
}
