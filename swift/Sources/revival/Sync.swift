import Foundation

struct BeatState {
    var rippleRadius: Float
    var rippleAmp: Float
    var pulse: Float
}

struct BeatClock {
    let beats: [Double]
    let strengths: [Float]
    let rippleSpeed: Float = 5.5
    let halfFrame: Double

    init(onsets: [Onset], bars: [Double], fps: Double) {
        halfFrame = 0.5 / fps
        beats = onsets.map(\.time)
        strengths = onsets.map { onset in
            let onBar = bars.contains { abs($0 - onset.time) < 0.05 }
            return onset.strength * (onBar ? 1.0 : 0.75)
        }
    }

    func state(at t: Double) -> BeatState {
        guard let i = beats.lastIndex(where: { $0 <= t + halfFrame }) else {
            return BeatState(rippleRadius: 0, rippleAmp: 0, pulse: 0)
        }
        let age = Float(max(0, t - beats[i]))
        let s = strengths[i]
        return BeatState(rippleRadius: age * rippleSpeed, rippleAmp: s * exp(-age / 0.9), pulse: s * exp(-age / 0.16))
    }
}

func snapped(_ path: [CameraKey], to bars: [Double], within: Float = 1.6) -> [CameraKey] {
    var out = path
    for i in 1..<(path.count - 1) {
        guard let bar = bars.min(by: { abs(Float($0) - path[i].time) < abs(Float($1) - path[i].time) }) else {
            continue
        }
        let t = Float(bar)
        if abs(t - path[i].time) <= within, t > out[i - 1].time + 1, t < path[i + 1].time - 1 {
            out[i] = CameraKey(t, state: path[i].state)
        }
    }
    return out
}

func snap(_ t: Float, to bars: [Double]) -> Float {
    Float(bars.min(by: { abs(Float($0) - t) < abs(Float($1) - t) }) ?? Double(t))
}
