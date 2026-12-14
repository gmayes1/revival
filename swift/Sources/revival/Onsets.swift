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

struct DrumBand {
    let lowHz: Double
    let highHz: Double
    let weight: Float
}

let drumBands = [
    DrumBand(lowHz: 30, highHz: 150, weight: 1),
    DrumBand(lowHz: 150, highHz: 4000, weight: 1),
    DrumBand(lowHz: 4000, highHz: 16000, weight: 0.5),
]

func pickPeaks(
    _ flux: [Float], times: [Double], hopSeconds: Double, minimumGap: Double, offset: Double, least: Float = 0.15
) -> [Onset] {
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
    guard excess.count > 2 * reach else { return onsets }
    for i in reach..<(excess.count - reach) where excess[i] > floor {
        guard excess[i] == vDSP.maximum(excess[(i - reach)...(i + reach)]) else { continue }
        let strength = min(1, Float(pow(Double(excess[i] / scale), 0.7)))
        guard strength > least else { continue }
        let time = times[i] + offset
        if let last = onsets.last, time - last.time < minimumGap {
            if strength > last.strength { onsets[onsets.count - 1] = Onset(time: time, strength: strength) }
            continue
        }
        onsets.append(Onset(time: time, strength: strength))
    }
    return onsets
}

func detectDrumOnsets(_ drums: Audio, offset: Double = 0.0048, minimumGap: Double = 0.09, gate: Float = 0.1) -> [Onset]
{
    let stft = STFT(log2n: 10, hopDivisor: 8)
    let binHz = stft.binHz(rate: drums.rate)
    let top = min(stft.half, Int(drumBands.last!.highHz / binHz))
    var history = [[Float]]()
    var flux = [[Float]](repeating: [], count: drumBands.count)
    var times = [Double]()
    stft.analyze([drums.mono]) { frame, spectra in
        let power = spectra[0].power(through: top)
        let magnitude = vForce.log1p(vDSP.multiply(100, vForce.sqrt(Array(power[0...top]))))
        if history.count == 2 {
            let lagged = history[0]
            var widened = lagged
            widened.replaceSubrange(1..<top, with: vDSP.maximum(Array(lagged[0..<(top - 1)]), Array(lagged[2...top])))
            widened = vDSP.maximum(widened, lagged)
            let rise = vDSP.threshold(vDSP.subtract(magnitude, widened), to: 0, with: .zeroFill)
            for (b, band) in drumBands.enumerated() {
                let lo = max(1, Int(band.lowHz / binHz))
                let hi = min(top, Int(band.highHz / binHz))
                flux[b].append(vDSP.sum(rise[lo...hi]))
            }
            history.removeFirst()
        } else {
            for b in drumBands.indices { flux[b].append(0) }
        }
        history.append(magnitude)
        times.append(stft.frameCenterSeconds(frame, rate: drums.rate))
    }
    let hopSeconds = stft.hopSeconds(rate: drums.rate)
    var all = [Onset]()
    for (b, band) in drumBands.enumerated() {
        all += pickPeaks(flux[b], times: times, hopSeconds: hopSeconds, minimumGap: 0.05, offset: offset).map {
            Onset(time: $0.time, strength: $0.strength * band.weight)
        }.filter { $0.strength >= 0.25 }
    }
    var total = [Float](repeating: 0, count: times.count)
    for (b, band) in drumBands.enumerated() {
        total = vDSP.add(total, vDSP.multiply(band.weight, flux[b]))
    }
    let floor = gate * percentile(total, 0.995)
    let reach = max(1, Int(0.03 / hopSeconds))
    all = all.filter { onset in
        let i = Int(((onset.time - offset - times[0]) / hopSeconds).rounded())
        let lo = max(0, i - reach)
        let hi = min(total.count - 1, i + reach)
        return lo <= hi && vDSP.maximum(total[lo...hi]) >= floor
    }
    all.sort { $0.time < $1.time }
    var merged = [Onset]()
    for onset in all {
        if let last = merged.last, onset.time - last.time < 0.03 {
            merged[merged.count - 1] = Onset(
                time: min(last.time, onset.time), strength: max(last.strength, onset.strength))
        } else {
            merged.append(onset)
        }
    }
    var spaced = [Onset]()
    for onset in merged {
        if let last = spaced.last, onset.time - last.time < minimumGap {
            if onset.strength > last.strength { spaced[spaced.count - 1] = onset }
        } else {
            spaced.append(onset)
        }
    }
    return spaced
}

func drumActivity(_ drums: Audio, at times: [Double], window: Double = 0.4) -> [Float] {
    let mono = drums.mono
    let half = Int(window / 2 * drums.rate)
    let levels = times.map { t -> Float in
        let center = Int(t * drums.rate)
        let lo = max(0, center - half)
        let hi = min(mono.count, center + half)
        guard hi > lo else { return -120 }
        return 20 * log10(max(vDSP.rootMeanSquare(mono[lo..<hi]), 1e-7))
    }
    let reference = percentile(levels, 0.95)
    return levels.map { $0 - reference }
}

func detectShowOnsets(mix: Audio, drums: Audio, drumsOffset: Double) -> [Onset] {
    let fromDrums = detectDrumOnsets(drums).map { Onset(time: $0.time - drumsOffset, strength: $0.strength) }
    let fromMix = detectOnsets(mix)
    let drumLevel = drumActivity(drums, at: fromDrums.map { $0.time + drumsOffset })
    let mixLevel = drumActivity(drums, at: fromMix.map { $0.time + drumsOffset })
    var result = zip(fromDrums, drumLevel).filter { $1 > -24 }.map(\.0)
    result += zip(fromMix, mixLevel).filter { $1 <= -24 }.map { Onset(time: $0.0.time, strength: $0.0.strength * 0.6) }
    result.sort { $0.time < $1.time }
    return result.filter { $0.time >= 0 }
}

func runOnsets(args all: [String]) throws {
    var args = all
    let drumsPath = takeOption("--drums", from: &args)
    let drumsOffset = try takeOption("--offset", from: &args).map(number) ?? 0
    let mode = takeOption("--mode", from: &args) ?? (drumsPath == nil ? "mix" : "show")
    guard args.count >= 2 else {
        throw CommandError.usage(
            "revival onsets <audio> <out.csv> [--drums drums.wav --offset s] [--mode mix|drums|show] [--gap s] [--gate f]"
        )
    }
    let audio = try readAudio(URL(fileURLWithPath: args[0]))
    let onsets: [Onset]
    switch mode {
    case "drums":
        onsets = detectDrumOnsets(
            audio, minimumGap: try takeOption("--gap", from: &args).map(number) ?? 0.09,
            gate: Float(try takeOption("--gate", from: &args).map(number) ?? 0.1))
    case "show":
        guard let drumsPath else { throw CommandError.usage("--mode show needs --drums") }
        onsets = detectShowOnsets(
            mix: audio, drums: try readAudio(URL(fileURLWithPath: drumsPath)), drumsOffset: drumsOffset)
    default: onsets = detectOnsets(audio)
    }
    try (["seconds,strength"] + onsets.map { String(format: "%.4f,%.3f", $0.time, $0.strength) }).joined(
        separator: "\n"
    ).write(toFile: args[1], atomically: true, encoding: .utf8)
    print("\(onsets.count) onsets")
}
