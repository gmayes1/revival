import Accelerate
import Foundation

package struct BassSettings: Sendable {
    var humpLow = 130.0
    var humpHigh = 260.0
    var referenceLow = 300.0
    var referenceHigh = 1200.0
    var humpAllowanceDB = 6.0
    var humpMaxCutDB = 9.0
    var attackSeconds = 0.03
    var releaseSeconds = 0.25
    var liftLow = 45.0
    var liftHigh = 110.0
    var liftDB = 4.0
    var highpass = 35.0
    var edgeHz = 25.0
    var log2n = 12
    var hopDivisor = 4

    static let neutral = BassSettings(humpAllowanceDB: 1000, liftDB: 0, highpass: 0)
}

package struct BassReport: Sendable {
    let meanCutDB: Double
    let maxCutDB: Double
    let framesCut: Double
}

private func band(_ bins: Int, binHz: Double, low: Double, high: Double, edge: Double) -> [Float] {
    (0..<bins).map { k in
        let f = Double(k) * binHz
        func ramp(_ x: Double) -> Double { x <= 0 ? 0 : x >= 1 ? 1 : 0.5 - 0.5 * cos(.pi * x) }
        return Float(ramp((f - low + edge) / (2 * edge)) * ramp((high + edge - f) / (2 * edge)))
    }
}

package func tightenBass(_ channels: [[Float]], rate: Double, settings s: BassSettings) -> (
    channels: [[Float]], report: BassReport
) {
    let stft = STFT(log2n: s.log2n, hopDivisor: s.hopDivisor)
    let half = stft.half
    let binHz = stft.binHz(rate: rate)

    let humpWeight = band(half + 1, binHz: binHz, low: s.humpLow, high: s.humpHigh, edge: s.edgeHz)
    let humpBins = Int((s.humpLow / binHz).rounded())..<Int((s.humpHigh / binHz).rounded())
    let referenceBins = Int((s.referenceLow / binHz).rounded())..<Int((s.referenceHigh / binHz).rounded())
    let lift = band(half + 1, binHz: binHz, low: s.liftLow, high: s.liftHigh, edge: s.edgeHz)
    let liftGain = Float(pow(10, s.liftDB / 20)) - 1
    let passBand =
        s.highpass > 0
        ? band(half + 1, binHz: binHz, low: s.highpass, high: rate, edge: s.edgeHz / 2)
        : [Float](repeating: 1, count: half + 1)
    let staticCurve = vDSP.multiply(passBand, vDSP.add(1, vDSP.multiply(liftGain, lift)))

    let frameSeconds = stft.hopSeconds(rate: rate)
    let attack = 1 - exp(-frameSeconds / s.attackSeconds)
    let release = 1 - exp(-frameSeconds / s.releaseSeconds)

    var sum = [Float](repeating: 0, count: half + 1)
    var gain = sum
    var cutDB = 0.0
    var cuts: [Double] = []

    let output = stft.process(channels) { _, spectra in
        vDSP.fill(&sum, with: 0)
        for spectrum in spectra { vDSP.add(sum, spectrum.power(through: half), result: &sum) }
        let hump = Double(vDSP.mean(sum[humpBins])) + 1e-20
        let reference = Double(vDSP.mean(sum[referenceBins])) + 1e-20
        let excess = 10 * log10(hump / reference) - s.humpAllowanceDB
        let wanted = min(s.humpMaxCutDB, max(0, excess))
        cutDB += (wanted > cutDB ? attack : release) * (wanted - cutDB)
        cuts.append(cutDB)

        let humpGain = Float(pow(10, -cutDB / 20)) - 1
        vDSP.multiply(staticCurve, vDSP.add(1, vDSP.multiply(humpGain, humpWeight)), result: &gain)
        for c in spectra.indices {
            vDSP.multiply(spectra[c].re[0...half], gain, result: &spectra[c].re[0...half])
            vDSP.multiply(spectra[c].im[0...half], gain, result: &spectra[c].im[0...half])
        }
    }

    let report = BassReport(
        meanCutDB: cuts.isEmpty ? 0 : cuts.reduce(0, +) / Double(cuts.count),
        maxCutDB: cuts.max() ?? 0,
        framesCut: cuts.isEmpty ? 0 : Double(cuts.count { $0 > 0.5 }) / Double(cuts.count))
    return (output, report)
}

func runBass(args: [String]) throws {
    guard args.count >= 2 else {
        throw CommandError.usage("revival bass <in> <out.wav> [liftDB] [humpAllowanceDB] [humpMaxCutDB]")
    }
    let defaults = BassSettings()
    var settings = defaults
    settings.liftDB = try number(args, 2, default: defaults.liftDB)
    settings.humpAllowanceDB = try number(args, 3, default: defaults.humpAllowanceDB)
    settings.humpMaxCutDB = try number(args, 4, default: defaults.humpMaxCutDB)
    var audio = try readAudio(URL(fileURLWithPath: args[0]))
    let (channels, report) = tightenBass(audio.channels, rate: audio.rate, settings: settings)
    audio.channels = channels
    try writeAudio(audio, to: URL(fileURLWithPath: args[1]))
    print(
        String(
            format: "hump cut: mean %.1f dB, max %.1f dB, active %.0f%% of frames", report.meanCutDB, report.maxCutDB,
            report.framesCut * 100))
}

extension BassSettings {
    package static let standard = BassSettings()
}
