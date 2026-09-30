import CoreGraphics
import CoreText
import Foundation
import Metal

/// What a cell's text needs before it can be drawn: which face, and whether the
/// glyph is a color glyph.
public struct GlyphKey: Hashable, Sendable {
    /// The cell's whole grapheme cluster, not a single character. A cell can
    /// hold a base codepoint plus combining marks, and CoreText composes them
    /// into one glyph run.
    public var text: String
    public var face: FontStack.Face

    public init(text: String, face: FontStack.Face) {
        self.text = text
        self.face = face
    }
}

/// Where a rasterized glyph lives in an atlas, and how to place it in a cell.
public struct GlyphPlacement: Equatable, Sendable {
    /// Which atlas holds it. Grayscale glyphs are tinted by the cell's
    /// foreground color; color glyphs (emoji) carry their own color and must
    /// not be tinted.
    public enum Kind: UInt8, Sendable {
        case grayscale = 0
        case color = 1
    }

    public var kind: Kind
    /// Position and size of the glyph's bitmap within its atlas, in pixels.
    public var atlasX: UInt16
    public var atlasY: UInt16
    public var width: UInt16
    public var height: UInt16
    /// Offset from the pen position -- the cell's left edge on the baseline --
    /// to the bitmap's top-left corner. Y is negative for the usual glyph that
    /// sits above the baseline.
    public var bearingX: Int16
    public var bearingY: Int16
}

/// Rasterizes grapheme clusters with CoreText and packs them into GPU textures.
///
/// One atlas per pixel format, because a terminal mixes text and emoji freely
/// and they need different treatment: grayscale glyphs are coverage masks to be
/// tinted, color glyphs are finished images.
///
/// Packing is a shelf packer -- fill a row left to right, start a new row when
/// the next glyph does not fit. Glyphs in a terminal are all roughly a cell
/// tall, so rows pack near-perfectly and the sophistication of a real bin
/// packer would buy nothing.
public final class GlyphAtlas {
    /// A cache miss that could not be satisfied because the atlas is full.
    /// The renderer responds by resetting and retrying.
    public struct Full: Error {}

    public let fonts: FontStack
    public let device: MTLDevice

    /// Coverage masks, tinted at draw time. R8 -- one byte per pixel.
    public private(set) var grayscaleTexture: MTLTexture
    /// Finished color images, drawn as-is. BGRA8.
    public private(set) var colorTexture: MTLTexture

    public private(set) var grayscaleSize: Int
    public private(set) var colorSize: Int

    /// Glyphs known to be absent -- an empty bitmap, e.g. a space. Cached so a
    /// screen full of spaces does not re-rasterize every frame.
    private var blanks: Set<GlyphKey> = []
    private var placements: [GlyphKey: GlyphPlacement] = [:]

    private var shelves: [GlyphPlacement.Kind: Shelf] = [:]

    /// One pixel of padding between glyphs so that a sampler filtering at an
    /// edge cannot pull in a neighbor's coverage.
    private let padding = 1

    private struct Shelf {
        var x = 0
        var y = 0
        var rowHeight = 0
    }

    public init(
        fonts: FontStack,
        device: MTLDevice,
        grayscaleSize: Int = 2048,
        colorSize: Int = 1024
    ) throws {
        self.fonts = fonts
        self.device = device
        self.grayscaleSize = grayscaleSize
        self.colorSize = colorSize
        self.grayscaleTexture = try Self.makeTexture(
            device: device, size: grayscaleSize, format: .r8Unorm
        )
        self.colorTexture = try Self.makeTexture(
            device: device, size: colorSize, format: .bgra8Unorm
        )
        self.shelves = [.grayscale: Shelf(), .color: Shelf()]
    }

    private static func makeTexture(
        device: MTLDevice,
        size: Int,
        format: MTLPixelFormat
    ) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor()
        descriptor.pixelFormat = format
        descriptor.width = size
        descriptor.height = size
        descriptor.usage = .shaderRead
        descriptor.storageMode = .managed
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RendererError.textureAllocationFailed(size: size, format: format)
        }
        return texture
    }

    /// Number of distinct glyphs currently resident.
    public var count: Int { placements.count }

    /// Drops every cached glyph and rewinds the packers. Existing texture
    /// contents become garbage that nothing references.
    public func reset() {
        placements.removeAll(keepingCapacity: true)
        blanks.removeAll(keepingCapacity: true)
        shelves = [.grayscale: Shelf(), .color: Shelf()]
    }

    /// Returns the placement for `key`, rasterizing on a miss.
    ///
    /// Returns nil for a glyph with no ink -- a space, or a codepoint the font
    /// stack renders as nothing. Throws ``Full`` when the atlas has no room.
    public func placement(for key: GlyphKey) throws -> GlyphPlacement? {
        if let placement = placements[key] { return placement }
        if blanks.contains(key) { return nil }

        guard let raster = rasterize(key) else {
            blanks.insert(key)
            return nil
        }

        let placement = try pack(raster)
        placements[key] = placement
        return placement
    }

    // MARK: - Rasterization

    private struct Raster {
        var kind: GlyphPlacement.Kind
        var width: Int
        var height: Int
        /// Row-major, `width * bytesPerPixel` per row, no extra stride.
        var pixels: [UInt8]
        var bearingX: Int
        var bearingY: Int
    }

    private func rasterize(_ key: GlyphKey) -> Raster? {
        // Box-drawing and block characters are drawn as geometry rather than
        // taken from the font, so they tile exactly at any cell size. See
        // BoxDrawing for why a font is the wrong source for these.
        if key.text.unicodeScalars.count == 1,
           let scalar = key.text.unicodeScalars.first,
           BoxDrawing.handles(scalar) {
            return rasterizeBoxDrawing(scalar)
        }

        let font = fonts.font(for: key.face)
        // CoreText's own attribute keys rather than NSAttributedString.Key,
        // which lives in AppKit: the renderer stays free of any UI framework.
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            // Coverage is what we want; the mask is tinted at draw time. Ignored
            // for color glyphs, which carry their own color.
            kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1),
        ]
        guard let attributed = CFAttributedStringCreate(
            nil, key.text as CFString, attributes as CFDictionary
        ) else { return nil }
        let line = CTLineCreateWithAttributedString(attributed)

        // Glyph path bounds rather than typographic bounds: we want the ink, so
        // the atlas holds no empty margin and the bearings are exact.
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard ink.width > 0, ink.height > 0 else { return nil }

        // CoreText may substitute a different font for codepoints the requested
        // face lacks. Whether the *substituted* font is a color font is what
        // decides the atlas, so ask the runs rather than the requested font.
        let kind: GlyphPlacement.Kind = Self.usesColorGlyphs(line) ? .color : .grayscale

        // Expand to whole pixels. The origin is relative to the pen position,
        // with +Y up, which is the opposite of the bitmap's orientation.
        let minX = Int(ink.minX.rounded(.down)) - padding
        let maxX = Int(ink.maxX.rounded(.up)) + padding
        let minY = Int(ink.minY.rounded(.down)) - padding
        let maxY = Int(ink.maxY.rounded(.up)) + padding
        let width = maxX - minX
        let height = maxY - minY
        guard width > 0, height > 0, width < 1 << 14, height < 1 << 14 else { return nil }

        let bytesPerPixel = kind == .color ? 4 : 1
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        let context: CGContext? = pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { return nil }
            switch kind {
            case .grayscale:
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
            case .color:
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

        return Raster(
            kind: kind,
            width: width,
            height: height,
            pixels: pixels,
            bearingX: minX,
            // Bitmap top edge relative to the baseline, positive downward:
            // a glyph rising above the baseline has a negative bearing.
            bearingY: -maxY
        )
    }

    /// Draws a box-drawing or block character filling exactly one cell.
    private func rasterizeBoxDrawing(_ scalar: Unicode.Scalar) -> Raster? {
        let metrics = fonts.metrics
        let width = metrics.cellWidth
        let height = metrics.cellHeight
        guard width > 0, height > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: width * height)
        var drew = false
        pixels.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
                  )
            else { return }
            // Geometry here is axis-aligned rectangles on whole pixels, so
            // antialiasing would only soften edges that are already exact.
            context.setShouldAntialias(false)
            drew = BoxDrawing.draw(
                scalar, into: context, cellWidth: width, cellHeight: height
            )
        }
        guard drew else { return nil }

        return Raster(
            kind: .grayscale,
            width: width,
            height: height,
            pixels: pixels,
            bearingX: 0,
            // The bitmap is the cell, so its top edge sits a full baseline
            // above the pen. The renderer adds the baseline back.
            bearingY: -metrics.baseline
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

    // MARK: - Packing

    private func pack(_ raster: Raster) throws -> GlyphPlacement {
        let atlasSize = raster.kind == .color ? colorSize : grayscaleSize
        var shelf = shelves[raster.kind] ?? Shelf()

        if shelf.x + raster.width > atlasSize {
            // Next shelf.
            shelf.x = 0
            shelf.y += shelf.rowHeight
            shelf.rowHeight = 0
        }
        guard shelf.y + raster.height <= atlasSize else { throw Full() }

        let x = shelf.x
        let y = shelf.y
        shelf.x += raster.width
        shelf.rowHeight = max(shelf.rowHeight, raster.height)
        shelves[raster.kind] = shelf

        let texture = raster.kind == .color ? colorTexture : grayscaleTexture
        let bytesPerPixel = raster.kind == .color ? 4 : 1
        raster.pixels.withUnsafeBytes { buffer in
            texture.replace(
                region: MTLRegionMake2D(x, y, raster.width, raster.height),
                mipmapLevel: 0,
                withBytes: buffer.baseAddress!,
                bytesPerRow: raster.width * bytesPerPixel
            )
        }

        return GlyphPlacement(
            kind: raster.kind,
            atlasX: UInt16(x),
            atlasY: UInt16(y),
            width: UInt16(raster.width),
            height: UInt16(raster.height),
            bearingX: Int16(clamping: raster.bearingX),
            bearingY: Int16(clamping: raster.bearingY)
        )
    }
}
