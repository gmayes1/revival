import AVFoundation
import AppKit
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

func writePNG(_ texture: any MTLTexture, to url: URL) throws {
    let width = texture.width
    let height = texture.height
    var halves = [Float16](repeating: 0, count: width * height * 4)
    texture.getBytes(&halves, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGBitmapInfo(
        rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue)
    guard
        let provider = CGDataProvider(data: halves.withUnsafeBytes { Data($0) } as CFData),
        let image = CGImage(
            width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8,
            space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    else { throw RenderError.setup("png") }
    try writePNG(image, to: url)
}

func copy(_ texture: any MTLTexture, into pixelBuffer: CVPixelBuffer) {
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    texture.getBytes(
        CVPixelBufferGetBaseAddress(pixelBuffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
        from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
}

func takeOption(_ name: String, from args: inout [String]) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

func runVisualize(args all: [String]) async throws {
    var (song, args) = Song.parse(all)
    let rowsPerSecond = try takeOption("--rows-per-second", from: &args).map(number) ?? 120
    let subframes = try takeOption("--subframes", from: &args).map { Int(try number($0)) } ?? 16
    let shutter = try takeOption("--shutter", from: &args).map(number) ?? 0.5
    guard args.count >= 4 else {
        throw CommandError.usage(
            "revival visualize <stemsDir> <startSeconds> <seconds> <out.mp4|out.png> <audio.wav> [stillSeconds] [--title T] [--part P]"
        )
    }
    let directory = URL(fileURLWithPath: args[0])
    let start = try number(args[1])
    let seconds = try number(args[2])
    let output = URL(fileURLWithPath: args[3])
    let fps = 60.0
    let width = 3840
    let height = 2160
    let behindSeconds = 8.0
    let aheadRows = Int((7 * rowsPerSecond).rounded())
    let behindRows = Int((behindSeconds * rowsPerSecond).rounded())
    let behindFrames = Int(behindSeconds * fps)
    let cardSeconds = 9.0
    let frames = Int(seconds * fps)
    let field = try buildSoundField(
        directory: directory, startSeconds: start - behindSeconds,
        rows: Int((seconds * rowsPerSecond).rounded(.up)) + aheadRows + behindRows + 4, fps: rowsPerSecond, bands: 256)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.85)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = .zero
    func run(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.systemFont(ofSize: size * 2, weight: weight), .foregroundColor: color,
                .kern: size * -0.02, .shadow: shadow,
            ])
    }
    func white(_ level: CGFloat) -> NSColor { NSColor(white: level, alpha: 1) }
    let titleLines = [
        TextLine(text: run("Grateful Dead", 34, .regular, white(0.62)), x: 240, y: 300),
        TextLine(
            text: {
                let line = NSMutableAttributedString(attributedString: run(song.title, 92, .semibold, white(0.95)))
                if let part = song.part { line.append(run("   " + part, 46, .regular, white(0.62))) }
                return line
            }(), x: 232, y: 500),
        TextLine(
            text: run("Capitol Theatre, Port Chester NY · 24 June 1970, late show", 34, .regular, white(0.80)), x: 240,
            y: 620),
    ]
    let legend = NSMutableAttributedString()
    legend.append(run("● ", 22, .regular, NSColor(white: 0.62, alpha: 1)))
    legend.append(run("grey: the tape, speed-corrected only     ", 22, .regular, white(0.78)))
    legend.append(run("colour: restored", 22, .regular, white(0.78)))
    let key = NSMutableAttributedString()
    for stem in stemPalette {
        let c = stem.color
        key.append(
            run("  ● ", 22, .regular, NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        )
        key.append(run(stem.label, 22, .regular, white(0.78)))
    }
    let creditLines = [
        TextLine(
            text: run("Grateful Dead · \(song.credit) · Port Chester, 24 June 1970", 24, .medium, white(0.88)), x: 240,
            y: 220),
        TextLine(
            text: run(
                "Audience cassette by Ken & Judy Lee, restored · github.com/gmayes1/revival", 22, .regular, white(0.66)),
            x: 240, y: 292),
        TextLine(text: legend, x: 240, y: 364),
        TextLine(text: key, x: 222, y: 424),
    ]
    guard args.count > 4, !args[4].isEmpty else {
        throw CommandError.usage("visualize needs the audio file to find the beats")
    }
    let timeline = try await analyzeTimeline(URL(fileURLWithPath: args[4]))
    let onsets = detectShowOnsets(
        mix: try readAudio(URL(fileURLWithPath: args[4])),
        drums: try readAudio(directory.appending(path: "ft_drums.wav")), drumsOffset: start)
    let clock = BeatClock(onsets: onsets, bars: timeline.bars)
    let bars = timeline.bars
    let plan = ShowPlan(timeline: timeline, seconds: seconds)
    print(plan.describe())
    let hits = plan.hits
    let tapeStarts = plan.tapeStarts
    let path = keepingPlayheadInView(
        snapped(
            retimed(
                flightPath, anchors: [(0, 0), (43.29, plan.explodeStart), (50.93, plan.collapseEnd), (120, seconds)]),
            to: bars))
    let waves = RestorationWave(hits: hits, tapeStarts: tapeStarts, fps: fps, behindRows: behindFrames)
    let track = waves.track(frames: frames + 2, nowRow: behindFrames)
    let dot = "\u{25CF} "
    func hearingLines(_ heading: String, _ detail: String, _ color: NSColor) -> [TextLine] {
        let line = NSMutableAttributedString()
        line.append(run(dot, 26, .regular, color))
        line.append(run(heading, 26, .semibold, white(0.92)))
        return [
            TextLine(text: line, x: 240, y: 1930),
            TextLine(text: run(detail, 21, .regular, white(0.66)), x: 282, y: 1990),
        ]
    }
    let hearTape = hearingLines(
        "You're hearing the tape", "speed-corrected and level-matched, nothing else", NSColor(white: 0.62, alpha: 1))
    let hearRestored = hearingLines(
        "You're hearing the restoration", "the sound switches when the wave crosses the bright line",
        NSColor(srgbRed: 1.0, green: 0.66, blue: 0.18, alpha: 1))
    let panelWidth = 1640
    let panelHeight = 800
    let panels = try MetricPanels(
        field: field, behindRows: behindRows, width: panelWidth, height: panelHeight, windows: plan.panels)
    let panelX = Float(width - 140 - panelWidth)
    let panelY: Float = 150
    let panelRect = SIMD4(
        panelX / Float(width), panelY / Float(height), (panelX + Float(panelWidth)) / Float(width),
        (panelY + Float(panelHeight)) / Float(height))
    let renderer = try FieldRenderer(
        field: field, wave: track, peakCrest: waves.peakCrest, panelWidth: panelWidth, panelHeight: panelHeight,
        width: width, height: height, aheadRows: aheadRows, behindRows: behindRows, subframes: subframes,
        shutter: shutter, title: titleLines, credit: creditLines, hearTape: hearTape,
        hearRestored: hearRestored)
    func state(_ frame: Int) -> CameraState { camera(at: Float(frame) / Float(fps), path: path) }
    func smooth(_ x: Double) -> Double {
        let v = min(1, max(0, x))
        return v * v * (3 - 2 * v)
    }
    let explodeStart = plan.explodeStart
    let gainStart = plan.gainStart
    let collapseEnd = plan.collapseEnd
    func explode(_ t: Double) -> Double {
        smooth((t - explodeStart) / 1.4) * (1 - smooth((t - collapseEnd + 1.4) / 1.4))
    }
    func gainMix(_ t: Double) -> Double { smooth((t - gainStart) / 1.2) }
    func drawLabels(_ frame: Int, e: Float, g: Float) throws {
        let vp = renderer.viewProjection(state(frame))
        func pixel(_ p: SIMD3<Float>) -> CGPoint? {
            let clip = vp * SIMD4(p, 1)
            guard clip.w > 0.05 else { return nil }
            return CGPoint(
                x: CGFloat((clip.x / clip.w * 0.5 + 0.5) * Float(width)),
                y: CGFloat((0.5 - clip.y / clip.w * 0.5) * Float(height)))
        }
        func lift(_ order: Float) -> Float {
            let lo = 0.08 * order
            let hi = 0.6 + 0.08 * order
            let x = min(1, max(0, (e - lo) / (hi - lo)))
            return x * x * (3 - 2 * x) * (0.5 + 0.55 * order)
        }
        var lines = [TextLine]()
        for (i, stem) in stemPalette.enumerated() {
            guard let at = pixel(SIMD3(0, lift(stemStackOrder[i]) + 0.12, -4.6)) else { continue }
            let gain = (stem.gainDB * g).rounded()
            let value =
                gain == 0 ? "0 dB" : String(format: "%+.0f dB", gain).replacingOccurrences(of: "-", with: "\u{2212}")
            let text = NSMutableAttributedString()
            let c = stem.color
            text.append(
                run(
                    dot, 30, .regular, NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
                ))
            text.append(run(stem.label + "  ", 30, .semibold, white(0.94)))
            text.append(run(value, 30, .regular, white(0.75)))
            lines.append(TextLine(text: text, x: at.x + 24, y: at.y + 24))
        }
        if let at = pixel(SIMD3(0, lift(4) + 0.6, -4.6)) {
            let heading = g < 0.5 ? "The tape, split into five parts" : "Each part moved to its new level"
            lines.append(TextLine(text: run(heading, 40, .semibold, white(0.96)), x: at.x + 24, y: at.y + 30))
        }
        let overflow = lines.map { $0.x + $0.text.size().width }.max().map { $0 - CGFloat(width - 120) } ?? 0
        if overflow > 0 { lines = lines.map { TextLine(text: $0.text, x: $0.x - overflow, y: $0.y) } }
        try fillText(renderer.labels, lines: lines)
    }
    func draw(_ frame: Int) async throws {
        let t = Float(frame) / Float(fps)
        var opacity: Float = 0
        if let (panel, o) = panels.active(at: t) {
            panels.draw(panel, frame: frame, t: t, into: renderer.panel)
            opacity = o
        }
        let time = Double(frame) / fps
        let e = Float(explode(time))
        let g = Float(gainMix(time))
        if e > 0.001 { try drawLabels(frame, e: e, g: g) }
        let moments = renderer.momentTimes(frame: frame, fps: fps).map { m in
            SceneMoment(
                time: m, camera: camera(at: Float(m), path: path),
                front: Float(m * fps + Double(behindFrames) + waves.lead(at: m)), crest: waves.crest(at: m),
                beat: clock.state(at: m), hearing: Float(restoredWeight(waves.lead(at: m))),
                explode: Float(explode(m)), gainMix: Float(gainMix(m)))
        }
        try await renderer.render(
            moments: moments, frameTime: time, totalSeconds: seconds, panelRect: panelRect, panelOpacity: opacity)
    }

    if output.pathExtension.lowercased() == "png" {
        let target = args.count > 5 ? Int(try number(args[5]) * fps) : 0
        if target >= frames {
            try writePNG(try lineageCard(width: width, height: height, subject: song.credit), to: output)
            return
        }
        try await draw(target)
        try writePNG(renderer.output, to: output)
        return
    }

    try? FileManager.default.removeItem(at: output)
    let master = output.pathExtension.lowercased() == "mov"
    let writer = try AVAssetWriter(outputURL: output, fileType: master ? .mov : .mp4)
    let colour = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
    ]
    let videoSettings: [String: Any] =
        master
        ? [
            AVVideoCodecKey: AVVideoCodecType.proRes422HQ,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colour,
        ]
        : [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: colour,
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel,
                AVVideoAverageBitRateKey: 70_000_000,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalKey: 120,
            ],
        ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let attributes = CVPixelBufferCreationAttributes(
        pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_64RGBAHalf),
        size: CVImageSize(width: width, height: height))
    let video = writer.inputPixelBufferReceiver(for: videoInput, pixelBufferAttributes: attributes)

    let soundtrackURL = output.deletingPathExtension().appendingPathExtension("soundtrack.wav")
    let report = try await buildSoundtrack(
        restoredURL: URL(fileURLWithPath: args[4]), tapeURL: directory.appending(path: "before.wav"),
        startSeconds: start, seconds: seconds, wave: waves, output: soundtrackURL)
    print(
        String(
            format: "tape lag %d samples, restored %.2f LUFS, tape %.2f LUFS after %+.2f dB%@, true peak %.2f dBTP",
            report.lagSamples, report.restoredLUFS, report.tapeLUFS, report.tapeGainDB,
            report.limited ? " through the peak limiter" : "", report.truePeak))
    for change in waves.switches(until: seconds) {
        print(
            String(
                format: "%@ at %.4f s (frame %.2f)", change.toRestored ? "restored" : "tape", change.time,
                change.time * fps))
    }
    let audioAsset: AVURLAsset? = AVURLAsset(url: soundtrackURL)
    var audioTrack: AVAssetTrack?
    if let audioAsset { audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first }

    try await withThrowingTaskGroup(of: Void.self) { group in
        if let audioAsset {
            guard let audioTrack else { throw RenderError.setup("no audio track") }
            let reader = try AVAssetReader(asset: audioAsset)
            let output = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMIsNonInterleaved: false,
                    AVLinearPCMIsBigEndianKey: false,
                ])
            let provider = reader.outputProvider(for: output)
            let receiver = writer.inputReceiver(
                for: AVAssetWriterInput(
                    mediaType: .audio,
                    outputSettings: master
                        ? [
                            AVFormatIDKey: kAudioFormatLinearPCM,
                            AVSampleRateKey: 44100,
                            AVNumberOfChannelsKey: 2,
                            AVLinearPCMBitDepthKey: 24,
                            AVLinearPCMIsFloatKey: false,
                            AVLinearPCMIsNonInterleaved: false,
                            AVLinearPCMIsBigEndianKey: false,
                        ]
                        : [
                            AVFormatIDKey: kAudioFormatMPEG4AAC,
                            AVSampleRateKey: 44100,
                            AVNumberOfChannelsKey: 2,
                            AVEncoderBitRateKey: 256_000,
                        ]))
            try writer.start()
            writer.startSession(atSourceTime: .zero)
            try reader.start()
            group.addTask {
                while let sample = try await provider.next() {
                    try await receiver.append(sample)
                }
                receiver.finish()
            }
        } else {
            try writer.start()
            writer.startSession(atSourceTime: .zero)
        }
        guard let pool = video.pixelBufferPool else { throw RenderError.setup("pixel buffer pool") }
        for frame in 0..<frames {
            try Task.checkCancellation()
            try await draw(frame)
            let pixels = try pool.makeMutablePixelBuffer()
            pixels.withUnsafeBuffer { copy(renderer.output, into: $0) }
            try await video.append(
                CVReadOnlyPixelBuffer(pixels), with: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
            if frame % 600 == 0 { print("frame \(frame)/\(frames)") }
        }
        let card = try lineageCard(width: width, height: height, subject: song.credit)
        let cardFrames = Int(cardSeconds * fps)
        for index in 0..<cardFrames {
            let t = Double(index) / fps
            let opacity = min(1, t / 0.8, (cardSeconds - t) / 0.8)
            let pixels = try pool.makeMutablePixelBuffer()
            pixels.withUnsafeBuffer { drawCard(card, opacity: CGFloat(max(0, opacity)), into: $0) }
            try await video.append(
                CVReadOnlyPixelBuffer(pixels),
                with: CMTime(value: CMTimeValue(frames + index), timescale: CMTimeScale(fps)))
        }
        video.finish()
        try await group.waitForAll()
    }
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError.setup("finish") }
    print(
        "wrote \(output.lastPathComponent): \(frames) frames at \(Int(fps)) fps, then \(Int(cardSeconds)) s lineage card"
    )
}
