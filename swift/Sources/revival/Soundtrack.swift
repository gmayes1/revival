import Accelerate
import Foundation

struct SoundtrackReport {
    let lagSamples: Int
    let restoredLUFS: Double
    let tapeLUFS: Double
    let tapeGainDB: Double
    let limited: Bool
    let truePeak: Double
}

func alignmentLag(_ reference: [Float], _ candidate: [Float], rate: Double, maxLag: Int = 400) -> Int {
    let window = min(Int(4 * rate), min(reference.count, candidate.count) - 2 * maxLag)
    guard window > 0 else { return 0 }
    let starts = [0.15, 0.5, 0.85].map {
        Int(Double(min(reference.count, candidate.count) - window - 2 * maxLag) * $0) + maxLag
    }
    var best = (lag: 0, score: -Float.infinity)
    for lag in -maxLag...maxLag {
        var score: Float = 0
        for s in starts {
            let a = reference[s..<(s + window)]
            let b = candidate[(s - lag)..<(s - lag + window)]
            score += vDSP.dot(a, b) / max(sqrt(vDSP.sumOfSquares(a) * vDSP.sumOfSquares(b)), 1e-12)
        }
        if score > best.score { best = (lag, score) }
    }
    return best.lag
}

func buildSoundtrack(
    restoredURL: URL, tapeURL: URL, startSeconds: Double, seconds: Double, wave: RestorationWave, output: URL
) async throws -> SoundtrackReport {
    let restored = try readAudio(restoredURL, duration: seconds)
    let rate = restored.rate
    let margin = 0.05
    let lead = min(margin, max(0, startSeconds))
    let wide = try readAudio(tapeURL, start: startSeconds - lead, duration: seconds + lead + margin)
    guard wide.rate == rate, wide.channels.count == restored.channels.count else {
        throw RenderError.setup("tape format differs from the restored clip")
    }
    let pad = Int((lead * rate).rounded())
    let lag = alignmentLag(restored.mono, Array(wide.mono[pad...]), rate: rate)
    let n = restored.frameCount
    let tapeRaw = Audio(channels: wide.channels.map { excerpt($0, from: pad - lag, count: n) }, rate: rate)

    let restoredLoudness = try await measureLoudness(restored).integrated
    let tapeLoudness = try await measureLoudness(tapeRaw).integrated
    let gainDB = restoredLoudness - tapeLoudness
    let plain = Audio(channels: tapeRaw.channels.map { vDSP.multiply(Float(pow(10, gainDB / 20)), $0) }, rate: rate)
    let limited = truePeak(plain.channels) > -1
    let tape = limited ? try peakLimit(tapeRaw, gainDB: gainDB) : plain

    var weights = [Float](repeating: 0, count: n)
    for k in 0..<n {
        weights[k] = Float(restoredWeight(wave.lead(at: Double(k) / rate)))
    }
    let channels = zip(restored.channels, tape.channels).map { r, t in
        vDSP.add(t, vDSP.multiply(weights, vDSP.subtract(Array(r[0..<n]), Array(t[0..<n]))))
    }
    let mixed = Audio(channels: channels, rate: rate)
    try? FileManager.default.removeItem(at: output)
    try writeAudio(mixed, to: output)
    return SoundtrackReport(
        lagSamples: lag, restoredLUFS: restoredLoudness, tapeLUFS: try await measureLoudness(tape).integrated,
        tapeGainDB: gainDB, limited: limited, truePeak: truePeak(mixed.channels))
}
