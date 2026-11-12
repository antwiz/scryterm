import CoreGraphics
import GhosttyVt
import Metal
import TTYVT
import Testing

@testable import TTYRender

// Selection and cursor colours are decided per frame in the cell pass, so
// these look at the pixels a frame produces rather than at the instance
// buffers -- what matters is what ends up on screen, block over glyph.

private let red = SIMD4<UInt8>(220, 30, 30, 255)
private let green = SIMD4<UInt8>(30, 220, 30, 255)
private let blue = SIMD4<UInt8>(30, 30, 220, 255)
private let yellow = GhosttyColorRgb(r: 240, g: 220, b: 0)

private func rgb(_ color: SIMD4<UInt8>) -> SIMD3<UInt8> { SIMD3(color.x, color.y, color.z) }
private func rgb(_ color: GhosttyColorRgb) -> SIMD3<UInt8> { SIMD3(color.r, color.g, color.b) }

private func render(
    _ terminal: Terminal,
    options configure: (inout TerminalRenderer.Options) -> Void = { _ in }
) throws -> Frame? {
    guard MTLCreateSystemDefaultDevice() != nil else { return nil }
    var options = TerminalRenderer.Options()
    options.padding = 0
    configure(&options)
    // Large enough that a stem is several pixels wide and has a solid core.
    let fonts = FontStack(families: ["Menlo"], pointSize: 16, scale: 2)
    let renderer = try TerminalRenderer(glyphs: fonts, options: options)
    let state = try RenderState()
    try state.update(from: terminal)
    return Frame(try renderer.renderImage(state), metrics: fonts.metrics)
}

private func terminalWithSelectedWord() throws -> Terminal {
    let terminal = try Terminal(columns: 12, rows: 2)
    terminal.write("HHHHH world\r\n")
    terminal.selection = try terminal.selectWord(at: terminal.gridRef(column: 0, row: 0))
    return terminal
}

@Test func selectionUsesTheThemesColours() throws {
    let terminal = try terminalWithSelectedWord()
    guard
        let frame = try render(
            terminal,
            options: {
                $0.selectionBackground = red
                $0.selectionForeground = green
            })
    else { return }

    #expect(frame.background(column: 0, row: 0) == rgb(red))
    #expect(frame.contains(green, column: 0, row: 0))
    // Outside the selection nothing changes.
    #expect(frame.background(column: 7, row: 0) != rgb(red))
}

@Test func selectionWithoutColoursInverts() throws {
    let terminal = try terminalWithSelectedWord()
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 10, g: 10, b: 10),
        foreground: GhosttyColorRgb(r: 230, g: 230, b: 230),
        cursor: nil, palette: []
    )
    guard let frame = try render(terminal) else { return }

    #expect(frame.background(column: 0, row: 0) == SIMD3(230, 230, 230))
    #expect(frame.background(column: 7, row: 0) == SIMD3(10, 10, 10))
}

@Test func onlyASelectionBackgroundKeepsTheCellsForeground() throws {
    let terminal = try terminalWithSelectedWord()
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 10, g: 10, b: 10),
        foreground: GhosttyColorRgb(r: 30, g: 220, b: 30),
        cursor: nil, palette: []
    )
    guard let frame = try render(terminal, options: { $0.selectionBackground = red })
    else { return }

    #expect(frame.background(column: 0, row: 0) == rgb(red))
    #expect(frame.contains(green, column: 0, row: 0))
}

@Test func selectionColoursWinOverARoleTint() throws {
    // A role tint applies where the program left the colour undecided, which
    // a selected cell's colour is not: the selection decided it.
    let terminal = try terminalWithSelectedWord()
    guard
        let frame = try render(
            terminal,
            options: {
                $0.selectionBackground = red
                $0.selectionForeground = green
                $0.roleStyles[.output] = .init(tint: blue)
            })
    else { return }

    #expect(frame.contains(green, column: 0, row: 0))
    #expect(!frame.contains(blue, column: 0, row: 0))
}

/// A terminal with the block cursor sitting on an `H`.
private func terminalWithCursorOnText(cursor: GhosttyColorRgb = yellow) throws -> Terminal {
    let terminal = try Terminal(columns: 12, rows: 2)
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 10, g: 10, b: 10),
        foreground: GhosttyColorRgb(r: 230, g: 230, b: 230),
        cursor: cursor, palette: []
    )
    terminal.write("HH\u{1b}[D")
    return terminal
}

@Test func aBlockCursorIsOpaque() throws {
    guard let frame = try render(terminalWithCursorOnText()) else { return }
    // Exactly the cursor colour, not the cursor blended over the background.
    #expect(frame.background(column: 1, row: 0) == rgb(yellow))
    #expect(frame.background(column: 0, row: 0) == SIMD3(10, 10, 10))
}

@Test func theGlyphUnderABlockCursorIsDrawnInTheCursorTextColour() throws {
    guard
        let frame = try render(
            terminalWithCursorOnText(), options: { $0.cursorText = blue }
        )
    else { return }

    #expect(frame.background(column: 1, row: 0) == rgb(yellow))
    #expect(frame.contains(blue, column: 1, row: 0))
    // The glyph is not still drawn in its own colour beneath.
    #expect(!frame.contains(SIMD4(230, 230, 230, 255), column: 1, row: 0))
}

@Test func withoutACursorTextColourTheGlyphTakesTheCellBackground() throws {
    guard let frame = try render(terminalWithCursorOnText()) else { return }
    // Inverse video: the H reads as background-coloured strokes on the block.
    #expect(frame.contains(SIMD4(10, 10, 10, 255), column: 1, row: 0))
    #expect(!frame.contains(SIMD4(230, 230, 230, 255), column: 1, row: 0))
}

@Test func aCursorOnAWideCharacterCoversBothItsCells() throws {
    let terminal = try Terminal(columns: 12, rows: 2)
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 10, g: 10, b: 10),
        foreground: GhosttyColorRgb(r: 230, g: 230, b: 230),
        cursor: yellow, palette: []
    )
    // Back over the wide character: CUB lands on its tail.
    terminal.write("日\u{1b}[D")
    guard let frame = try render(terminal) else { return }

    #expect(frame.background(column: 0, row: 0) == rgb(yellow))
    #expect(frame.background(column: 1, row: 0) == rgb(yellow))
    #expect(frame.background(column: 2, row: 0) == SIMD3(10, 10, 10))
}
