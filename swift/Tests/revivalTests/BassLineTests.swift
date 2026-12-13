import Accelerate
import Foundation
import Testing

@testable import revival

struct BassLineTests {
    let notes: [Double] = [55, 73.42, 82.41, 49, 61.74, 41.2, 98, 55]
    let noteSeconds = 0.5

    func harmonicTone(_ hz: (Int) -> Double, amplitudes: [Float], count: Int) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        var phases = [Double](repeating: 0, count: amplitudes.count)
        for i in 0..<count {
            let f0 = hz(i)
            var v: Float = 0
            for h in amplitudes.indices {
                phases[h] += 2 * .pi * f0 * Double(h + 1) / rate
                v += amplitudes[h] * Float(sin(phases[h]))
            }
            out[i] = v
        }
        return out
    }

    func scene() -> (bass: [Float], mix: [Float]) {
        let count = Int(rate * noteSeconds * Double(notes.count))
        let perNote = Int(rate * noteSeconds)
        let bass = harmonicTone(
            { notes[min(notes.count - 1, $0 / perNote)] }, amplitudes: [0.05, 0.15, 0.1, 0.07, 0.05, 0.03], count: count
        )
        var mix = bass
        for chord in [146.83, 196.0, 246.94] {
            mix = vDSP.add(mix, harmonicTone({ _ in chord }, amplitudes: [0.12, 0.06, 0.04, 0.02], count: count))
        }
        var generator = SeededGenerator(seed: 11)
        let noise = (0..<count).map { _ in Float.random(in: -0.02...0.02, using: &generator) }
        return (bass, vDSP.add(mix, noise))
    }

    @Test func `tracks a bass line under louder chords`() {
        let (_, mix) = scene()
        let line = trackBassLine(mix, rate: rate)
        var hits = 0
        var checked = 0
        for (t, hz) in line.hz.enumerated() {
            let time = line.firstFrameSeconds + Double(t) * line.hopSeconds
            let index = Int(time / noteSeconds)
            let into = time - Double(index) * noteSeconds
            guard time > 0, index < notes.count, into > 0.12, into < noteSeconds - 0.12 else { continue }
            checked += 1
            if hz > 0, abs(1200 * log2(hz / notes[index])) < 50 { hits += 1 }
        }
        #expect(checked > 50)
        #expect(Double(hits) / Double(checked) > 0.9)
    }

    @Test func `separation improves bass to interference ratio and nulls`() {
        let (bass, mix) = scene()
        let result = separateBassLine([mix], rate: rate)
        let before = levelDB(bass) - levelDB(vDSP.subtract(mix, bass))
        let after = levelDB(bass) - levelDB(vDSP.subtract(result.bass[0], bass))
        var oracle = result.line
        oracle.hz = oracle.hz.indices.map { t in
            let time = oracle.firstFrameSeconds + Double(t) * oracle.hopSeconds
            let index = Int(time / noteSeconds)
            return time > -0.05 && index < notes.count ? notes[max(0, index)] : 0
        }
        let perfect = separateBassLine([mix], rate: rate, line: oracle)
        let ceiling = levelDB(bass) - levelDB(vDSP.subtract(perfect.bass[0], bass))
        #expect(after > ceiling - 1)
        #expect(after > before + 5)
        #expect(after > 3)
        let null = vDSP.subtract(vDSP.add(result.bass[0], result.rest[0]), mix)
        #expect(levelDB(null) - levelDB(mix) < -100)
        #expect(result.report.tritoneDecoyDB > 3)
    }
}

struct WhitenerTests {
    @Test func `each bin is divided by the mean of its own window`() {
        var settings = BassLineSettings()
        settings.compression = 2
        var generator = SeededGenerator(seed: 21)
        let power = (0..<200).map { _ in Float.random(in: 0.1...4, using: &generator) }
        let white = Whitener(count: power.count, settings: settings)(power)
        for k in power.indices {
            let reach = max(settings.whitenMinBins, Int(Double(k) * settings.whitenFraction))
            let window = power[max(0, k - reach)..<min(power.count, k + reach + 1)]
            let mean = window.reduce(0, +) / Float(window.count)
            #expect(abs(white[k] - power[k] / (mean + 1e-9)) < 1e-4 * white[k])
        }
    }
}
