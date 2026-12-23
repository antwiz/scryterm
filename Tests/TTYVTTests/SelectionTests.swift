import Foundation
import TTYVT
import Testing

@Test func selectingAWordReturnsItsText() throws {
    let terminal = try Terminal(columns: 30, rows: 4)
    terminal.write("hello world")

    // Column 6 is inside "world".
    let selection = try #require(try terminal.selectWord(column: 6, row: 0))
    terminal.selection = selection

    #expect(try terminal.selectedText() == "world")
}

@Test func selectingALineTakesTheWholeRow() throws {
    let terminal = try Terminal(columns: 30, rows: 4)
    terminal.write("first line\r\nsecond line")

    let selection = try #require(try terminal.selectLine(column: 2, row: 1))
    terminal.selection = selection

    // Trimmed by default: a grid pads every row to full width, and pasting
    // that padding is noise.
    #expect(try terminal.selectedText() == "second line")
}

@Test func selectAllReachesScrollback() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    for line in 0..<20 { terminal.write("line \(line)\r\n") }

    let all: Selection = try #require(try terminal.selectAll())
    terminal.selection = all
    let text = try #require(try terminal.selectedText())
    // Scrolled off the viewport but still selected.
    #expect(text.contains("line 0"))
    #expect(text.contains("line 19"))
}

@Test func selectionCanBeClearedAndQueried() throws {
    let terminal = try Terminal(columns: 20, rows: 3)
    terminal.write("something")
    #expect(!terminal.hasSelection)
    #expect(try terminal.selectedText() == nil)

    terminal.selection = try terminal.selectWord(column: 0, row: 0)
    #expect(terminal.hasSelection)

    terminal.clearSelection()
    #expect(!terminal.hasSelection)
    #expect(try terminal.selectedText() == nil)
}

// MARK: - Gesture

@Test func draggingProducesASelection() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("hello world")
    let gesture = try SelectionGesture()
    let geometry = SelectionGesture.Geometry(
        columns: 20, cellWidth: 10, paddingLeft: 0, screenHeight: 80
    )

    // A press records an anchor; it does not select anything yet.
    let onPress = try gesture.handle(
        .press, terminal: terminal, column: 0, row: 0,
        position: (x: 2, y: 8), geometry: geometry, time: 0
    )
    #expect(onPress == nil)

    let onDrag = try gesture.handle(
        .drag, terminal: terminal, column: 4, row: 0,
        position: (x: 46, y: 8), geometry: geometry, time: 50_000_000
    )
    let selection = try #require(onDrag)
    terminal.selection = selection
    #expect(try terminal.selectedText() == "hello")
}

@Test func aSecondClickSelectsTheWordUnderIt() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("hello world")
    let gesture = try SelectionGesture()
    let geometry = SelectionGesture.Geometry(
        columns: 20, cellWidth: 10, paddingLeft: 0, screenHeight: 80
    )

    func click(at column: Int, time: UInt64) throws -> Selection? {
        let position = (x: Double(column) * 10 + 2, y: 8.0)
        // The press is what selects; a release never yields a selection.
        let selected = try gesture.handle(
            .press, terminal: terminal, column: column, row: 0,
            position: position, geometry: geometry, time: time
        )
        _ = try gesture.handle(
            .release, terminal: terminal, column: column, row: 0,
            position: position, geometry: geometry, time: time + 1_000_000
        )
        return selected
    }

    _ = try click(at: 7, time: 0)
    #expect(gesture.clickCount(terminal: terminal) == 1)

    // Close in time and place, so it counts as a double click rather than two.
    terminal.selection = try click(at: 7, time: 100_000_000)
    #expect(gesture.clickCount(terminal: terminal) == 2)
    #expect(try terminal.selectedText() == "world")
}

@Test func resettingForgetsTheGesture() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("hello world")
    let gesture = try SelectionGesture()
    let geometry = SelectionGesture.Geometry(
        columns: 20, cellWidth: 10, paddingLeft: 0, screenHeight: 80
    )

    _ = try gesture.handle(
        .press, terminal: terminal, column: 0, row: 0,
        position: (x: 2, y: 8), geometry: geometry, time: 0
    )
    _ = try gesture.handle(
        .release, terminal: terminal, column: 0, row: 0,
        position: (x: 2, y: 8), geometry: geometry, time: 1_000_000
    )
    #expect(gesture.clickCount(terminal: terminal) == 1)

    gesture.reset(terminal: terminal)
    #expect(gesture.clickCount(terminal: terminal) == 0)
}

// MARK: - Paste

@Test func singleLineTextIsSafeToPaste() {
    #expect(Paste.isSafe("ls -la"))
    #expect(Paste.isSafe("some plain text"))
}

@Test func textWithANewlineIsNotSafe() {
    // A shell runs it rather than leaving it on the command line, which is
    // how a command gets hidden inside something that looks like one line.
    #expect(!Paste.isSafe("ls\nrm -rf /"))
    #expect(!Paste.isSafe("trailing newline\n"))
}

@Test func aNewlineIsSafeInsideABracketedPasteAndItsEndMarkerIsNot() {
    #expect(Paste.isSafe("ls\nrm -rf /\r\n", bracketed: true))
    #expect(!Paste.isSafe("ls\nrm -rf /", bracketed: false))
    // The end marker would close the paste, and what follows would be typed.
    #expect(!Paste.isSafe("ls\u{1b}[201~\nrm -rf /", bracketed: true))
    #expect(!Paste.isSafe("ls\u{1b}[201~rm", bracketed: false))
}

@Test func bracketedPasteWrapsTheText() throws {
    let plain = try Paste.encode("hello", bracketed: false)
    let bracketed = try Paste.encode("hello", bracketed: true)

    #expect(String(decoding: plain, as: UTF8.self) == "hello")
    // CSI 200 ~ ... CSI 201 ~ is how a program tells pasted text from typed.
    let wrapped = String(decoding: bracketed, as: UTF8.self)
    #expect(wrapped.hasPrefix("\u{1b}[200~"))
    #expect(wrapped.hasSuffix("\u{1b}[201~"))
    #expect(wrapped.contains("hello"))
}

@Test func bracketedPasteModeIsDetected() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    #expect(!terminal.isBracketedPasteEnabled)
    terminal.write("\u{1b}[?2004h")
    #expect(terminal.isBracketedPasteEnabled)
    terminal.write("\u{1b}[?2004l")
    #expect(!terminal.isBracketedPasteEnabled)
}

// MARK: - write_pty

@Test func theTerminalAnswersDeviceQueries() throws {
    // Programs ask terminals questions and block on the answer. Without this
    // callback the replies are generated and dropped, and anything probing at
    // startup hangs or falls back to its dumbest mode.
    let terminal = try Terminal(columns: 20, rows: 4)
    let replies = Replies()
    terminal.setWritePTYHandler { replies.append($0) }

    // CSI 6n: report cursor position.
    terminal.write("\u{1b}[2;5H\u{1b}[6n")
    #expect(replies.text == "\u{1b}[2;5R")

    // And it can be removed again.
    terminal.setWritePTYHandler(nil)
    replies.clear()
    terminal.write("\u{1b}[6n")
    #expect(replies.text.isEmpty)
}

private final class Replies: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []

    func append(_ more: [UInt8]) { lock.withLock { bytes += more } }
    func clear() { lock.withLock { bytes.removeAll() } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }
}
