import CoreGraphics

@testable import TTYRender

/// A rendered frame, readable by pixel and by cell.
///
/// Renderer tests look at pixels rather than instance buffers where what
/// matters is what ends up on screen -- a block over a glyph, a texture under
/// a cell.
struct Frame {
    let pixels: [UInt8]
    let width: Int
    let height: Int
    let cellWidth: Int
    let cellHeight: Int
    /// Where the grid starts, in pixels.
    let padding: Int

    init(_ image: CGImage, metrics: CellMetrics, padding: Int = 0) {
        width = image.width
        height = image.height
        cellWidth = metrics.cellWidth
        cellHeight = metrics.cellHeight
        self.padding = padding
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            // Bitmap memory is top-down whatever the context's coordinates
            // say, so row 0 of the buffer is the top of the frame.
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        self.pixels = pixels
    }

    func pixel(x: Int, y: Int) -> SIMD3<UInt8> {
        let index = (y * width + x) * 4
        return SIMD3(pixels[index], pixels[index + 1], pixels[index + 2])
    }

    func pixels(x: Range<Int>, y: Range<Int>) -> [SIMD3<UInt8>] {
        y.flatMap { row in x.map { pixel(x: $0, y: row) } }
    }

    func colors(column: Int, row: Int) -> [SIMD3<UInt8>] {
        let left = padding + column * cellWidth
        let top = padding + row * cellHeight
        return pixels(x: left..<left + cellWidth, y: top..<top + cellHeight)
    }

    /// The cell's most common colour, which is its background: a glyph
    /// covers far less than half a cell.
    func background(column: Int, row: Int) -> SIMD3<UInt8> {
        var counts: [SIMD3<UInt8>: Int] = [:]
        for color in colors(column: column, row: row) { counts[color, default: 0] += 1 }
        return counts.max { $0.value < $1.value }!.key
    }

    /// Whether any pixel in the cell is close to `color` -- the fully covered
    /// middle of a stroke, where antialiasing has not mixed in the background.
    func contains(_ color: SIMD4<UInt8>, column: Int, row: Int) -> Bool {
        colors(column: column, row: row).contains { pixel in
            abs(Int(pixel.x) - Int(color.x)) < 24
                && abs(Int(pixel.y) - Int(color.y)) < 24
                && abs(Int(pixel.z) - Int(color.z)) < 24
        }
    }
}

/// Mean brightness of some pixels, 0-255.
func brightness(_ pixels: [SIMD3<UInt8>]) -> Double {
    guard !pixels.isEmpty else { return 0 }
    let total = pixels.reduce(0.0) { $0 + (Double($1.x) + Double($1.y) + Double($1.z)) / 3 }
    return total / Double(pixels.count)
}

/// Standard deviation of brightness: zero for a flat fill, larger for texture.
func roughness(_ pixels: [SIMD3<UInt8>]) -> Double {
    let mean = brightness(pixels)
    let variance =
        pixels.reduce(0.0) {
            let value = (Double($1.x) + Double($1.y) + Double($1.z)) / 3 - mean
            return $0 + value * value
        } / Double(max(1, pixels.count))
    return variance.squareRoot()
}
