import CoreGraphics
import CoreText
import Foundation

/// The four faces a terminal needs, plus the grid metrics derived from them.
///
/// A terminal grid is not typeset text: every cell is the same size, glyphs sit
/// at integral cell origins, and no line breaking happens. That removes most of
/// what makes text layout hard -- notably subpixel horizontal positioning,
/// since a glyph's pen always lands on a whole pixel. What remains is picking
/// faces, deriving a cell size all four agree on, and font fallback, which
/// CoreText does for us during shaping.
public final class FontStack: GlyphProvider {
    public let pointSize: CGFloat
    /// Scale factor of the target surface. Metrics are in device pixels, so a
    /// Retina display gets twice the pixels rather than a scaled-up bitmap.
    public let scale: CGFloat
    public let metrics: CellMetrics

    private var fonts: [Face: CTFont] = [:]
    public let familyName: String

    public var displayName: String { familyName }

    /// Families tried in order. Menlo is last because it ships on every macOS,
    /// so resolution cannot fail outright.
    public static let defaultFamilies = ["SF Mono", "SFMono-Regular", "Menlo"]

    public init(
        families: [String] = FontStack.defaultFamilies,
        pointSize: CGFloat = 13,
        scale: CGFloat = 2
    ) {
        self.pointSize = pointSize
        self.scale = scale

        let pixelSize = pointSize * scale
        let (resolvedFamily, regular) = Self.resolve(families: families, size: pixelSize)
        self.familyName = resolvedFamily
        self.fonts[.regular] = regular

        for face in [Face(bold: true), Face(italic: true), Face(bold: true, italic: true)] {
            var traits: CTFontSymbolicTraits = []
            if face.bold { traits.insert(.traitBold) }
            if face.italic { traits.insert(.traitItalic) }
            // Nil means the family has no such face. Falling back to regular
            // loses the distinction rather than synthesizing a slant, which is
            // the honest choice until we do synthesis properly.
            let derived = CTFontCreateCopyWithSymbolicTraits(
                regular, pixelSize, nil, traits, traits
            )
            fonts[face] = derived ?? regular
        }

        self.metrics = Self.metrics(for: fonts, regular: regular)
    }

    public func font(for face: Face) -> CTFont {
        fonts[face] ?? fonts[.regular]!
    }

    // MARK: - Resolution

    private static func resolve(
        families: [String],
        size: CGFloat
    ) -> (family: String, font: CTFont) {
        for family in families {
            let descriptor = CTFontDescriptorCreateWithAttributes([
                kCTFontFamilyNameAttribute: family,
            ] as CFDictionary)
            let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
            // CoreText substitutes silently when a family is missing, so the
            // request only succeeded if the result still claims that family.
            let resolved = CTFontCopyFamilyName(font) as String
            if resolved.compare(family, options: .caseInsensitive) == .orderedSame {
                return (resolved, font)
            }
        }
        // Last resort: whatever the system considers monospace.
        let font = CTFontCreateWithName("Menlo" as CFString, size, nil)
        return (CTFontCopyFamilyName(font) as String, font)
    }

    // MARK: - Metrics

    private static func metrics(for fonts: [Face: CTFont], regular: CTFont) -> CellMetrics {
        // Cell width is the widest advance across all four faces, so bold text
        // cannot overflow a cell that regular text fits. Measured on digits and
        // a few letters rather than one glyph, because a "monospace" family can
        // still disagree on a single character.
        var advance: CGFloat = 0
        let samples = Array("0123456789MWiml".unicodeScalars).map { UniChar($0.value) }
        for font in fonts.values {
            var glyphs = [CGGlyph](repeating: 0, count: samples.count)
            guard CTFontGetGlyphsForCharacters(font, samples, &glyphs, samples.count)
            else { continue }
            var advances = [CGSize](repeating: .zero, count: samples.count)
            CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, samples.count)
            for size in advances { advance = max(advance, size.width) }
        }
        if advance <= 0 { advance = CTFontGetSize(regular) * 0.6 }

        let ascent = CTFontGetAscent(regular)
        let descent = CTFontGetDescent(regular)
        let leading = CTFontGetLeading(regular)

        let cellWidth = Int(advance.rounded(.up))
        let cellHeight = Int((ascent + descent + leading).rounded(.up))
        // Half the leading above the ascent, half below the descent, which is
        // how a text engine distributes it between lines.
        let baseline = Int((ascent + leading / 2).rounded())

        let underlineThickness = max(1, Int(CTFontGetUnderlineThickness(regular).rounded()))
        // CTFont reports underline position as a negative offset from the
        // baseline; convert to a distance from the top of the cell and keep it
        // inside the cell so a descender-heavy font cannot draw outside.
        let underlineFromBaseline = CTFontGetUnderlinePosition(regular)
        let underlinePosition = min(
            cellHeight - underlineThickness,
            max(baseline + 1, baseline - Int(underlineFromBaseline.rounded()))
        )
        // Strikethrough has no font metric; convention is the x-height middle.
        let strikethroughPosition = baseline - Int((CTFontGetXHeight(regular) / 2).rounded())

        return CellMetrics(
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            baseline: baseline,
            underlinePosition: underlinePosition,
            underlineThickness: underlineThickness,
            strikethroughPosition: max(0, strikethroughPosition)
        )
    }

    // MARK: - Rasterization

    /// One pixel of slack around a glyph's ink, so a sampler filtering at an
    /// edge cannot pull in a neighbour's coverage from the atlas.
    private static let padding = 1

    public func rasterize(_ text: String, face: GlyphFace) -> RasterGlyph? {
        let font = font(for: face)
        // CoreText's own attribute keys rather than NSAttributedString.Key,
        // which lives in AppKit: the renderer stays free of any UI framework.
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            // Coverage is what we want; the mask is tinted at draw time. Ignored
            // for color glyphs, which carry their own color.
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1),
        ]
        guard let attributed = CFAttributedStringCreate(
            nil, text as CFString, attributes as CFDictionary
        ) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)

        // Glyph path bounds rather than typographic bounds: we want the ink, so
        // the atlas holds no empty margin and the bearings are exact.
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard ink.width > 0, ink.height > 0 else { return nil }

        // CoreText may substitute a different font for codepoints the requested
        // face lacks. Whether the *substituted* font is a color font is what
        // decides the atlas, so ask the runs rather than the requested font.
        let isColorGlyph = Self.usesColorGlyphs(line)

        // Expand to whole pixels. The origin is relative to the pen position,
        // with +Y up, which is the opposite of the bitmap's orientation.
        let minX = Int(ink.minX.rounded(.down)) - Self.padding
        let maxX = Int(ink.maxX.rounded(.up)) + Self.padding
        let minY = Int(ink.minY.rounded(.down)) - Self.padding
        let maxY = Int(ink.maxY.rounded(.up)) + Self.padding
        let width = maxX - minX
        let height = maxY - minY
        guard width > 0, height > 0, width < 1 << 14, height < 1 << 14 else { return nil }

        let bytesPerPixel = isColorGlyph ? 4 : 1
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        let context: CGContext? = pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return nil }
            if !isColorGlyph {
                // An alpha-only context with no color space is the classic
                // glyph-mask target: the result is pure coverage.
                return CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
                )
            } else {
                return CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue
                )
            }
        }
        guard let context else { return nil }

        context.setShouldAntialias(true)
        // Subpixel (LCD) antialiasing would bake the display's pixel geometry
        // and the background color into the mask, which is wrong for a texture
        // that gets tinted and composited later. Grayscale coverage only.
        context.setShouldSmoothFonts(false)
        context.setAllowsFontSmoothing(false)
        // Glyphs land on whole cell origins in a terminal grid, so there is no
        // subpixel horizontal positioning to preserve.
        context.setShouldSubpixelPositionFonts(false)
        context.setShouldSubpixelQuantizeFonts(false)
        context.setFillColor(CGColor(gray: 1, alpha: 1))

        // Place the pen so the ink lands inside the bitmap. CGContext's origin
        // is bottom-left, so the pen's Y is measured from the bitmap's bottom.
        context.textPosition = CGPoint(x: CGFloat(-minX), y: CGFloat(-minY))
        CTLineDraw(line, context)

        pixels = pixels.withUnsafeMutableBytes { Array($0) }

        return RasterGlyph(
            isColor: isColorGlyph,
            width: width,
            height: height,
            pixels: pixels,
            bearingX: minX,
            // Bitmap top edge relative to the baseline, positive downward:
            // a glyph rising above the baseline has a negative bearing.
            bearingY: -maxY
        )
    }

    /// True when any run in the line resolved to a font with color glyph
    /// tables, which is how emoji arrive after fallback.
    private static func usesColorGlyphs(_ line: CTLine) -> Bool {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return false }
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName as String] as! CTFont?
            else { continue }
            if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) { return true }
        }
        return false
    }
}
