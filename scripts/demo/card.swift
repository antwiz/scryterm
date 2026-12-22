// Draws the intro video's words in the website's type and colours, as PNGs
// for video.py to lay over the film.
//
//   card <fonts-dir> <icon.png> <out.png> title <name> <line> <line>
//   card <fonts-dir> <icon.png> <out.png> caption <eyebrow> <headline>
//
// A title is a whole 1920x1080 frame: the icon, the name in the pixel
// face, two lines under it. A caption is the band above the film, on a
// clear background so it can fade on its own.
//
// CoreText, because it reads the website's own WOFF2 files: the video
// should look like the page it sits on.

import AppKit
import CoreText

let arguments = CommandLine.arguments
guard arguments.count >= 6 else {
    FileHandle.standardError.write(Data("usage: card <fonts> <icon> <out> title|caption <text>...\n".utf8))
    exit(2)
}
let fonts = URL(fileURLWithPath: arguments[1])
let icon = NSImage(contentsOfFile: arguments[2])
let out = URL(fileURLWithPath: arguments[3])
let kind = arguments[4]
let texts = Array(arguments[5...])

let width = 1920
let height = kind == "title" ? 1080 : 200

func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
// The website's palette (site/public/style.css).
let page = colour(0x16_151d)
let text = colour(0xe4_e2ec)
let dim = colour(0x8e_8b9c)
let accent = colour(0xa6_90ff)

/// A face from one of the website's files, by its PostScript name: Geist is
/// a variable font whose file holds every weight as a named instance.
func font(_ file: String, _ name: String, _ size: CGFloat) -> CTFont {
    guard let data = try? Data(contentsOf: fonts.appendingPathComponent(file)),
        let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
        let descriptor = descriptors.first(where: {
            (CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String) == name
        }) ?? descriptors.first
    else {
        FileHandle.standardError.write(Data("card: cannot read \(file)\n".utf8))
        exit(1)
    }
    return CTFontCreateWithFontDescriptor(descriptor, size, nil)
}

let pixel = { (size: CGFloat) in font("jersey-10-latin.woff2", "Jersey10-Regular", size) }
let sans = { (size: CGFloat) in font("geist-latin.woff2", "Geist-Regular", size) }
let sansBold = { (size: CGFloat) in font("geist-latin.woff2", "Geist-SemiBold", size) }

guard
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }
context.setShouldSmoothFonts(false)

/// Draws a line with its top at `top`, measured from the top of the image;
/// centred, or starting at `x`.
@discardableResult
func draw(_ string: String, _ face: CTFont, _ fill: CGColor, top: CGFloat, x: CGFloat? = nil) -> CGFloat {
    let attributed = NSAttributedString(
        string: string, attributes: [.font: face, .foregroundColor: fill])
    let line = CTLineCreateWithAttributedString(attributed)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
    // CoreGraphics counts from the bottom; the layout reads from the top.
    context.textPosition = CGPoint(
        x: x ?? (CGFloat(width) - lineWidth) / 2, y: CGFloat(height) - top - ascent)
    CTLineDraw(line, context)
    return top + ascent + descent
}

switch kind {
case "title":
    context.setFillColor(page)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let side: CGFloat = 232
    var top: CGFloat = 200
    if let icon, let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        // The icon is pixel art: enlarge it without smoothing.
        context.interpolationQuality = .none
        context.draw(
            image,
            in: CGRect(x: (CGFloat(width) - side) / 2, y: CGFloat(height) - top - side, width: side, height: side))
        top += side + 36
    }
    top = draw(texts[0], pixel(176), accent, top: top)
    if texts.count > 1 { top = draw(texts[1], sansBold(52), text, top: top + 24) }
    if texts.count > 2 { draw(texts[2], sans(36), dim, top: top + 22) }
case "caption":
    // Clear, so a caption fades in and out over the page on its own.
    let left: CGFloat = 84
    let bottom = draw(texts[0], pixel(52), accent, top: 44, x: left)
    if texts.count > 1 { draw(texts[1], sansBold(44), text, top: bottom + 8, x: left) }
default:
    FileHandle.standardError.write(Data("card: title or caption\n".utf8))
    exit(2)
}

guard let image = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)
