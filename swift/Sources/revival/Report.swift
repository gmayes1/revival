import Foundation
import simd

func runSyncReport(args all: [String]) async throws {
    var args = all
    let drumsPath = takeOption("--drums", from: &args)
    let drumsOffset = try takeOption("--offset", from: &args).map(number) ?? 10
    guard args.count >= 2 else { throw CommandError.usage("revival syncreport <audio.wav> <out.csv> [seconds]") }
    let seconds = args.count > 2 ? try number(args[2]) : 120
    let fps = 60.0
    let behindRows = 480
    let timeline = try await analyzeTimeline(URL(fileURLWithPath: args[0]))
    let plan = ShowPlan(timeline: timeline, seconds: seconds)
    let path = keepingPlayheadInView(
        snapped(
            retimed(
                flightPath, anchors: [(0, 0), (43.29, plan.explodeStart), (50.93, plan.collapseEnd), (120, seconds)]),
            to: timeline.bars))
    let mix = try readAudio(URL(fileURLWithPath: args[0]))
    let onsets =
        try drumsPath.map {
            detectShowOnsets(mix: mix, drums: try readAudio(URL(fileURLWithPath: $0)), drumsOffset: drumsOffset)
        } ?? detectOnsets(mix)
    let clock = BeatClock(onsets: onsets, bars: timeline.bars)
    try (["seconds,strength"] + onsets.map { String(format: "%.4f,%.3f", $0.time, $0.strength) }).joined(
        separator: "\n"
    ).write(toFile: args[1] + ".onsets.csv", atomically: true, encoding: .utf8)
    let waves = RestorationWave(hits: plan.hits, tapeStarts: plan.tapeStarts, fps: fps, behindRows: behindRows)
    var lines = ["seconds,visible,x,y,pulse,hearing,eye_z"]
    var hidden = 0
    let frames = Int(seconds * fps)
    for frame in 0..<frames {
        let t = Double(frame) / fps
        let state = camera(at: Float(t), path: path)
        let vp = cameraViewProjection(state, aspect: 16 / 9)
        var seen = 0
        var sx: Float = 0
        var sy: Float = 0
        let samples = 33
        for i in 0..<samples {
            let x = (Float(i) / Float(samples - 1) - 0.5) * 3.6
            let clip = vp * SIMD4(x, 0.15, 0, 1)
            guard clip.w > 0.02 else { continue }
            let nx = clip.x / clip.w
            let ny = clip.y / clip.w
            guard abs(nx) <= 1, abs(ny) <= 1 else { continue }
            seen += 1
            sx += nx * 0.5 + 0.5
            sy += 0.5 - ny * 0.5
        }
        let visible = Float(seen) / Float(samples)
        if seen == 0 { hidden += 1 }
        let beat = clock.state(at: t)
        lines.append(
            String(
                format: "%.4f,%.3f,%.4f,%.4f,%.4f,%.4f,%.3f", t, visible, seen > 0 ? sx / Float(seen) : -1,
                seen > 0 ? sy / Float(seen) : -1,
                beat.pulse, restoredWeight(waves.lead(at: t)), state.eye.z))
    }
    try lines.joined(separator: "\n").write(toFile: args[1], atomically: true, encoding: .utf8)
    print("onsets \(onsets.count)")
    print(
        String(
            format: "playhead off screen in %d of %d frames (%.1f%%)", hidden, frames,
            Double(hidden) / Double(frames) * 100))
}
