import Accelerate

struct ComplexFFT {
    let count: Int
    private let forwardTransform: vDSP.DiscreteFourierTransform<Float>
    private let inverseTransform: vDSP.DiscreteFourierTransform<Float>

    init(log2n: Int) {
        count = 1 << log2n
        do {
            forwardTransform = try vDSP.DiscreteFourierTransform(
                count: count, direction: .forward, transformType: .complexComplex, ofType: Float.self)
            inverseTransform = try vDSP.DiscreteFourierTransform(
                count: count, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
        } catch {
            preconditionFailure("vDSP has no \(count)-point complex DFT: \(error)")
        }
    }

    func forward(_ re: [Float], _ im: [Float], re outRe: inout [Float], im outIm: inout [Float]) {
        forwardTransform.transform(inputReal: re, inputImaginary: im, outputReal: &outRe, outputImaginary: &outIm)
    }

    func inverse(_ re: [Float], _ im: [Float], re outRe: inout [Float], im outIm: inout [Float]) {
        inverseTransform.transform(inputReal: re, inputImaginary: im, outputReal: &outRe, outputImaginary: &outIm)
    }
}

struct Spectrum {
    var re: [Float]
    var im: [Float]

    mutating func load(_ fft: ComplexFFT, re inputRe: [Float], im inputIm: [Float]) {
        fft.forward(inputRe, inputIm, re: &re, im: &im)
    }

    func power(through top: Int) -> [Float] {
        vDSP.add(vDSP.square(re[0...top]), vDSP.square(im[0...top]))
    }

    mutating func mirrorToNegativeFrequencies() {
        let n = re.count
        let half = n / 2
        im[0] = 0
        im[half] = 0
        re.replaceSubrange((half + 1)..<n, with: re[1..<half])
        im.replaceSubrange((half + 1)..<n, with: vDSP.negative(im[1..<half]))
        vDSP.reverse(&re[(half + 1)..<n])
        vDSP.reverse(&im[(half + 1)..<n])
    }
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

    func hopSeconds(rate: Double) -> Double { Double(hop) / rate }

    func frameCount(samples: Int) -> Int { (samples + n) / hop + 1 }

    func frameCenterSeconds(_ frame: Int, rate: Double) -> Double {
        Double(frame * hop - n / 2) / rate
    }

    func analyze(_ channels: [[Float]], body: (_ frame: Int, _ spectra: [Spectrum]) -> Void) {
        _ = frames(channels, synthesize: false) { frame, spectra in body(frame, spectra) }
    }

    func process(_ channels: [[Float]], body: (_ frame: Int, _ spectra: inout [Spectrum]) -> Void) -> [[Float]] {
        frames(channels, synthesize: true, body: body)
    }

    private func frames(_ channels: [[Float]], synthesize: Bool, body: (Int, inout [Spectrum]) -> Void) -> [[Float]] {
        let fft = ComplexFFT(log2n: log2n)
        let count = channels.first?.count ?? 0
        let window = periodicHann(n)
        let norm = Float(n) * Float(hopDivisor) * 0.375
        let zero = [Float](repeating: 0, count: n)
        let padded = channels.map { zero + $0 + zero }
        var output = synthesize ? channels.map { _ in [Float](repeating: 0, count: count + 2 * n) } : []
        var frameRe = zero
        var frameIm = zero
        var spectra = channels.map { _ in Spectrum(re: zero, im: zero) }

        var frame = 0
        var start = 0
        while start + n <= count + 2 * n {
            for c in channels.indices {
                vDSP.multiply(padded[c][start + half..<start + n], window[half..<n], result: &frameRe[0..<half])
                vDSP.multiply(padded[c][start..<start + half], window[0..<half], result: &frameRe[half..<n])
                spectra[c].load(fft, re: frameRe, im: zero)
            }
            body(frame, &spectra)
            if synthesize {
                for c in channels.indices {
                    spectra[c].mirrorToNegativeFrequencies()
                    fft.inverse(spectra[c].re, spectra[c].im, re: &frameRe, im: &frameIm)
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
