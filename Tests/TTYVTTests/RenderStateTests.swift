import Foundation
import TTYVT
import Testing

/// Reads a row's text out of the render state, for assertions.
private func rowText(_ state: RenderState, at viewportY: Int) throws -> String {
    var text = ""
    let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
    defer { scratch.deallocate() }

    try state.forEachRow { row in
        guard row.viewportY == viewportY else { return }
        try row.forEachCell { cell in
            guard cell.graphemeCount > 0 else {
                text += " "
                return
            }
            let length = try cell.graphemeUTF8(into: scratch)
            text += String(
                decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]),
                as: UTF8.self
            )
        }
    }
    return text
}

@Test func terminalReportsItsGrid() throws {
    let terminal = try Terminal(columns: 80, rows: 24)
    #expect(terminal.columns == 80)
    #expect(terminal.rows == 24)
}

@Test func renderStateMirrorsTheGrid() throws {
    let terminal = try Terminal(columns: 40, rows: 5)
    let state = try RenderState()
    try state.update(from: terminal)

    #expect(state.columns == 40)
    #expect(state.rows == 5)
}

@Test func plainTextRoundTripsThroughTheRenderState() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    let state = try RenderState()
    terminal.write("hello")
    try state.update(from: terminal)

    #expect(try rowText(state, at: 0).hasPrefix("hello"))
}

@Test func writesSplitMidSequenceStillParse() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    let state = try RenderState()

    // A pty read can land anywhere, including inside a CSI or a UTF-8
    // sequence. The parser must carry state across writes.
    terminal.write([0x1b, 0x5b])  // ESC [
    terminal.write([0x31, 0x6d])  // 1 m   -> SGR bold
    terminal.write([0xe6, 0x97])  // first two bytes of U+65E5
    terminal.write([0xa5])  // last byte

    try state.update(from: terminal)
    #expect(try rowText(state, at: 0).hasPrefix("\u{65E5}"))
    var bold: [Bool] = []
    try state.forEachRow { row in
        guard row.viewportY == 0 else { return }
        try row.forEachCell { cell in if cell.column == 0 { bold.append(try cell.style().isBold) } }
    }
    #expect(bold == [true], "the split SGR took effect")
}

@Test func styleAndColorSurviveTheRoundTrip() throws {
    let terminal = try Terminal(columns: 20, rows: 2)
    let state = try RenderState()
    terminal.write("\u{1b}[1;4;38;2;10;20;30mX\u{1b}[0m")
    try state.update(from: terminal)

    var inspected = false
    try state.forEachRow { row in
        guard row.viewportY == 0 else { return }
        try row.forEachCell { cell in
            guard cell.column == 0 else { return }
            inspected = true
            #expect(cell.hasStyling)

            let style = try cell.style()
            #expect(style.isBold)
            #expect(style.underline == .single)

            let fg = try #require(cell.foregroundColor)
            #expect(fg.r == 10)
            #expect(fg.g == 20)
            #expect(fg.b == 30)
        }
    }
    #expect(inspected, "never reached column 0 of row 0")
}

@Test func dirtyTrackingClearsAndResets() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    let state = try RenderState()

    terminal.write("first")
    try state.update(from: terminal)
    #expect(state.dirty != .clean)

    try state.markClean()
    #expect(state.dirty == .clean)

    // A clean frame has no dirty rows to visit, whatever the grid holds.
    var dirtyRows = 0
    try state.forEachRow(dirtyOnly: true) { _ in dirtyRows += 1 }
    #expect(dirtyRows == 0)

    terminal.write("\r\nsecond")
    try state.update(from: terminal)
    #expect(state.dirty != .clean)

    dirtyRows = 0
    try state.forEachRow(dirtyOnly: true) { _ in dirtyRows += 1 }
    #expect(dirtyRows > 0)
}

@Test func everyViewportRowIsVisitedInOrder() throws {
    let terminal = try Terminal(columns: 10, rows: 4)
    let state = try RenderState()
    try state.update(from: terminal)

    var seen: [Int] = []
    try state.forEachRow { seen.append($0.viewportY) }
    #expect(seen == [0, 1, 2, 3])
}

@Test func overscanCapturesRowsOutsideTheViewport() throws {
    let terminal = try Terminal(columns: 10, rows: 3)
    let state = try RenderState()
    try state.setOverscanRequest(.init(above: 2, below: 2))

    // Produce scrollback so there is something above the viewport to capture.
    for line in 0..<10 { terminal.write("line \(line)\r\n") }
    try state.update(from: terminal)

    let overscan = try state.overscan()
    #expect(overscan.above > 0, "scrollback exists, so rows above should be captured")
    // Scrolled to the bottom, so there is nothing below to capture.
    #expect(overscan.below == 0)

    // Overscan rows above the viewport carry negative positions.
    var positions: [Int] = []
    try state.forEachRow { positions.append($0.viewportY) }
    #expect(positions.contains { $0 < 0 })
    #expect(positions == positions.sorted())
}

@Test func rowIdentityFollowsContentAcrossScrolling() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    let state = try RenderState()

    terminal.write("anchor\r\n")
    try state.update(from: terminal)

    var anchorID: RenderState.RowID?
    try state.forEachRow { row in
        if row.viewportY == 0 { anchorID = row.id }
    }
    let original = try #require(anchorID)
    #expect(original.isValid, "a zeroed id means no row")

    // Push the anchor row up by one.
    terminal.write("next\r\n")
    try state.update(from: terminal)

    var movedID: RenderState.RowID?
    try state.forEachRow { row in
        if row.viewportY == 0 { movedID = row.id }
    }
    let moved = try #require(movedID)
    #expect(moved == original)
}

@Test func graphemeBufferReportsRequiredSizeWhenTooSmall() throws {
    let terminal = try Terminal(columns: 20, rows: 2)
    let state = try RenderState()
    terminal.write("A")
    try state.update(from: terminal)

    let tiny = UnsafeMutableRawBufferPointer.allocate(byteCount: 0, alignment: 1)
    defer { tiny.deallocate() }

    var checked = false
    try state.forEachRow { row in
        guard row.viewportY == 0 else { return }
        try row.forEachCell { cell in
            guard cell.column == 0 else { return }
            checked = true
            #expect(throws: VTError.outOfSpace(required: 1)) {
                _ = try cell.graphemeUTF8(into: tiny)
            }
        }
    }
    #expect(checked)
}

@Test func resizeReflowsAndUpdatesReportedGrid() throws {
    let terminal = try Terminal(columns: 40, rows: 5)
    let state = try RenderState()
    terminal.write("this line is too long for twenty")

    try terminal.resize(columns: 20, rows: 4, cellWidthPx: 8, cellHeightPx: 17)
    #expect(terminal.columns == 20)
    #expect(terminal.rows == 4)

    try state.update(from: terminal)
    #expect(state.columns == 20)
    #expect(state.rows == 4)
    #expect(try rowText(state, at: 0) == "this line is too lon")
    #expect(try rowText(state, at: 1).hasPrefix("g for twenty"), "wrapped, not cut")
}
