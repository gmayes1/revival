import Accelerate
import AppKit
import Metal

func fromDecibels<C: AccelerateBuffer>(_ db: C) -> [Float] where C.Element == Float {
    vForce.exp(vDSP.multiply(Float(log(10.0) / 10), db))
}

func levelChange(_ after: [Float], _ before: [Float], bands: ClosedRange<Int>) -> Float {
    10 * log10(vDSP.sum(fromDecibels(Array(after[bands]))) / vDSP.sum(fromDecibels(Array(before[bands]))))
}

enum MetricPanel {
    case speed
    case spectrum
    case stems
    case summary
}

struct PanelWindow {
    let panel: MetricPanel
    let start: Float
    let end: Float
}

final class MetricPanels {
    let width: Int
    let height: Int
    let windows: [PanelWindow]
    private let field: SoundField
    private let behindRows: Int
    private let context: CGContext
    private let top: Float
    private let ratio: Double
    private let lowHz = 40.0

    init(field: SoundField, behindRows: Int, width: Int, height: Int, windows: [PanelWindow]) throws {
        self.field = field
        self.behindRows = behindRows
        self.width = width
        self.height = height
        self.windows = windows
        top = percentile(field.afterLevels, 0.998)
        ratio = pow(4500.0 / 40.0, 1 / Double(field.bands - 1))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            throw RenderError.setup("panel context")
        }
        self.context = context
    }

    func active(at t: Float) -> (MetricPanel, Float)? {
        for w in windows where t >= w.start && t <= w.end {
            let fade: Float = 0.6
            return (w.panel, min(1, (t - w.start) / fade, (w.end - t) / fade))
        }
        return nil
    }

    func draw(_ panel: MetricPanel, frame: Int, t: Float, into texture: any MTLTexture) {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        let card = CGRect(x: 0, y: 0, width: width, height: height).insetBy(dx: 2, dy: 2)
        context.addPath(CGPath(roundedRect: card, cornerWidth: 34, cornerHeight: 34, transform: nil))
        context.setFillColor(CGColor(srgbRed: 0.015, green: 0.018, blue: 0.03, alpha: 0.78))
        context.fillPath()
        context.addPath(CGPath(roundedRect: card, cornerWidth: 34, cornerHeight: 34, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
        context.setLineWidth(2)
        context.strokePath()
        let row = Int((Double(frame) / 60 * field.fps).rounded()) + behindRows
        switch panel {
        case .speed: drawSpeed(t: t)
        case .spectrum: drawSpectrum(row: row)
        case .stems: drawStems(row: row)
        case .summary: drawSummary()
        }
        NSGraphicsContext.current = nil
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: context.data!,
            bytesPerRow: width * 4)
    }

    private func text(
        _ string: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
        _ color: NSColor = NSColor(white: 0.9, alpha: 1), mono: Bool = false
    ) -> NSAttributedString {
        let font =
            mono
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        return NSAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: color, .kern: size * -0.01])
    }

    private func put(
        _ s: NSAttributedString, _ x: CGFloat, _ yFromTop: CGFloat, right: Bool = false, center: Bool = false
    ) {
        let size = s.size()
        let px = right ? x - size.width : center ? x - size.width / 2 : x
        s.draw(at: NSPoint(x: px, y: CGFloat(height) - yFromTop - size.height))
    }

    private func header(_ title: String, _ subtitle: String) {
        put(text(title, 64, .semibold, NSColor(white: 0.96, alpha: 1)), 70, 52)
        put(text(subtitle, 40, .regular, NSColor(white: 0.66, alpha: 1)), 72, 136)
    }

    private func color(_ c: SIMD3<Float>, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: a)
    }

    private let greyTape = CGColor(srgbRed: 0.62, green: 0.64, blue: 0.68, alpha: 1)
    private let warm = SIMD3<Float>(1.0, 0.74, 0.32)

    private func drawSpeed(t: Float) {
        header("Speed", "The medley ran 15.2 cents slow. Pitch and tempo were corrected together, first.")
        let x0: CGFloat = 130
        let x1 = CGFloat(width) - 130
        let y: CGFloat = CGFloat(height) - 470
        func xOf(_ cents: CGFloat) -> CGFloat { x0 + (cents + 50) / 100 * (x1 - x0) }
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
        context.setLineWidth(3)
        context.move(to: CGPoint(x: x0, y: y))
        context.addLine(to: CGPoint(x: x1, y: y))
        context.strokePath()
        for c in stride(from: -50, through: 50, by: 10) {
            let x = xOf(CGFloat(c))
            context.move(to: CGPoint(x: x, y: y - (c == 0 ? 34 : 18)))
            context.addLine(to: CGPoint(x: x, y: y + (c == 0 ? 34 : 18)))
            context.strokePath()
            put(
                text(
                    c == 0 ? "0" : "\(c > 0 ? "+" : "−")\(abs(c))", 36, .regular, NSColor(white: 0.6, alpha: 1),
                    mono: true), x, CGFloat(height) - y + 50, center: true)
        }
        put(text("cents", 34, .regular, NSColor(white: 0.5, alpha: 1)), x1, CGFloat(height) - y + 100, right: true)
        let u = min(1, max(0, (t - 11.5) / 2.2))
        let eased = CGFloat(u * u * (3 - 2 * u))
        let restored = -15.2 * (1 - eased)
        func needle(_ cents: CGFloat, _ c: CGColor, _ label: String, _ labelColor: NSColor, above: Bool) {
            let x = xOf(cents)
            context.setFillColor(c)
            context.fillEllipse(in: CGRect(x: x - 20, y: y - 20, width: 40, height: 40))
            context.setStrokeColor(c)
            context.setLineWidth(5)
            context.move(to: CGPoint(x: x, y: y))
            context.addLine(to: CGPoint(x: x, y: above ? y + 110 : y - 20))
            context.strokePath()
            put(
                text(label, 40, .medium, labelColor), x, above ? CGFloat(height) - y - 170 : CGFloat(height) - y + 150,
                center: true)
        }
        needle(-15.2, greyTape, "tape as transferred  −15.2", NSColor(white: 0.7, alpha: 1), above: true)
        needle(
            restored, color(warm), String(format: "restored  %@%.1f", restored < -0.05 ? "−" : "", abs(restored)),
            NSColor(srgbRed: 1, green: 0.8, blue: 0.45, alpha: 1), above: false)
        put(
            text(
                "Other sides of the same tape read −40 and −27 cents, so the deck speed varied per side.", 36, .regular,
                NSColor(white: 0.55, alpha: 1)), 72, CGFloat(height) - 92)
    }

    private func bandIndex(_ hz: Double) -> Int {
        min(field.bands - 1, max(0, Int((log(hz / lowHz) / log(ratio)).rounded())))
    }

    private func meanLevels(_ levels: [Float], row: Int, span: Int) -> [Float] {
        let first = max(0, row - span)
        let last = min(field.rows - 1, row)
        var sum = [Float](repeating: 0, count: field.bands)
        for r in first...last {
            sum = vDSP.add(sum, fromDecibels(Array(levels[r * field.bands..<(r + 1) * field.bands])))
        }
        return vDSP.multiply(10, vForce.log10(vDSP.add(1e-12, vDSP.divide(sum, Float(last - first + 1)))))
    }

    private func change(_ after: [Float], _ before: [Float], _ lo: Double, _ hi: Double) -> Float {
        levelChange(after, before, bands: bandIndex(lo)...bandIndex(hi))
    }

    private func drawSpectrum(row: Int) {
        header(
            "What changed, band by band",
            "Grey: the tape. Colour: restored. Level-matched over 40 Hz–4.5 kHz, so this is balance.")
        let after = meanLevels(field.afterLevels, row: row, span: Int(field.fps / 2))
        let before = meanLevels(field.beforeLevels, row: row, span: Int(field.fps / 2))
        let plot = CGRect(x: 150, y: 300, width: CGFloat(width) - 230, height: CGFloat(height) - 510)
        let floorDB = top - 30
        let ceilingDB = top + 2
        func point(_ band: Int, _ db: Float) -> CGPoint {
            let x = plot.minX + CGFloat(band) / CGFloat(field.bands - 1) * plot.width
            let v = CGFloat((min(max(db, floorDB), ceilingDB) - floorDB) / (ceilingDB - floorDB))
            return CGPoint(x: x, y: plot.minY + v * plot.height)
        }
        context.setLineWidth(1.5)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.12))
        for hz in [50.0, 100, 200, 500, 1000, 2000, 4000] {
            let x = plot.minX + CGFloat(bandIndex(hz)) / CGFloat(field.bands - 1) * plot.width
            context.move(to: CGPoint(x: x, y: plot.minY))
            context.addLine(to: CGPoint(x: x, y: plot.maxY))
            context.strokePath()
            put(
                text(
                    hz >= 1000 ? "\(Int(hz / 1000)) kHz" : "\(Int(hz)) Hz", 34, .regular, NSColor(white: 0.55, alpha: 1)
                ), x, CGFloat(height) - plot.minY + 14, center: true)
        }
        for band in 0..<(field.bands - 1) {
            let a0 = point(band, after[band])
            let a1 = point(band + 1, after[band + 1])
            let b0 = point(band, before[band])
            let b1 = point(band + 1, before[band + 1])
            let gained = after[band] + after[band + 1] >= before[band] + before[band + 1]
            context.setFillColor(
                gained ? color(warm, 0.42) : CGColor(srgbRed: 0.45, green: 0.55, blue: 0.85, alpha: 0.32))
            context.move(to: a0)
            context.addLine(to: a1)
            context.addLine(to: b1)
            context.addLine(to: b0)
            context.closePath()
            context.fillPath()
        }
        func curve(_ levels: [Float], _ c: CGColor, _ w: CGFloat) {
            context.setStrokeColor(c)
            context.setLineWidth(w)
            context.setLineJoin(.round)
            context.move(to: point(0, levels[0]))
            for band in 1..<field.bands { context.addLine(to: point(band, levels[band])) }
            context.strokePath()
        }
        curve(before, greyTape, 5)
        curve(after, color(warm), 6)
        let readouts: [(String, String, Double, Double)] = [
            ("Low end", "45–110 Hz", 45, 110), ("Room boom", "130–260 Hz", 130, 260),
            ("Voice", "300 Hz–1 kHz", 300, 1000), ("Presence", "2–4.5 kHz", 2000, 4500),
        ]
        let after2 = meanLevels(field.afterLevels, row: row, span: Int(field.fps * 1.5))
        let before2 = meanLevels(field.beforeLevels, row: row, span: Int(field.fps * 1.5))
        let column = (CGFloat(width) - 140) / CGFloat(readouts.count)
        for (i, r) in readouts.enumerated() {
            let d = change(after2, before2, r.2, r.3)
            let x = 72 + CGFloat(i) * column
            put(text(r.0, 38, .medium, NSColor(white: 0.82, alpha: 1)), x, CGFloat(height) - 212)
            put(text(r.1, 30, .regular, NSColor(white: 0.5, alpha: 1)), x, CGFloat(height) - 166)
            put(
                text(
                    String(format: "%@%.1f dB", d >= 0 ? "+" : "−", abs(d)), 56, .semibold,
                    d >= 0
                        ? NSColor(srgbRed: 1, green: 0.8, blue: 0.45, alpha: 1)
                        : NSColor(srgbRed: 0.6, green: 0.7, blue: 1, alpha: 1), mono: true), x, CGFloat(height) - 112)
        }
    }

    private func drawStems(row: Int) {
        header(
            "Each part, rebalanced", "Split from the tape, then mixed again. Live level of each part, tape vs remix.")
        let rowsTop: CGFloat = 230
        let rowHeight: CGFloat = (CGFloat(height) - rowsTop - 60) / CGFloat(stemPalette.count)
        let barX: CGFloat = 470
        let barWidth = CGFloat(width) - barX - 300
        let floorDB: Float = -66
        let ceilingDB: Float = -6
        func length(_ db: Float) -> CGFloat {
            CGFloat((min(max(db, floorDB), ceilingDB) - floorDB) / (ceilingDB - floorDB)) * barWidth
        }
        let first = max(0, row - Int(field.fps * 0.4))
        for (i, stem) in stemPalette.enumerated() {
            let levels = field.stemLevels[i]
            let window = Array(levels[first...row])
            let level = 10 * log10(vDSP.mean(fromDecibels(window)))
            let y = CGFloat(height) - rowsTop - CGFloat(i) * rowHeight - rowHeight * 0.5
            put(text(stem.label, 44, .medium, NSColor(white: 0.88, alpha: 1)), 72, CGFloat(height) - y - 30)
            context.setFillColor(CGColor(gray: 1, alpha: 0.06))
            context.fill(CGRect(x: barX, y: y + 6, width: barWidth, height: 26))
            context.fill(CGRect(x: barX, y: y - 32, width: barWidth, height: 26))
            context.setFillColor(greyTape)
            context.fill(CGRect(x: barX, y: y + 6, width: length(level), height: 26))
            context.setFillColor(color(stem.color))
            context.fill(CGRect(x: barX, y: y - 32, width: length(level + stem.gainDB), height: 26))
            let gain =
                stem.gainDB == 0 ? "0 dB" : String(format: "%@%.0f dB", stem.gainDB > 0 ? "+" : "−", abs(stem.gainDB))
            put(
                text(
                    gain, 50, .semibold,
                    NSColor(
                        srgbRed: CGFloat(stem.color.x), green: CGFloat(stem.color.y), blue: CGFloat(stem.color.z),
                        alpha: 1), mono: true), CGFloat(width) - 70, CGFloat(height) - y - 32, right: true)
        }
        put(
            text("grey bar: tape    colour bar: remix", 32, .regular, NSColor(white: 0.5, alpha: 1)), barX,
            CGFloat(height) - 70)
    }

    private func drawSummary() {
        header("The restored medley", "Measured on the full 45.7 minutes.")
        let rows: [(String, String)] = [
            ("Loudness", "−16.06 LUFS"),
            ("True peak", "−1.00 dBTP"),
            ("Speed corrected", "+15.2 cents"),
            ("Crowd", "−20 dB"),
            ("Drums · vocals", "+7 dB · +2 dB"),
            ("Bass line", "tracked, +6 dB"),
            ("Versions compared", "6, choice rules proved in Lean"),
        ]
        let rowHeight = (CGFloat(height) - 260) / CGFloat(rows.count)
        for (i, r) in rows.enumerated() {
            let y = 236 + CGFloat(i) * rowHeight
            put(text(r.0, 44, .regular, NSColor(white: 0.62, alpha: 1)), 72, y)
            put(
                text(r.1, 48, .semibold, NSColor(white: 0.95, alpha: 1), mono: true), CGFloat(width) - 72, y - 2,
                right: true)
        }
    }
}
