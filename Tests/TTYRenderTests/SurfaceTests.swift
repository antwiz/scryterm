import GhosttyVt
import Metal
import TTYVT
import Testing

@testable import TTYRender

// The surface is what a theme paints *under* the grid: paper grain, an aged
// edge. These look at pixels, because the property that matters -- does it
// read as paper, does it stay out of the text's way -- is only visible there.

private let paperColour = GhosttyColorRgb(r: 236, g: 222, b: 190)
private let inkColour = GhosttyColorRgb(r: 52, g: 36, b: 24)

private func render(
    _ content: String = "",
    columns: Int = 24,
    rows: Int = 8,
    configure: (inout TerminalRenderer.Options) -> Void = { _ in }
) throws -> Frame? {
    guard MTLCreateSystemDefaultDevice() != nil else { return nil }
    let terminal = try Terminal(columns: columns, rows: rows)
    terminal.setDefaultColors(
        background: paperColour, foreground: inkColour, cursor: nil, palette: []
    )
    // Out of the way, so it never lands in a region a test samples.
    terminal.write(content + "\u{1b}[?25l")
    let state = try RenderState()
    try state.update(from: terminal)

    var options = TerminalRenderer.Options()
    options.padding = 16
    configure(&options)
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let renderer = try TerminalRenderer(glyphs: fonts, options: options)
    return Frame(
        try renderer.renderImage(state), metrics: fonts.metrics, padding: options.padding
    )
}

/// Empty grid cells, well inside the grid and clear of any text.
private func blankCells(_ frame: Frame) -> [SIMD3<UInt8>] {
    (2..<6).flatMap { row in (12..<20).flatMap { frame.colors(column: $0, row: row) } }
}

private func paper(_ options: inout TerminalRenderer.Options) {
    options.surface.texture = .paper
}

@Test func surfaceUniformsMatchTheShaderLayout() {
    #expect(MemoryLayout<SurfaceUniforms>.stride == 80)
}

@Test func withoutASurfaceTheBackgroundIsFlat() throws {
    guard let frame = try render() else { return }
    let flat = SIMD3(paperColour.r, paperColour.g, paperColour.b)
    #expect(blankCells(frame).allSatisfy { $0 == flat })
    #expect(frame.pixels(x: 0..<16, y: 0..<16).allSatisfy { $0 == flat }, "padding too")
}

@Test func paperVariesTheBackgroundButKeepsItsTone() throws {
    guard let frame = try render(configure: paper) else { return }
    let cells = blankCells(frame)
    #expect(roughness(cells) > 2, "paper has grain; a flat fill does not")
    #expect(Set(cells).count > 50)
    // Still recognisably the theme's colour: texture modulates it, it does not
    // replace it.
    let base = (Double(paperColour.r) + Double(paperColour.g) + Double(paperColour.b)) / 3
    #expect(abs(brightness(cells) - base) < 20)
}

@Test func paperReachesThePadding() throws {
    // The padding is the surface's edge, not a frame around it.
    guard let frame = try render(configure: paper) else { return }
    #expect(roughness(frame.pixels(x: 0..<frame.width, y: 0..<12)) > 2)
}

@Test func paperIsTheSameEveryFrame() throws {
    // A function of position alone. Anything that varied by frame would need
    // frames to be drawn, and the loop is demand-driven.
    guard let first = try render(configure: paper),
        let second = try render(configure: paper)
    else { return }
    #expect(first.pixels == second.pixels)
}

@Test func strengthScalesTheGrain() throws {
    guard let full = try render(configure: paper),
        let faint = try render(configure: {
            paper(&$0)
            $0.surface.strength = 0.3
        })
    else { return }
    #expect(roughness(blankCells(faint)) < roughness(blankCells(full)))
}

@Test func paperRunsUnderColouredCellsToo() throws {
    // Paint on paper still shows the paper. A red background is not a hole.
    guard let frame = try render("\u{1b}[41m          \u{1b}[0m", configure: paper) else { return }
    let painted = (2..<8).flatMap { frame.colors(column: $0, row: 0) }
    #expect(roughness(painted) > 1)
    #expect(painted.allSatisfy { $0.x > $0.y }, "still red")
}

@Test func textStaysCrispOnPaper() throws {
    // The grain is under the ink, never in it: the solid middle of a stroke is
    // exactly the ink colour on both.
    let ink = SIMD4<UInt8>(inkColour.r, inkColour.g, inkColour.b, 255)
    guard let plain = try render("HHHH"), let textured = try render("HHHH", configure: paper)
    else { return }
    #expect(plain.contains(ink, column: 1, row: 0))
    #expect(textured.contains(ink, column: 1, row: 0))
}

@Test func aVignetteDarkensTheEdgesAndLeavesTheMiddle() throws {
    guard let frame = try render(configure: { $0.surface.vignette = 0.8 }) else { return }
    let middle = frame.pixels(
        x: frame.width / 2 - 4..<frame.width / 2 + 4,
        y: frame.height / 2 - 4..<frame.height / 2 + 4
    )
    let corner = frame.pixels(x: 0..<6, y: 0..<6)
    #expect(brightness(corner) < brightness(middle) - 20)
    #expect(middle.allSatisfy { $0 == SIMD3(paperColour.r, paperColour.g, paperColour.b) })
}

@Test func aVignetteColourTintsTheEdges() throws {
    // Multiplied toward, so a warm umber edge reads as aged rather than as a
    // grey shadow.
    guard
        let frame = try render(configure: {
            $0.surface.vignette = 1
            $0.surface.vignetteColor = SIMD4(150, 60, 20, 255)
        })
    else { return }
    let corner = frame.pixels(x: 0..<6, y: 0..<6)
    let red = corner.reduce(0) { $0 + Int($1.x) }
    let blue = corner.reduce(0) { $0 + Int($1.z) }
    #expect(red > blue * 2)
}

@Test func magnifiedPaperIsMadeOfMagnifiedPixels() throws {
    // At pixel scale 3 the grain is three device pixels to a grain pixel, the
    // same as the text, rather than finer than the grid it sits under.
    guard
        let frame = try render(configure: {
            paper(&$0)
            $0.pixelScale = 3
            $0.padding = 0
        })
    else { return }
    var blocksAgree = true
    for blockY in 4..<14 {
        for blockX in 4..<30 {
            let origin = frame.pixel(x: blockX * 3, y: blockY * 3)
            for dy in 0..<3 {
                for dx in 0..<3 where frame.pixel(x: blockX * 3 + dx, y: blockY * 3 + dy) != origin {
                    blocksAgree = false
                }
            }
        }
    }
    #expect(blocksAgree)
    #expect(roughness(frame.pixels(x: 12..<90, y: 12..<42)) > 2)
}

@Test func magnifiedPaperReachesThePaddingToo() throws {
    guard
        let frame = try render(configure: {
            paper(&$0)
            $0.pixelScale = 2
        })
    else { return }
    #expect(roughness(frame.pixels(x: 0..<frame.width, y: 0..<12)) > 2)
}
