import Testing

@testable import TTYVT

private func text(_ bytes: [UInt8]) -> String { String(decoding: bytes, as: UTF8.self) }

@Test func historyIncludesScrollbackAndItsColours() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("first line\r\n")
    terminal.write("\u{1b}[31mred\u{1b}[0m words\r\n")
    for index in 0..<10 { terminal.write("line \(index)\r\n") }
    let history = text(try terminal.primaryScreenHistory())
    #expect(history.contains("first line"), "scrolled far off the screen")
    #expect(history.contains("line 9"))
    #expect(history.contains("\u{1b}["), "styled, not plain")
}

@Test func historyWrittenIntoAFreshTerminalDrawsTheSameAgain() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("\u{1b}[1;32mgreen and bold\u{1b}[0m\r\nplain\r\n")
    for index in 0..<6 { terminal.write("row \(index)\r\n") }
    let history = try terminal.primaryScreenHistory()

    let restored = try Terminal(columns: 20, rows: 4)
    restored.write(history)
    #expect(try restored.primaryScreenHistory() == history)
}

@Test func aWrappedLineComesBackWholeAtAnotherWidth() throws {
    let terminal = try Terminal(columns: 10, rows: 4)
    terminal.write("abcdefghijklmnop\r\n")
    let history = text(try terminal.primaryScreenHistory())
    #expect(history.contains("abcdefghijklmnop"), "one line, to wrap again where it lands")
}

@Test func underAFullScreenProgramTheHistoryIsTheShells() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("$ make\r\nbuilt\r\n$ vim\r\n")
    terminal.write("\u{1b}[?1049h\u{1b}[HEDITOR CONTENT")
    #expect(terminal.isAlternateScreen)
    let history = text(try terminal.primaryScreenHistory())
    #expect(history.contains("built"))
    #expect(!history.contains("EDITOR"))
    #expect(terminal.isAlternateScreen, "the live terminal is left as it was")
}

@Test func historyEndsLinesWithCarriageReturnAndLineFeed() throws {
    // A bare line feed keeps the column, and the history would come back
    // as a staircase.
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.write("one\r\ntwo\r\n")
    let history = text(try terminal.primaryScreenHistory())
    #expect(history.contains("one\r\ntwo"))
}

@Test func plainTextIsTheWordsWithoutTheirColours() throws {
    let terminal = try Terminal(columns: 10, rows: 3)
    terminal.write("\u{1b}[31mred\u{1b}[0m\r\nabcdefghijklmno\r\n")
    let text = try terminal.text()
    #expect(text.hasPrefix("red\nabcdefghijklmno"), "no escapes, and a wrapped line whole")
}
