import Foundation
import Metal
import Testing

@testable import TTYRender

/// A 5x7 BDF with three glyphs, written to a temp file.
///
/// Hand-authored rather than loaded from a real font so the expected pixels
/// are known exactly: a parser bug shows up as a specific wrong pixel rather
/// than as "the text looks odd".
private func writeTestBDF() throws -> String {
    // Rows are MSB-first and padded to a whole byte, so a 5-pixel row is one
    // byte left-aligned -- the pattern shifted up by three.
    func rows(_ patterns: [String]) -> [String] {
        patterns.map { String(format: "%02X", Int($0, radix: 2)! << 3) }
    }

    var lines = [
        "STARTFONT 2.1",
        "FONT -spritty-test-5x7",
        "FONTBOUNDINGBOX 5 7 0 0",
        "STARTPROPERTIES 2",
        "FONT_ASCENT 7",
        "FONT_DESCENT 1",
        "ENDPROPERTIES",
        "CHARS 3",
    ]

    let glyphs: [(Int, [String])] = [
        // A full 5x7 block: every pixel on, so packing and bit order are
        // unambiguous.
        (Int(UInt8(ascii: "#")), Array(repeating: "11111", count: 7)),
        // A vertical bar down the left column only.
        (Int(UInt8(ascii: "|")), Array(repeating: "10000", count: 7)),
        // A single pixel, top-right.
        (Int(UInt8(ascii: ".")), ["00001"] + Array(repeating: "00000", count: 6)),
    ]

    for (code, patterns) in glyphs {
        lines += [
            "STARTCHAR U+\(String(format: "%04X", code))",
            "ENCODING \(code)",
            "DWIDTH 6 0",
            "BBX 5 7 0 0",
            "BITMAP",
        ]
        lines += rows(patterns)
        lines.append("ENDCHAR")
    }
    lines.append("ENDFONT")

    let path = NSTemporaryDirectory() + "spritty-test-\(UUID().uuidString).bdf"
    try lines.joined(separator: "\n").write(
        toFile: path, atomically: true, encoding: .utf8
    )
    return path
}

// MARK: - BDF

@Test func bdfMetricsComeFromTheFontsOwnDeclarations() throws {
    let path = try writeTestBDF()
    defer { try? FileManager.default.removeItem(atPath: path) }

    let font = try BitmapFont(bdf: path)
    // DWIDTH is the advance, and ascent + descent is the cell.
    #expect(font.metrics.cellWidth == 6)
    #expect(font.metrics.cellHeight == 8)
    #expect(font.metrics.baseline == 7)
    #expect(font.displayName.contains("spritty-test"))
}

@Test func bdfBitmapsDecodeWithTheRightBitOrder() throws {
    let path = try writeTestBDF()
    defer { try? FileManager.default.removeItem(atPath: path) }
    let font = try BitmapFont(bdf: path)

    let full = try #require(font.rasterize("#", face: .regular))
    #expect(full.width == 5)
    #expect(full.height == 7)
    #expect(!full.isColor)
    #expect(full.pixels.allSatisfy { $0 == 255 }, "every pixel of a full block should be set")

    // MSB first means the leftmost pixel is the high bit. Getting this
    // backwards mirrors every glyph, which is easy to miss on symmetric ones.
    let bar = try #require(font.rasterize("|", face: .regular))
    for row in 0..<bar.height {
        #expect(bar.pixels[row * bar.width] == 255, "left column should be set")
        for column in 1..<bar.width {
            #expect(bar.pixels[row * bar.width + column] == 0, "column \(column) should be clear")
        }
    }

    let dot = try #require(font.rasterize(".", face: .regular))
    #expect(dot.pixels[dot.width - 1] == 255, "top-right pixel should be set")
    #expect(dot.pixels.filter { $0 != 0 }.count == 1)
}

@Test func bdfBearingsConvertFromBaselineUpToTopDown() throws {
    let path = try writeTestBDF()
    defer { try? FileManager.default.removeItem(atPath: path) }
    let font = try BitmapFont(bdf: path)

    // BDF measures up from the baseline to the bitmap's bottom edge; we
    // measure down from the baseline to its top edge. With BBX yoff 0 and a
    // 7-tall glyph, the top edge is 7 above the baseline.
    let glyph = try #require(font.rasterize("#", face: .regular))
    #expect(glyph.bearingX == 0)
    #expect(glyph.bearingY == -7)
}

@Test func bdfSyntheticBoldWidensByOnePixel() throws {
    let path = try writeTestBDF()
    defer { try? FileManager.default.removeItem(atPath: path) }
    let font = try BitmapFont(bdf: path)

    let regular = try #require(font.rasterize("|", face: .regular))
    let bold = try #require(font.rasterize("|", face: GlyphFace(bold: true)))
    // A bitmap font ships one weight, so bold smears a pixel right.
    #expect(bold.width == regular.width + 1)
    #expect(bold.pixels[0] == 255)
    #expect(bold.pixels[1] == 255, "the smear should fill the neighbour")
}

@Test func bdfUnknownCodepointsProduceNothing() throws {
    let path = try writeTestBDF()
    defer { try? FileManager.default.removeItem(atPath: path) }
    let font = try BitmapFont(bdf: path)
    #expect(font.rasterize("Z", face: .regular) == nil)
}

@Test func bdfLoadingReportsFailuresRatherThanCrashing() {
    #expect(throws: (any Error).self) {
        _ = try BitmapFont(bdf: "/nonexistent/path/font.bdf")
    }
}

// MARK: - Pixelizing

/// A provider with one glyph whose coverage ramps, so thresholding is visible.
private final class RampProvider: GlyphProvider {
    let metrics = CellMetrics(
        cellWidth: 4, cellHeight: 4, baseline: 3,
        underlinePosition: 3, underlineThickness: 1, strikethroughPosition: 2
    )
    let displayName = "ramp"
    var isColor = false
    var levels: [UInt8] = [0, 60, 120, 200]

    func rasterize(_ text: String, face: GlyphFace) -> RasterGlyph? {
        guard text != " " else { return nil }
        return RasterGlyph(
            isColor: isColor,
            width: levels.count,
            height: 1,
            pixels: levels,
            bearingX: 0,
            bearingY: -3
        )
    }
}

@Test func pixelizingSnapsCoverageToFullyOnOrOff() {
    let source = RampProvider()
    let pixelized = PixelizedFont(source: source, threshold: 110)

    let glyph = pixelized.rasterize("x", face: .regular)
    let pixels = try? #require(glyph?.pixels)
    // Antialiased edges are exactly what pixel art must not have.
    #expect(pixels == [0, 0, 255, 255])
}

@Test func pixelizingRespectsTheThreshold() {
    let source = RampProvider()
    #expect(
        PixelizedFont(source: source, threshold: 50).rasterize("x", face: .regular)?
            .pixels == [0, 255, 255, 255])
    #expect(
        PixelizedFont(source: source, threshold: 210).rasterize("x", face: .regular) == nil,
        "a glyph thresholded away entirely should not occupy the atlas")
}

@Test func pixelizingPassesColorGlyphsThrough() {
    // Thresholding an emoji turns it into a blob. It looking out of place in
    // a pixel-art terminal is a design problem, not one a threshold solves.
    let source = RampProvider()
    source.isColor = true
    let glyph = PixelizedFont(source: source).rasterize("x", face: .regular)
    #expect(glyph?.isColor == true)
    #expect(glyph?.pixels == [0, 60, 120, 200], "colour glyphs must be untouched")
}

@Test func pixelizingKeepsTheSourcesMetrics() {
    let source = RampProvider()
    let pixelized = PixelizedFont(source: source)
    #expect(pixelized.metrics == source.metrics)
    #expect(pixelized.displayName.contains("ramp"))
}

// MARK: - Magnification

@Test func pixelScaleMultipliesTheCellSize() throws {
    guard MTLCreateSystemDefaultDevice() != nil else { return }
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 1)

    var options = TerminalRenderer.Options()
    options.pixelScale = 3
    let renderer = try TerminalRenderer(glyphs: fonts, options: options)

    #expect(renderer.scaledCellSize.width == fonts.metrics.cellWidth * 3)
    #expect(renderer.scaledCellSize.height == fonts.metrics.cellHeight * 3)
    // The glyphs themselves stay native size; only the presentation grows.
    #expect(renderer.glyphs.metrics.cellWidth == fonts.metrics.cellWidth)
}

@Test func gridAndSurfaceRoundTripAtEveryScale() throws {
    guard MTLCreateSystemDefaultDevice() != nil else { return }
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 1)

    for scale in 1...4 {
        var options = TerminalRenderer.Options()
        options.pixelScale = scale
        let renderer = try TerminalRenderer(glyphs: fonts, options: options)

        let surface = renderer.surfaceSize(columns: 80, rows: 24)
        let grid = renderer.gridSize(width: surface.width, height: surface.height)
        #expect(grid.columns == 80, "columns did not round-trip at \(scale)x")
        #expect(grid.rows == 24, "rows did not round-trip at \(scale)x")
    }
}

@Test func magnifiedFramesAreLargerButHoldTheSameGrid() throws {
    guard MTLCreateSystemDefaultDevice() != nil else { return }
    let fonts = FontStack(families: ["Menlo"], pointSize: 8, scale: 1)
    let terminal = try TTYVTTerminalStub()

    var plain = TerminalRenderer.Options()
    plain.pixelScale = 1
    var magnified = TerminalRenderer.Options()
    magnified.pixelScale = 3

    let plainRenderer = try TerminalRenderer(glyphs: fonts, options: plain)
    let magnifiedRenderer = try TerminalRenderer(glyphs: fonts, options: magnified)

    let plainImage = try plainRenderer.renderImage(terminal.state)
    let magnifiedImage = try magnifiedRenderer.renderImage(terminal.state)

    // Three times the pixels for the same 20x4 grid -- the grid is magnified,
    // not re-laid-out.
    #expect(magnifiedImage.width > plainImage.width * 2)
    #expect(magnifiedImage.height > plainImage.height * 2)
}
