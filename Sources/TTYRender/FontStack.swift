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

    /// Fonts found for codepoints the cascade gave up on, nil where nothing
    /// installed covers one either. Cached because finding one means asking
    /// every installed font.
    private var symbolFonts: [UInt32: CTFont?] = [:]
    /// How many searches have run. A test holds ordinary text to zero.
    private(set) var discoveries = 0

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
            let descriptor = CTFontDescriptorCreateWithAttributes(
                [
                    kCTFontFamilyNameAttribute: family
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
        guard let line = line(for: text, face: face) else { return nil }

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

    // MARK: - Fallback

    /// The line `text` is drawn as, after every kind of fallback.
    private func line(for text: String, face: GlyphFace) -> CTLine? {
        let primary = font(for: face)
        guard let line = Self.line(text, font: primary) else { return nil }
        guard let scalar = text.unicodeScalars.first,
            Self.needsSymbolFont(line, scalar: scalar, primary: primary),
            let symbol = symbolFont(for: scalar)
        else { return line }
        return Self.line(text, font: symbol) ?? line
    }

    /// Whether the cascade's choice for `scalar` should be overruled.
    ///
    /// Prompt themes are built from private-use codepoints, drawn by symbol
    /// fonts the user installed for the purpose. Having no script, those
    /// codepoints are not what the cascade searches installed fonts for:
    /// usually it hands them to LastResort, which draws a "?" box, and
    /// sometimes to a font that happens to define them -- STIX Two Math's
    /// math glyphs where a prompt meant a clock, a CJK font's empty glyph
    /// where it meant an Apple logo. Private use has no agreed meaning, so
    /// unless the primary font itself defines the codepoint, the cascade's
    /// pick is arbitrary and the ranked one is better.
    private static func needsSymbolFont(
        _ line: CTLine, scalar: Unicode.Scalar, primary: CTFont
    ) -> Bool {
        let used = runFonts(line).map { CTFontCopyPostScriptName($0) as String }
        if used.contains("LastResort") { return true }
        guard isPrivateUse(scalar) else { return false }
        return used != [CTFontCopyPostScriptName(primary) as String]
    }

    private static func isPrivateUse(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xE000...0xF8FF, 0xF0000...0xFFFFD, 0x100000...0x10FFFD: return true
        default: return false
        }
    }

    private static func line(_ text: String, font: CTFont) -> CTLine? {
        // CoreText's own attribute keys rather than NSAttributedString.Key,
        // which lives in AppKit: the renderer stays free of any UI framework.
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            // Coverage is what we want; the mask is tinted at draw time. Ignored
            // for color glyphs, which carry their own color.
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1),
        ]
        guard
            let attributed = CFAttributedStringCreate(
                nil, text as CFString, attributes as CFDictionary
            )
        else { return nil }
        return CTLineCreateWithAttributedString(attributed)
    }

    /// PostScript names of the fonts `text` actually renders with.
    func fontNames(rendering text: String, face: GlyphFace) -> [String] {
        guard let line = line(for: text, face: face) else { return [] }
        return Self.runFonts(line).map { CTFontCopyPostScriptName($0) as String }
    }

    private func symbolFont(for scalar: Unicode.Scalar) -> CTFont? {
        if let cached = symbolFonts[scalar.value] { return cached }
        discoveries += 1
        let found = Self.discoverFont(covering: scalar, size: pointSize * scale)
        symbolFonts[scalar.value] = found
        return found
    }

    private static func runFonts(_ line: CTLine) -> [CTFont] {
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return [] }
        return runs.compactMap {
            (CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName as String] as! CTFont?
        }
    }

    /// The installed font best suited to draw `scalar`, if any has it.
    static func discoverFont(covering scalar: Unicode.Scalar, size: CGFloat) -> CTFont? {
        preferredSymbolFont(among: symbolCandidates(covering: scalar, size: size), near: scalar)
    }

    /// Every installed font that draws something for `scalar`.
    static func symbolCandidates(covering scalar: Unicode.Scalar, size: CGFloat) -> [CTFont] {
        let characters = CharacterSet(charactersIn: String(scalar))
        let request = CTFontDescriptorCreateWithAttributes(
            [
                kCTFontCharacterSetAttribute: characters as CFCharacterSet
            ] as CFDictionary)
        guard
            let matches = CTFontDescriptorCreateMatchingFontDescriptors(request, nil)
                as? [CTFontDescriptor]
        else { return [] }
        return
            matches
            .compactMap { match -> CTFont? in
                // By name, not from the match: a font made from a matching
                // result keeps the search's character set and maps nothing
                // else, so it could not be measured or ranked.
                guard
                    let name = CTFontDescriptorCopyAttribute(match, kCTFontNameAttribute)
                        as? String
                else { return nil }
                return CTFontCreateWithName(name as CFString, size, nil)
            }
            .filter { CTFontCopyPostScriptName($0) as String != "LastResort" }
            // A claim can be an empty glyph: CJK fonts map swathes of private
            // use for legacy encodings and draw nothing there.
            .filter { hasInk($0, for: scalar) }
    }

    /// Whether `font` draws something for `scalar`, rather than nothing or
    /// not at all.
    static func hasInk(_ font: CTFont, for scalar: Unicode.Scalar) -> Bool {
        var characters = Array(String(scalar).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count),
            glyphs[0] != 0
        else { return false }
        let bounds = CTFontGetBoundingRectsForGlyphs(font, .horizontal, glyphs, nil, 1)
        return bounds.width > 0 && bounds.height > 0
    }

    /// Picks among fonts that all claim a codepoint.
    ///
    /// A claim is not enough: STIX Two Math defines some of the same
    /// private-use codepoints as terminal symbol fonts, as unrelated math
    /// glyphs. A symbol font made for terminals is cut to the grid, and it
    /// fills the block around the codepoint rather than dotting it.
    static func preferredSymbolFont(among candidates: [CTFont], near scalar: Unicode.Scalar) -> CTFont? {
        let ranked = candidates.map { font in
            (
                font: font,
                fixed: isFixedPitch(font),
                coverage: blockCoverage(font, around: scalar),
                name: CTFontCopyPostScriptName(font) as String
            )
        }
        return ranked.min { a, b in
            if a.fixed != b.fixed { return a.fixed }
            if a.coverage != b.coverage { return a.coverage > b.coverage }
            return a.name < b.name
        }?.font
    }

    /// Whether a font is drawn on a fixed pitch. Measured as well as asked:
    /// patched symbol fonts often leave the trait unset.
    static func isFixedPitch(_ font: CTFont) -> Bool {
        if CTFontGetSymbolicTraits(font).contains(.traitMonoSpace) { return true }
        var characters = Array("iMW0".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
        else { return false }
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        let first = advances[0].width
        return first > 0 && advances.allSatisfy { abs($0.width - first) < first * 0.01 }
    }

    /// How many codepoints of the 256-codepoint block around `scalar` a font
    /// defines.
    private static func blockCoverage(_ font: CTFont, around scalar: Unicode.Scalar) -> Int {
        let set = CTFontCopyCharacterSet(font) as CharacterSet
        let start = scalar.value & ~0xFF
        return (start..<start + 0x100).reduce(0) { count, value in
            guard let neighbour = Unicode.Scalar(value) else { return count }
            return set.contains(neighbour) ? count + 1 : count
        }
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
