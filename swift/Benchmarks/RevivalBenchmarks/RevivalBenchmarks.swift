import Benchmark
import Foundation
import revival

struct Noise {
    var state: UInt64

    mutating func next() -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Int64(bitPattern: state >> 11) - (1 << 52)) / Float(1 << 52)
    }
}

func performance(seconds: Double, rate: Double, seed: UInt64) -> [Float] {
    var noise = Noise(state: seed)
    let count = Int(seconds * rate)
    return (0..<count).map { i in
        let t = Double(i) / rate
        let tones = 0.3 * sin(2 * .pi * 98 * t) + 0.2 * sin(2 * .pi * 196 * t) + 0.1 * sin(2 * .pi * 1250 * t)
        let envelope = 0.6 + 0.4 * sin(2 * .pi * 1.7 * t)
        return Float(tones * envelope) + 0.05 * noise.next()
    }
}

func taped(_ signal: [Float], delay: Int, hiss: Float, seed: UInt64) -> [Float] {
    var noise = Noise(state: seed)
    return (0..<signal.count).map { i in
        (i >= delay ? signal[i - delay] : 0) + hiss * noise.next()
    }
}

let benchmarks: @Sendable () -> Void = {
    Benchmark.defaultConfiguration = .init(
        metrics: [.wallClock, .cpuTotal, .mallocCountTotal, .peakMemoryResident],
        timeUnits: .milliseconds,
        maxDuration: .seconds(10),
        maxIterations: 20
    )

    let rate = 44100.0
    let show = performance(seconds: 30, rate: rate, seed: 1)
    let stereo = [show, taped(show, delay: 7, hiss: 0.01, seed: 2)]
    let audio = Audio(channels: stereo, rate: rate)

    Benchmark("tightenBass, 30 s stereo") { benchmark in
        for _ in benchmark.scaledIterations {
            blackHole(tightenBass(stereo, rate: rate, settings: .standard))
        }
    }

    Benchmark("truePeak, 30 s stereo") { benchmark in
        for _ in benchmark.scaledIterations {
            blackHole(truePeak(stereo))
        }
    }

    Benchmark("measureLoudness, 30 s stereo") { benchmark in
        for _ in benchmark.scaledIterations {
            blackHole(try? await measureLoudness(audio))
        }
    }

    let source = performance(seconds: 60, rate: rate, seed: 3)
    let reference = Array(source[Int(20 * rate)..<Int(40 * rate)])
    Benchmark("locate, 20 s reference in 60 s source") { benchmark in
        for _ in benchmark.scaledIterations {
            blackHole(locate(ref: reference, src: source, rate: rate))
        }
    }

    let mask = [Bool](repeating: true, count: show.count)
    let channels = [
        Channel(tape: 0, samples: show, mask: mask),
        Channel(tape: 1, samples: taped(show, delay: 0, hiss: 0.05, seed: 4), mask: mask),
        Channel(tape: 2, samples: taped(show, delay: 0, hiss: 0.08, seed: 5), mask: mask),
    ]
    Benchmark("coherentCombine, 3 tapes, 30 s") { benchmark in
        for _ in benchmark.scaledIterations {
            blackHole(coherentCombine(channels: channels, refIndex: 0, rate: rate, tau: 0.25, floorDB: -18))
        }
    }
}
