import Accelerate

struct Spectrum {
    var re: [Float]
    var im: [Float]
}

func periodicHann(_ n: Int) -> [Float] {
    let phase = vDSP.multiply(2 * Float.pi / Float(n), vDSP.ramp(withInitialValue: Float(0), increment: 1, count: n))
    return vDSP.add(0.5, vDSP.multiply(-0.5, vForce.cos(phase)))
}

struct STFT {
    let log2n: Int
    let hopDivisor: Int
    var n: Int { 1 << log2n }
    var half: Int { n / 2 }
    var hop: Int { n / hopDivisor }

    func binHz(rate: Double) -> Double { rate / Double(n) }

    func frameCount(samples: Int) -> Int { (samples + n) / hop + 1 }

    func frameCenterSeconds(_ frame: Int, rate: Double) -> Double {
        Double(frame * hop - n / 2) / rate
    }

    func run(_ channels: [[Float]], synthesize: Bool, body: (_ frame: Int, _ spectra: inout [Spectrum]) -> Void) -> [[Float]] {
        let fft = CFFT(log2n: log2n)
        let count = channels.first?.count ?? 0
        let window = periodicHann(n)
        let norm = Float(n) * Float(hopDivisor) * 0.375
        let padding = [Float](repeating: 0, count: n)
        let padded = channels.map { padding + $0 + padding }
        var output = synthesize ? channels.map { _ in [Float](repeating: 0, count: count + 2 * n) } : []
        var frameRe = [Float](repeating: 0, count: n)
        var frameIm = frameRe
        var spectra = channels.map { _ in Spectrum(re: frameRe, im: frameRe) }

        var frame = 0
        var start = 0
        while start + n <= count + 2 * n {
            for c in channels.indices {
                vDSP.multiply(padded[c][start + half..<start + n], window[half..<n], result: &frameRe[0..<half])
                vDSP.multiply(padded[c][start..<start + half], window[0..<half], result: &frameRe[half..<n])
                vDSP.fill(&frameIm, with: 0)
                var spectrum = spectra[c]
                fft.run(frameRe, frameIm, &spectrum.re, &spectrum.im, inverse: false)
                spectra[c] = spectrum
            }
            body(frame, &spectra)
            if synthesize {
                for c in channels.indices {
                    spectra[c].im[0] = 0
                    spectra[c].im[half] = 0
                    for k in 1..<half {
                        spectra[c].re[n - k] = spectra[c].re[k]
                        spectra[c].im[n - k] = -spectra[c].im[k]
                    }
                    let spectrum = spectra[c]
                    fft.run(spectrum.re, spectrum.im, &frameRe, &frameIm, inverse: true)
                    vDSP.multiply(frameRe[0..<half], window[half..<n], result: &frameIm[half..<n])
                    vDSP.multiply(frameRe[half..<n], window[0..<half], result: &frameIm[0..<half])
                    vDSP.multiply(1 / norm, frameIm, result: &frameIm)
                    let previous = Array(output[c][start..<start + n])
                    vDSP.add(previous, frameIm, result: &output[c][start..<start + n])
                }
            }
            frame += 1
            start += hop
        }
        return output.map { Array($0[n..<n + count]) }
    }
}
