import Foundation

/// Which of the four faces a cell wants.
public struct GlyphFace: Hashable, Sendable {
    public var bold: Bool
    public var italic: Bool

    public init(bold: Bool = false, italic: Bool = false) {
        self.bold = bold
        self.italic = italic
    }

    public static let regular = GlyphFace()
}

/// Size of one cell in pixels, and where things sit inside it.
public struct CellMetrics: Equatable, Sendable {
    public var cellWidth: Int
    public var cellHeight: Int
    /// Distance from the top of the cell down to the baseline.
    public var baseline: Int
    /// Position and thickness of decorations, measured from the cell's top.
    public var underlinePosition: Int
    public var underlineThickness: Int
    public var strikethroughPosition: Int

    public init(
        cellWidth: Int,
        cellHeight: Int,
        baseline: Int,
        underlinePosition: Int,
        underlineThickness: Int,
        strikethroughPosition: Int
    ) {
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
        self.baseline = baseline
        self.underlinePosition = underlinePosition
        self.underlineThickness = underlineThickness
        self.strikethroughPosition = strikethroughPosition
    }
}

/// A rasterized glyph, ready to be packed into an atlas.
public struct RasterGlyph: Sendable {
    /// Color glyphs carry their own color and must not be tinted; grayscale
    /// ones are coverage masks.
    public var isColor: Bool
    public var width: Int
    public var height: Int
    /// Row-major with no padding: one byte per pixel for a mask, four
    /// (BGRA, premultiplied) for a color glyph.
    public var pixels: [UInt8]
    /// Offset from the pen position -- the cell's left edge on the baseline --
    /// to the bitmap's top-left corner. Y is negative for a glyph sitting
    /// above the baseline.
    public var bearingX: Int
    public var bearingY: Int

    public init(
        isColor: Bool,
        width: Int,
        height: Int,
        pixels: [UInt8],
        bearingX: Int,
        bearingY: Int
    ) {
        self.isColor = isColor
        self.width = width
        self.height = height
        self.pixels = pixels
        self.bearingX = bearingX
        self.bearingY = bearingY
    }
}

/// Where the atlas gets its glyphs.
///
/// The renderer does not care whether a glyph came from an outline font, a
/// bitmap font, or a spritesheet -- it needs a cell size and a way to turn a
/// grapheme cluster into pixels. Keeping that behind a protocol is what lets a
/// pixel font, or eventually a tileset, drop in without touching the passes.
public protocol GlyphProvider: AnyObject {
    /// The grid geometry every cell is laid out against.
    var metrics: CellMetrics { get }

    /// A name for the provider's source, for diagnostics.
    var displayName: String { get }

    /// Rasterizes one grapheme cluster, or returns nil when it has no ink.
    func rasterize(_ text: String, face: GlyphFace) -> RasterGlyph?
}

// The nested spellings predate the protocol and read better at call sites
// (`FontStack.Face.regular`), so keep them working.
extension FontStack {
    public typealias Face = GlyphFace
    public typealias Metrics = CellMetrics
}
