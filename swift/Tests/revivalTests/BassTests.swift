import Accelerate
import Foundation
import Testing

@testable import revival

let rate = 44100.0

func tone(_ hz: Double, seconds: Double = 2, amplitude: Float = 0.3) -> [Float] {
    (0..<Int(rate * seconds)).map { amplitude * Float(sin(2 * .pi * hz * Double($0) / rate)) }
}

func levelDB(_ x: [Float]) -> Double {
    let middle = Array(x[x.count / 4..<3 * x.count / 4])
    return 20 * log10(Double(vDSP.rootMeanSquare(middle)) + 1e-12)
}

struct BassTests {
    @Test func `neutral settings pass audio through unchanged`() {
        var generator = SeededGenerator(seed: 3)
        let noise = (0..<Int(rate)).map { _ in Float.random(in: -0.2...0.2, using: &generator) }
        let (out, report) = tightenBass([noise, noise], rate: rate, settings: .neutral)
        let residual = vDSP.subtract(out[0], noise)
        #expect(levelDB(residual) - levelDB(noise) < -100)
        #expect(report.maxCutDB == 0)
    }

    @Test(arguments: [2.0, 4.0, 6.0])
    func `lift raises a low tone by the requested amount`(liftDB: Double) {
        var settings = BassSettings.neutral
        settings.liftDB = liftDB
        let input = tone(70)
        let (out, _) = tightenBass([input], rate: rate, settings: settings)
        #expect(abs(levelDB(out[0]) - levelDB(input) - liftDB) < 0.2)
    }

    @Test func `highpass removes subsonic content and keeps the bass`() {
        var settings = BassSettings.neutral
        settings.highpass = 35
        let (rumble, _) = tightenBass([tone(15)], rate: rate, settings: settings)
        let (bass, _) = tightenBass([tone(80)], rate: rate, settings: settings)
        #expect(levelDB(rumble[0]) - levelDB(tone(15)) < -30)
        #expect(abs(levelDB(bass[0]) - levelDB(tone(80))) < 0.1)
    }

    @Test func `hump cut engages when low mids dominate and stops at the cap`() {
        var settings = BassSettings.neutral
        settings.humpAllowanceDB = 0
        settings.humpMaxCutDB = 6
        let input = vDSP.add(tone(190), tone(600, amplitude: 0.003))
        let (out, report) = tightenBass([input], rate: rate, settings: settings)
        #expect(abs(report.maxCutDB - 6) < 0.1)
        #expect(abs(levelDB(out[0]) - levelDB(input) + 6) < 0.5)
    }

    @Test func `hump cut leaves a flat spectrum alone`() {
        var generator = SeededGenerator(seed: 7)
        let input = (0..<Int(rate * 2)).map { _ in Float.random(in: -0.2...0.2, using: &generator) }
        let (_, report) = tightenBass([input], rate: rate, settings: BassSettings())
        #expect(report.maxCutDB < 1.5)
        #expect(report.meanCutDB < 0.05)
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
