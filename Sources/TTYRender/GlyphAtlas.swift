import CoreGraphics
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
    /// The renderer responds by resetting and retrying, then by growing.
    public struct Full: Error {
        /// Which texture had no room.
        public var kind: GlyphPlacement.Kind
    }

    /// The largest a texture grows to: 64 MiB of colour, and room for more
    /// emoji than a screen has cells at any size they can be told apart.
    static let largestSize = 4096

    /// Where glyphs come from. An outline font, a bitmap font, or eventually
    /// a tileset -- the atlas only needs pixels and a cell size.
    public let provider: any GlyphProvider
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

    /// Printable ASCII by byte and face, beside the dictionaries: nearly all
    /// of a terminal's text, for which building a string and hashing it cost
    /// more than everything else about drawing the cell.
    private enum Known {
        case unknown
        case blank
        case placed(GlyphPlacement)
    }
    private var ascii = [Known](repeating: .unknown, count: 128 * 4)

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
        provider: any GlyphProvider,
        device: MTLDevice,
        grayscaleSize: Int = 2048,
        colorSize: Int = 1024
    ) throws {
        self.provider = provider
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

    /// How many times the atlas has started again. A placement kept from an
    /// earlier one points at whatever has been packed there since.
    private(set) var generation = 0

    /// Number of distinct glyphs currently resident.
    public var count: Int { placements.count }

    /// Drops every cached glyph and starts again on empty textures.
    ///
    /// New ones, because a frame still on the GPU is drawing from the old:
    /// packed over, its text would turn into other glyphs. The frame keeps
    /// them alive until it is done. Without the memory for new ones, a
    /// frame drawn wrong is better than none drawn at all.
    public func reset() {
        if let grayscale = try? Self.makeTexture(device: device, size: grayscaleSize, format: .r8Unorm),
            let color = try? Self.makeTexture(device: device, size: colorSize, format: .bgra8Unorm)
        {
            grayscaleTexture = grayscale
            colorTexture = color
        }
        startAgain()
    }

    /// Starts again on a texture twice as wide and tall for `kind`: one
    /// screen has more distinct glyphs than it holds, which starting again
    /// at the same size cannot help. False when it is as large as it gets,
    /// or there is no memory for more.
    func grow(_ kind: GlyphPlacement.Kind) -> Bool {
        let size = (kind == .color ? colorSize : grayscaleSize) * 2
        guard size <= Self.largestSize else { return false }
        let newGrayscale = kind == .grayscale ? size : grayscaleSize
        let newColor = kind == .color ? size : colorSize
        guard let grayscale = try? Self.makeTexture(device: device, size: newGrayscale, format: .r8Unorm),
            let color = try? Self.makeTexture(device: device, size: newColor, format: .bgra8Unorm)
        else { return false }
        grayscaleSize = newGrayscale
        colorSize = newColor
        grayscaleTexture = grayscale
        colorTexture = color
        startAgain()
        return true
    }

    private func startAgain() {
        generation += 1
        placements.removeAll(keepingCapacity: true)
        blanks.removeAll(keepingCapacity: true)
        ascii = [Known](repeating: .unknown, count: 128 * 4)
        shelves = [.grayscale: Shelf(), .color: Shelf()]
    }

    /// The placement for a cell's text as the terminal holds it.
    func placement(forUTF8 text: UnsafeRawBufferPointer, face: FontStack.Face) throws -> GlyphPlacement? {
        guard text.count == 1, let byte = text.first, byte < 128 else {
            return try placement(for: GlyphKey(text: String(decoding: text, as: UTF8.self), face: face))
        }
        let slot = Int(byte) << 2 | (face.bold ? 1 : 0) | (face.italic ? 2 : 0)
        switch ascii[slot] {
        case .placed(let placement): return placement
        case .blank: return nil
        case .unknown: break
        }
        let found = try placement(for: GlyphKey(text: String(UnicodeScalar(byte)), face: face))
        ascii[slot] = found.map(Known.placed) ?? .blank
        return found
    }

    /// Returns the placement for `key`, rasterizing on a miss.
    ///
    /// Returns nil for a glyph with no ink -- a space, or a codepoint the font
    /// stack renders as nothing. Throws ``Full`` when the atlas has no room.
    public func placement(for key: GlyphKey) throws -> GlyphPlacement? {
        if let placement = placements[key] { return placement }
        if blanks.contains(key) { return nil }

        // Box-drawing and block characters are drawn as geometry rather than
        // taken from whatever provides glyphs, so they tile exactly at any
        // cell size. See BoxDrawing for why a font is the wrong source.
        let raster: RasterGlyph?
        if key.text.unicodeScalars.count == 1,
            let scalar = key.text.unicodeScalars.first,
            BoxDrawing.handles(scalar)
        {
            raster = rasterizeBoxDrawing(scalar)
        } else {
            raster = provider.rasterize(key.text, face: key.face)
        }

        guard let raster, raster.width > 0, raster.height > 0 else {
            blanks.insert(key)
            return nil
        }

        let placement = try pack(raster)
        placements[key] = placement
        return placement
    }

    // MARK: - Rasterization

    // MARK: - Box drawing

    /// Draws a box-drawing or block character filling exactly one cell.
    private func rasterizeBoxDrawing(_ scalar: Unicode.Scalar) -> RasterGlyph? {
        let metrics = provider.metrics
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
            // Axis-aligned rectangles on whole pixels: antialiasing would only
            // soften edges that are already exact.
            context.setShouldAntialias(false)
            drew = BoxDrawing.draw(
                scalar, into: context, cellWidth: width, cellHeight: height
            )
        }
        guard drew else { return nil }

        return RasterGlyph(
            isColor: false,
            width: width,
            height: height,
            pixels: pixels,
            bearingX: 0,
            // The bitmap is the cell, so its top edge sits a full baseline
            // above the pen. The renderer adds the baseline back.
            bearingY: -metrics.baseline
        )
    }

    // MARK: - Packing

    private func pack(_ raster: RasterGlyph) throws -> GlyphPlacement {
        let kind: GlyphPlacement.Kind = raster.isColor ? .color : .grayscale
        let atlasSize = raster.isColor ? colorSize : grayscaleSize
        var shelf = shelves[kind] ?? Shelf()

        if shelf.x + raster.width > atlasSize {
            // Next shelf.
            shelf.x = 0
            shelf.y += shelf.rowHeight
            shelf.rowHeight = 0
        }
        guard raster.width <= atlasSize, shelf.y + raster.height <= atlasSize else { throw Full(kind: kind) }

        let x = shelf.x
        let y = shelf.y
        shelf.x += raster.width
        shelf.rowHeight = max(shelf.rowHeight, raster.height)
        shelves[kind] = shelf

        let texture = raster.isColor ? colorTexture : grayscaleTexture
        let bytesPerPixel = raster.isColor ? 4 : 1
        raster.pixels.withUnsafeBytes { buffer in
            texture.replace(
                region: MTLRegionMake2D(x, y, raster.width, raster.height),
                mipmapLevel: 0,
                withBytes: buffer.baseAddress!,
                bytesPerRow: raster.width * bytesPerPixel
            )
        }

        return GlyphPlacement(
            kind: kind,
            atlasX: UInt16(x),
            atlasY: UInt16(y),
            width: UInt16(raster.width),
            height: UInt16(raster.height),
            bearingX: Int16(clamping: raster.bearingX),
            bearingY: Int16(clamping: raster.bearingY)
        )
    }
}
