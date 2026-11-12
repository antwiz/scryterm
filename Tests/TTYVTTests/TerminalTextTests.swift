import Testing

@testable import TTYVT

@Test func anOSC8LinkIsReadFromItsCells() throws {
    let terminal = try Terminal(columns: 40, rows: 4)
    terminal.write("go \u{1B}]8;;https://example.com/docs\u{1B}\\here\u{1B}]8;;\u{1B}\\ now")
    #expect(terminal.hyperlink(column: 4, row: 0) == "https://example.com/docs")
    #expect(terminal.hyperlink(column: 0, row: 0) == nil)
    #expect(terminal.hyperlink(column: 8, row: 0) == nil)
}

@Test func aRowReadsAsAValuePerColumn() throws {
    let terminal = try Terminal(columns: 6, rows: 2)
    terminal.write("a猫 b")
    // A space the program wrote is text; a cell nothing reached is blank.
    #expect(
        terminal.rowText(row: 0, columns: 6) == [.text("a"), .text("猫"), .wideTail, .text(" "), .text("b"), .blank])
}
