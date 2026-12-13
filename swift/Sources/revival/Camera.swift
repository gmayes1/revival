import simd

struct CameraState {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>
    var fov: Float
    var pastDecay: Float
    var roll: Float
}

struct CameraKey {
    let time: Float
    let state: CameraState

    init(_ time: Float, state: CameraState) {
        self.time = time
        self.state = state
    }

    init(_ time: Float, eye: SIMD3<Float>, target: SIMD3<Float>, fov: Float, past: Float, roll: Float = 0) {
        self.time = time
        state = CameraState(eye: eye, target: target, fov: fov, pastDecay: past, roll: roll)
    }
}

let flightPath: [CameraKey] = [
    CameraKey(0, eye: [0.0, 4.4, 6.8], target: [0, 0, -3.0], fov: 40, past: 10_000),
    CameraKey(6, eye: [-0.5, 1.5, 2.8], target: [0, 0.1, -2.5], fov: 48, past: 400),
    CameraKey(11, eye: [-1.15, 0.36, 0.95], target: [-0.6, 0.15, -2.5], fov: 55, past: 6, roll: -0.06),
    CameraKey(16.5, eye: [-0.25, 0.3, -0.55], target: [0.1, 0.15, -4.0], fov: 62, past: 6, roll: 0.04),
    CameraKey(21.5, eye: [0.45, 0.42, 0.25], target: [0.3, 0.12, -3.5], fov: 62, past: 8, roll: 0.06),
    CameraKey(24.6, eye: [0.7, 1.7, 2.3], target: [0, 0.2, -1.5], fov: 50, past: 10_000),
    CameraKey(30.5, eye: [2.6, 1.3, 1.4], target: [0, 0.15, -0.8], fov: 45, past: 10_000, roll: 0.03),
    CameraKey(35.5, eye: [0.5, 1.1, -7.6], target: [0, 0.1, -1.5], fov: 52, past: 10_000),
    CameraKey(40.5, eye: [1.7, 1.35, -6.2], target: [0, 0.15, -2.5], fov: 50, past: 10_000, roll: 0.04),
    CameraKey(43.5, eye: [3.7, 1.75, 0.5], target: [-0.1, 1.0, -2.0], fov: 51, past: 10_000),
    CameraKey(50, eye: [3.3, 1.6, 0.1], target: [-0.1, 0.95, -2.1], fov: 51, past: 10_000),
    CameraKey(55, eye: [-2.4, 1.3, 1.5], target: [0, 0.15, -1.0], fov: 46, past: 10_000, roll: -0.03),
    CameraKey(63, eye: [-1.0, 0.3, 0.6], target: [-0.3, 0.2, -3.0], fov: 58, past: 8, roll: -0.05),
    CameraKey(70, eye: [0.0, 0.3, -1.2], target: [0, 0.15, -5.0], fov: 68, past: 8, roll: 0.05),
    CameraKey(76.5, eye: [0.0, 1.15, 2.45], target: [0, 0.2, -2.0], fov: 50, past: 30),
    CameraKey(82, eye: [0.15, 0.55, 1.2], target: [0.1, 0.3, -2.5], fov: 52, past: 6),
    CameraKey(90, eye: [1.65, 0.62, 1.3], target: [0.1, 0.3, -1.5], fov: 48, past: 10_000, roll: 0.03),
    CameraKey(97, eye: [0.0, 2.6, 3.8], target: [0, 0, -2.0], fov: 45, past: 10_000),
    CameraKey(104, eye: [-0.7, 0.4, 0.9], target: [0.0, 0.3, -2.5], fov: 55, past: 8, roll: -0.04),
    CameraKey(111, eye: [0.6, 0.32, -0.8], target: [0.2, 0.2, -4.5], fov: 62, past: 8, roll: 0.05),
    CameraKey(116, eye: [0.0, 3.6, 5.5], target: [0, 0, -3.0], fov: 42, past: 10_000),
    CameraKey(120, eye: [0.0, 5.6, 8.2], target: [0, 0, -3.0], fov: 40, past: 10_000),
]

private func hermite<V: SIMD>(_ p0: V, _ p1: V, _ m0: V, _ m1: V, _ u: V.Scalar) -> V where V.Scalar: FloatingPoint {
    let u2 = u * u
    let u3 = u2 * u
    let two: V.Scalar = 2
    let three: V.Scalar = 3
    let h00 = two * u3 - three * u2 + 1
    let h10 = u3 - two * u2 + u
    let h01 = three * u2 - two * u3
    let h11 = u3 - u2
    return h00 * p0 + h10 * m0 + h01 * p1 + h11 * m1
}

func camera(at time: Float, path: [CameraKey] = flightPath) -> CameraState {
    let t = min(max(time, path.first!.time), path.last!.time)
    let i = min(path.lastIndex { $0.time <= t } ?? 0, path.count - 2)
    let a = path[i]
    let b = path[i + 1]
    let before = path[max(i - 1, 0)]
    let after = path[min(i + 2, path.count - 1)]
    let span = b.time - a.time
    let u = (t - a.time) / span
    func vector(_ key: CameraKey) -> SIMD8<Float> {
        SIMD8(
            key.state.eye.x, key.state.eye.y, key.state.eye.z, key.state.target.x, key.state.target.y,
            key.state.target.z, key.state.fov, key.state.roll)
    }
    func tangent(_ previous: CameraKey, _ next: CameraKey) -> SIMD8<Float> {
        let dt = next.time - previous.time
        return dt > 0 ? (vector(next) - vector(previous)) * (span / dt) : .zero
    }
    let v = hermite(vector(a), vector(b), tangent(before, b), tangent(a, after), u)
    let decay = exp(simd_mix(log(a.state.pastDecay), log(b.state.pastDecay), u * u * (3 - 2 * u)))
    return CameraState(
        eye: SIMD3(v[0], v[1], v[2]), target: SIMD3(v[3], v[4], v[5]), fov: v[6], pastDecay: decay, roll: v[7])
}

func retimed(_ path: [CameraKey], anchors: [(Double, Double)]) -> [CameraKey] {
    func map(_ t: Float) -> Float {
        let x = Double(t)
        guard let i = anchors.indices.dropLast().last(where: { anchors[$0].0 <= x }) else { return t }
        let (a0, b0) = anchors[i]
        let (a1, b1) = anchors[i + 1]
        return Float(b0 + (min(x, a1) - a0) / (a1 - a0) * (b1 - b0) + max(0, x - a1))
    }
    return path.map { CameraKey(map($0.time), state: $0.state) }
}

func playheadVisibility(_ state: CameraState, aspect: Float = 16 / 9) -> Float {
    let vp = cameraViewProjection(state, aspect: aspect)
    let samples = 33
    var seen = 0
    for i in 0..<samples {
        let clip = vp * SIMD4((Float(i) / Float(samples - 1) - 0.5) * 3.6, 0.15, 0, 1)
        guard clip.w > 0.02 else { continue }
        if abs(clip.x / clip.w) <= 0.95, abs(clip.y / clip.w) <= 0.92 { seen += 1 }
    }
    return Float(seen) / Float(samples)
}

func keepingPlayheadInView(_ path: [CameraKey], least: Float = 0.6) -> [CameraKey] {
    func pushed(_ key: CameraKey) -> CameraKey {
        var state = key.state
        var steps = 0
        while playheadVisibility(state) < least, steps < 120 {
            state.eye.z += 0.05
            state.target.z += 0.05
            steps += 1
        }
        return CameraKey(key.time, state: state)
    }
    var keys = path.map(pushed)
    var inserted = 0
    var t = keys.first!.time
    while t < keys.last!.time, inserted < 40 {
        if playheadVisibility(camera(at: t, path: keys)) < least / 2,
            !keys.contains(where: { abs($0.time - t) < 0.75 })
        {
            let index = keys.firstIndex { $0.time > t }!
            keys.insert(pushed(CameraKey(t, state: camera(at: t, path: keys))), at: index)
            inserted += 1
            continue
        }
        t += 0.05
    }
    return keys
}
