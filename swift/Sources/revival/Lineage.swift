import AppKit
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

let lineageRows: [(String, String)] = [
    ("Recording", "Ken & Judy Lee, from the audience. Sony dynamic mics > Sony TC-124 cassette deck."),
    (
        "Transfer",
        "Tascam 122 MK-III > Lucid ADA1000 > Tascam CDRW 700 > Mac G4 Titanium PowerBook > Peak 3.2.1 > xACT 1.2 > FLAC16. Transferred by John Jay Hance and Peter G."
    ),
    (
        "Source files",
        "archive.org gd_nrps70-06-24.aud.pcrp5.23062.sbeok.flacf, tracks LD5T03 to LD5T10. The date is as given on the transfer; one etree entry suggests 10 July 1970."
    ),
    ("Grey in this film", "That transfer, speed-corrected by 15.2 cents and level-matched. Nothing else."),
    (
        "Colour in this film",
        "Speed +15.2 cents > stems split with Mel-Band RoFormer (crowd, denoise, vocals) and HTDemucs ft > bass line tracked by pitch > remix: crowd −20 dB, drums +7 dB, vocals +2 dB, tracked bass line added > EQ and a dynamic cut of the 130–260 Hz room hump > master −16 LUFS, −1 dBTP."
    ),
    (
        "Reference only",
        "The independent Cooper audience tape (gd1970-06-24.124175.cooper.berger.flac16) was used to check speed and song lengths. None of it is in the mix."
    ),
]

func lineageCard(width: Int, height: Int, subject: String) throws -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: info)
    else {
        throw RenderError.setup("lineage context")
    }
    context.setFillColor(CGColor(srgbRed: 0.035, green: 0.04, blue: 0.055, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    defer { NSGraphicsContext.current = nil }
    func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ level: CGFloat) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.18
        return NSAttributedString(
            string: string,
            attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: NSColor(white: level, alpha: 1), .kern: size * -0.01, .paragraphStyle: style,
            ])
    }
    let left: CGFloat = 240
    let valueX: CGFloat = 900
    let valueWidth = CGFloat(width) - valueX - 240
    var top: CGFloat = 470
    func place(_ s: NSAttributedString, x: CGFloat, width w: CGFloat) -> CGFloat {
        let bounds = s.boundingRect(
            with: NSSize(width: w, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        s.draw(
            with: NSRect(x: x, y: CGFloat(height) - top - bounds.height, width: w, height: bounds.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
        return bounds.height
    }
    top += place(text("Lineage", 84, .semibold, 0.96), x: left, width: valueWidth) + 24
    top +=
        place(
            text(
                "Grateful Dead · Capitol Theatre, Port Chester NY · 24 June 1970, late show · \(subject), from the Dark Star medley",
                40, .regular, 0.66), x: left, width: CGFloat(width) - 2 * left) + 90
    for (label, value) in lineageRows {
        _ = place(text(label, 42, .medium, 0.6), x: left, width: valueX - left - 40)
        top += place(text(value, 42, .regular, 0.9), x: valueX, width: valueWidth) + 46
    }
    top += 40
    _ = place(
        text(
            "Free and non-commercial, as audience tapes have always been traded. Credit Ken & Judy Lee if you pass it on. Code, measurements and lossless audio: github.com/gmayes1/revival",
            38, .regular, 0.7), x: left, width: CGFloat(width) - 2 * left)
    guard let image = context.makeImage() else { throw RenderError.setup("lineage image") }
    return image
}

func drawCard(_ card: CGImage, opacity: CGFloat, into pixels: CVPixelBuffer) {
    CVPixelBufferLockBaseAddress(pixels, [])
    defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info =
        CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue
        | CGBitmapInfo.byteOrder16Little.rawValue
    guard
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels), width: CVPixelBufferGetWidth(pixels),
            height: CVPixelBufferGetHeight(pixels), bitsPerComponent: 16,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: space, bitmapInfo: info)
    else { return }
    let rect = CGRect(x: 0, y: 0, width: card.width, height: card.height)
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    context.fill(rect)
    context.setAlpha(opacity)
    context.draw(card, in: rect)
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw RenderError.setup("png") }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw RenderError.setup("png write") }
}
