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
public final class FontStack {
    /// Which of the four faces a cell wants.
    public struct Face: Hashable, Sendable {
        public var bold: Bool
        public var italic: Bool

        public init(bold: Bool = false, italic: Bool = false) {
            self.bold = bold
            self.italic = italic
        }

        public static let regular = Face()
    }

    /// Size of one cell in pixels, and where the baseline sits inside it.
    public struct Metrics: Equatable, Sendable {
        public var cellWidth: Int
        public var cellHeight: Int
        /// Distance from the top of the cell down to the baseline.
        public var baseline: Int
        /// Thickness and position for underline and strikethrough, both
        /// measured from the top of the cell.
        public var underlinePosition: Int
        public var underlineThickness: Int
        public var strikethroughPosition: Int
    }

    public let pointSize: CGFloat
    /// Scale factor of the target surface. Metrics are in device pixels, so a
    /// Retina display gets twice the pixels rather than a scaled-up bitmap.
    public let scale: CGFloat
    public let metrics: Metrics

    private var fonts: [Face: CTFont] = [:]
    public let familyName: String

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

    private static func metrics(for fonts: [Face: CTFont], regular: CTFont) -> Metrics {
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

        return Metrics(
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            baseline: baseline,
            underlinePosition: underlinePosition,
            underlineThickness: underlineThickness,
            strikethroughPosition: max(0, strikethroughPosition)
        )
    }
}
