import Foundation

/// A bitmap font loaded from a BDF file.
///
/// BDF is the format the classic terminal pixel fonts ship in -- Cozette,
/// Creep, Tamzen, Terminus, Spleen. Glyphs are stored as pixels rather than
/// outlines, which is exactly what a pixel-art terminal wants: there is no
/// hinting or antialiasing to fight, and the designer already decided what
/// every character looks like at this exact size.
///
/// The format is plain text. A glyph looks like:
///
///     STARTCHAR A
///     ENCODING 65
///     DWIDTH 6 0
///     BBX 5 7 0 0
///     BITMAP
///     20
///     50
///     88
///     F8
///     88
///     ENDCHAR
///
/// Each BITMAP row is one row of pixels, hex encoded, MSB first, padded up to
/// a whole number of bytes.
public final class BitmapFont: GlyphProvider {
    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(String)
        case malformed(String)
        case noGlyphs

        public var description: String {
            switch self {
            case .unreadable(let path): return "could not read \(path)"
            case .malformed(let detail): return "malformed BDF: \(detail)"
            case .noGlyphs: return "BDF contained no glyphs"
            }
        }
    }

    private struct Glyph {
        var width: Int
        var height: Int
        /// Offsets from the pen position, BDF's convention: +x right, +y up
        /// from the baseline to the bitmap's *bottom* edge.
        var offsetX: Int
        var offsetY: Int
        /// One byte per pixel, row-major, 0 or 255.
        var pixels: [UInt8]
    }

    public let metrics: CellMetrics
    public let displayName: String

    private var glyphs: [UInt32: Glyph] = [:]
    /// Synthetic bold thickens by smearing one pixel right, since a bitmap
    /// font usually ships one weight.
    private let syntheticBold: Bool

    public init(bdf path: String, syntheticBold: Bool = true) throws {
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw LoadError.unreadable(path)
        }
        self.syntheticBold = syntheticBold

        var name = (path as NSString).lastPathComponent
        var boundingBox = (width: 0, height: 0)
        var ascent: Int?
        var descent: Int?
        var advance = 0

        var currentEncoding: UInt32?
        var currentBBX: (w: Int, h: Int, x: Int, y: Int)?
        var currentDWidth: Int?
        var bitmapRows: [String] = []
        var readingBitmap = false

        for line in contents.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            if readingBitmap {
                if trimmed == "ENDCHAR" {
                    readingBitmap = false
                    if let encoding = currentEncoding, let bbx = currentBBX {
                        glyphs[encoding] = Self.decode(rows: bitmapRows, bbx: bbx)
                        advance = max(advance, currentDWidth ?? bbx.w)
                    }
                    currentEncoding = nil
                    currentBBX = nil
                    currentDWidth = nil
                    bitmapRows.removeAll(keepingCapacity: true)
                } else {
                    bitmapRows.append(trimmed)
                }
                continue
            }

            let fields = trimmed.split(separator: " ").map(String.init)
            guard let keyword = fields.first else { continue }

            switch keyword {
            case "FONT" where fields.count > 1:
                name = fields.dropFirst().joined(separator: " ")
            case "FONTBOUNDINGBOX" where fields.count >= 3:
                boundingBox = (Int(fields[1]) ?? 0, Int(fields[2]) ?? 0)
            case "FONT_ASCENT" where fields.count >= 2:
                ascent = Int(fields[1])
            case "FONT_DESCENT" where fields.count >= 2:
                descent = Int(fields[1])
            case "ENCODING" where fields.count >= 2:
                // Negative encodings mark unmapped glyphs.
                if let value = Int(fields[1]), value >= 0 { currentEncoding = UInt32(value) }
            case "DWIDTH" where fields.count >= 2:
                currentDWidth = Int(fields[1])
            case "BBX" where fields.count >= 5:
                currentBBX = (
                    Int(fields[1]) ?? 0, Int(fields[2]) ?? 0,
                    Int(fields[3]) ?? 0, Int(fields[4]) ?? 0
                )
            case "BITMAP":
                readingBitmap = true
            default:
                break
            }
        }

        guard !glyphs.isEmpty else { throw LoadError.noGlyphs }

        // A BDF may omit FONT_ASCENT/DESCENT, in which case the bounding box
        // is the best available answer.
        let resolvedAscent = ascent ?? boundingBox.height
        let resolvedDescent = descent ?? 0
        let cellHeight = max(1, resolvedAscent + resolvedDescent)
        let cellWidth = max(1, advance > 0 ? advance : boundingBox.width)
        let thickness = max(1, cellHeight / 12)

        self.displayName = name
        self.metrics = CellMetrics(
            cellWidth: cellWidth,
            cellHeight: cellHeight,
            baseline: resolvedAscent,
            // One pixel below the baseline, clamped inside the cell: a bitmap
            // font has no underline metric and descenders are shallow.
            underlinePosition: min(cellHeight - thickness, resolvedAscent + 1),
            underlineThickness: thickness,
            strikethroughPosition: max(0, resolvedAscent - resolvedAscent / 3)
        )
    }

    /// Turns hex BITMAP rows into one byte per pixel.
    private static func decode(rows: [String], bbx: (w: Int, h: Int, x: Int, y: Int)) -> Glyph {
        var pixels = [UInt8](repeating: 0, count: max(0, bbx.w * bbx.h))
        let bytesPerRow = (bbx.w + 7) / 8

        for (rowIndex, row) in rows.enumerated() where rowIndex < bbx.h {
            var bytes: [UInt8] = []
            var index = row.startIndex
            while index < row.endIndex, bytes.count < bytesPerRow {
                let next = row.index(index, offsetBy: 2, limitedBy: row.endIndex) ?? row.endIndex
                if let byte = UInt8(row[index..<next], radix: 16) { bytes.append(byte) }
                index = next
            }
            for column in 0..<bbx.w {
                let byteIndex = column / 8
                guard byteIndex < bytes.count else { continue }
                // MSB first: the leftmost pixel is the high bit.
                let bit = 7 - (column % 8)
                if bytes[byteIndex] & (1 << bit) != 0 {
                    pixels[rowIndex * bbx.w + column] = 255
                }
            }
        }

        return Glyph(
            width: bbx.w, height: bbx.h, offsetX: bbx.x, offsetY: bbx.y, pixels: pixels
        )
    }

    public func rasterize(_ text: String, face: GlyphFace) -> RasterGlyph? {
        // A bitmap font maps codepoints, not clusters. Combining marks would
        // need composition we cannot do without outlines, so the base
        // codepoint is what gets drawn.
        guard let scalar = text.unicodeScalars.first,
            let glyph = glyphs[scalar.value] ?? glyphs[UInt32(0xFFFD)]
        else { return nil }
        guard glyph.width > 0, glyph.height > 0,
            glyph.pixels.contains(where: { $0 != 0 })
        else { return nil }

        var pixels = glyph.pixels
        var width = glyph.width

        if face.bold, syntheticBold {
            // Smear one pixel right. Crude, and exactly what bitmap terminals
            // have always done: there is no second weight to switch to.
            width += 1
            var bolded = [UInt8](repeating: 0, count: width * glyph.height)
            for row in 0..<glyph.height {
                for column in 0..<glyph.width where glyph.pixels[row * glyph.width + column] != 0 {
                    bolded[row * width + column] = 255
                    bolded[row * width + column + 1] = 255
                }
            }
            pixels = bolded
        }

        return RasterGlyph(
            isColor: false,
            width: width,
            height: glyph.height,
            pixels: pixels,
            bearingX: glyph.offsetX,
            // BDF measures up from the baseline to the bitmap's bottom edge;
            // we measure down from the baseline to its top edge.
            bearingY: -(glyph.offsetY + glyph.height)
        )
    }
}
