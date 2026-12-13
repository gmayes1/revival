import Accelerate
import Foundation

struct Onset {
    let time: Double
    let strength: Float
}

func detectOnsets(_ audio: Audio, lowHz: Double = 30, highHz: Double = 9000, minimumGap: Double = 0.09) -> [Onset] {
    let stft = STFT(log2n: 10, hopDivisor: 8)
    let binHz = stft.binHz(rate: audio.rate)
    let lo = Int(lowHz / binHz)
    let hi = Int(highHz / binHz)
    var flux = [Float]()
    var times = [Double]()
    var previous: [Float]?
    stft.analyze([audio.mono]) { frame, spectra in
        let power = spectra[0].power(through: hi)
        let magnitude = vForce.log1p(vDSP.multiply(100, vForce.sqrt(Array(power[lo...hi]))))
        if let previous {
            flux.append(vDSP.sum(vDSP.threshold(vDSP.subtract(magnitude, previous), to: 0, with: .zeroFill)))
        } else {
            flux.append(0)
        }
        previous = magnitude
        times.append(stft.frameCenterSeconds(frame, rate: audio.rate))
    }
    let hopSeconds = stft.hopSeconds(rate: audio.rate)
    let radius = Int(0.25 / hopSeconds)
    var baseline = [Float](repeating: 0, count: flux.count)
    for i in flux.indices {
        var window = Array(flux[max(0, i - radius)...min(flux.count - 1, i + radius)])
        vDSP.sort(&window, sortOrder: .ascending)
        baseline[i] = window[window.count / 2]
    }
    let excess = vDSP.threshold(vDSP.subtract(flux, baseline), to: 0, with: .zeroFill)
    let scale = max(percentile(excess, 0.995), 1e-6)
    let floor = percentile(excess, 0.9)
    let reach = max(1, Int(0.03 / hopSeconds))
    var onsets = [Onset]()
    for i in reach..<(excess.count - reach) where excess[i] > floor {
        guard excess[i] == vDSP.maximum(excess[(i - reach)...(i + reach)]) else { continue }
        let strength = min(1, Float(pow(Double(excess[i] / scale), 0.7)))
        guard strength > 0.15 else { continue }
        let time = times[i] + 0.008
        if let last = onsets.last, time - last.time < minimumGap {
            if strength > last.strength { onsets[onsets.count - 1] = Onset(time: time, strength: strength) }
            continue
        }
        onsets.append(Onset(time: time, strength: strength))
    }
    return onsets
}

func runOnsets(args: [String]) throws {
    guard args.count >= 2 else { throw CommandError.usage("revival onsets <audio> <out.csv>") }
    let onsets = detectOnsets(try readAudio(URL(fileURLWithPath: args[0])))
    try (["seconds,strength"] + onsets.map { String(format: "%.4f,%.3f", $0.time, $0.strength) }).joined(
        separator: "\n"
    ).write(toFile: args[1], atomically: true, encoding: .utf8)
    print("\(onsets.count) onsets")
}
