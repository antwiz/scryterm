import Foundation

/// Hard-thresholds another provider's glyphs to one bit per pixel.
///
/// The point is to get pixel-art text without requiring a BDF file. Wrap a
/// small CoreText font stack in this, render at that size, and scale the whole
/// grid up with nearest-neighbour sampling: the result is chunky, crisp text
/// whose pixels line up with the grid, because the glyph really was rasterized
/// at that resolution.
///
/// It is not a substitute for a designed bitmap font -- a threshold cannot
/// recover the decisions a designer makes about which pixels to keep at 6x11 --
/// but it works with whatever is installed, at any size, for every codepoint
/// the underlying stack can reach. ``BitmapFont`` is the path for a real one.
public final class PixelizedFont: GlyphProvider {
    public let source: any GlyphProvider
    /// Coverage at or above this becomes an opaque pixel; below it, nothing.
    public let threshold: UInt8

    public var metrics: CellMetrics { source.metrics }
    public var displayName: String { "\(source.displayName) (pixelized)" }

    public init(source: any GlyphProvider, threshold: UInt8 = 110) {
        self.source = source
        self.threshold = threshold
    }

    public func rasterize(_ text: String, face: GlyphFace) -> RasterGlyph? {
        guard var glyph = source.rasterize(text, face: face) else { return nil }

        // Colour glyphs pass through untouched. Thresholding emoji would turn
        // them into blobs, and a terminal in pixel-art mode still has to show
        // them; that they look out of place is a design problem, not one a
        // threshold solves.
        guard !glyph.isColor else { return glyph }

        var hasInk = false
        for index in glyph.pixels.indices {
            let on = glyph.pixels[index] >= threshold
            glyph.pixels[index] = on ? 255 : 0
            hasInk = hasInk || on
        }
        // A glyph thresholded away entirely would otherwise occupy atlas space
        // and draw nothing.
        return hasInk ? glyph : nil
    }
}
