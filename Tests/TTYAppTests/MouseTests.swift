import AppKit
import Foundation
import TTYVT
import Testing

@testable import TTYApp

private func encode(
    terminal: Terminal,
    action: MouseEncoder.Action,
    button: MouseEncoder.Button?,
    position: CGPoint = CGPoint(x: 0, y: 0),
    modifiers: NSEvent.ModifierFlags = []
) throws -> [UInt8]? {
    let encoder = try MouseEncoder()
    encoder.sync(with: terminal)
    // Size is not carried by sync(with:), and without it every encode
    // silently returns nothing.
    encoder.setSurfaceGeometry(
        screenWidth: 400, screenHeight: 200,
        cellWidth: 10, cellHeight: 20, padding: 0
    )
    return encoder.encode(
        action: action, button: button, position: position, modifiers: modifiers
    )
}

@Test func mouseEventsAreSilentUntilAProgramAsksForThem() throws {
    // Sending mouse bytes to a shell that never enabled tracking would inject
    // escape sequences into the command line.
    let terminal = try Terminal(columns: 40, rows: 10)
    #expect(!terminal.isMouseTrackingEnabled)
    #expect(try encode(terminal: terminal, action: .press, button: .left) == nil)
}

@Test func enablingTrackingMakesClicksEncode() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    // DECSET 1000: normal mouse tracking.
    terminal.write("\u{1b}[?1000h")
    #expect(terminal.isMouseTrackingEnabled)

    let bytes = try #require(try encode(terminal: terminal, action: .press, button: .left))
    // CSI M, then the button, column and row, each 32 up: the left button
    // on the first cell.
    #expect(bytes == Array("\u{1b}[M !!".utf8))

    terminal.write("\u{1b}[?1000l")
    #expect(!terminal.isMouseTrackingEnabled)
}

@Test func sgrModeChangesTheEncoding() throws {
    // The same click encodes differently depending on the mode the program
    // asked for, which is why this goes through libghostty-vt.
    let terminal = try Terminal(columns: 40, rows: 10)
    terminal.write("\u{1b}[?1000h")
    let legacy = try #require(try encode(terminal: terminal, action: .press, button: .left))

    // DECSET 1006: SGR extended reporting.
    terminal.write("\u{1b}[?1006h")
    let sgr = try #require(try encode(terminal: terminal, action: .press, button: .left))

    #expect(legacy != sgr)
    #expect(String(decoding: sgr, as: UTF8.self) == "\u{1b}[<0;1;1M")
}

@Test func positionMapsToTheCellUnderTheCursor() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    try terminal.resize(columns: 40, rows: 10, cellWidthPx: 10, cellHeightPx: 20)
    terminal.write("\u{1b}[?1000h\u{1b}[?1006h")

    let origin = try #require(
        try encode(
            terminal: terminal, action: .press, button: .left,
            position: CGPoint(x: 5, y: 5)
        ))
    let elsewhere = try #require(
        try encode(
            terminal: terminal, action: .press, button: .left,
            position: CGPoint(x: 35, y: 45)
        ))
    #expect(String(decoding: origin, as: UTF8.self) == "\u{1b}[<0;1;1M")
    #expect(String(decoding: elsewhere, as: UTF8.self) == "\u{1b}[<0;4;3M", "column 4, row 3")

    // Within one cell, the report is the same: the encoder reports cells.
    let sameCell = try #require(
        try encode(
            terminal: terminal, action: .press, button: .left,
            position: CGPoint(x: 9, y: 19)
        ))
    #expect(sameCell == origin)
}

@Test func motionIsReportedOnlyWhenRequested() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    // Normal tracking reports presses and releases, not motion.
    terminal.write("\u{1b}[?1000h")
    #expect(try encode(terminal: terminal, action: .motion, button: nil) == nil)

    // 1003 is any-event tracking, which does want motion.
    terminal.write("\u{1b}[?1003h")
    #expect(try encode(terminal: terminal, action: .motion, button: nil) != nil)
}

@Test func wheelEncodesAsButtonsFourAndFive() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    terminal.write("\u{1b}[?1000h\u{1b}[?1006h")

    let up = try #require(try encode(terminal: terminal, action: .press, button: .scrollUp))
    let down = try #require(try encode(terminal: terminal, action: .press, button: .scrollDown))
    #expect(String(decoding: up, as: UTF8.self) == "\u{1b}[<64;1;1M")
    #expect(String(decoding: down, as: UTF8.self) == "\u{1b}[<65;1;1M")
}

@Test func theAlternateScreenIsDetected() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    #expect(!terminal.isAlternateScreen)
    // DECSET 1049: the alternate screen, which is how vim takes over.
    terminal.write("\u{1b}[?1049h")
    #expect(terminal.isAlternateScreen)
    terminal.write("\u{1b}[?1049l")
    #expect(!terminal.isAlternateScreen)
}

@Test func scrollingTheViewportMovesThroughScrollback() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    for line in 0..<30 { terminal.write("line \(line)\r\n") }

    let state = try RenderState()
    try state.update(from: terminal)

    func topRow() throws -> String {
        var text = ""
        let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
        defer { scratch.deallocate() }
        try state.forEachRow { row in
            guard row.viewportY == 0 else { return }
            try row.forEachCell { cell in
                guard cell.graphemeCount > 0 else { return }
                let length = try cell.graphemeUTF8(into: scratch)
                text += String(
                    decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]),
                    as: UTF8.self
                )
            }
        }
        return text
    }

    let atBottom = try topRow()
    #expect(atBottom == "line 28", "the last two lines and the empty one after them")
    terminal.scrollViewport(.delta(-5))
    try state.update(from: terminal)
    #expect(try topRow() == "line 23")

    terminal.scrollViewport(.bottom)
    try state.update(from: terminal)
    #expect(try topRow() == atBottom)
}
