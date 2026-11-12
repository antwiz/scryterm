import Testing

@testable import TTYVT

private func searched(_ text: String, for needle: String, columns: Int = 20, rows: Int = 4) throws
    -> (Terminal, TerminalSearch)
{
    let terminal = try Terminal(columns: columns, rows: rows)
    terminal.write(text)
    let search = try TerminalSearch(terminal)
    search.needle = needle
    while !search.advance() {}
    return (terminal, search)
}

@Test func matchesAreCountedAcrossScrollback() throws {
    // Twelve lines into four rows: most of them are history by now.
    let lines = (1...12).map { $0 % 3 == 0 ? "found \($0)" : "line \($0)" }.joined(separator: "\r\n")
    let (_, search) = try searched(lines, for: "found")
    #expect(search.matchCount == 4)
}

@Test func asciiLettersIgnoreCase() throws {
    let (_, search) = try searched("Error\r\nerror\r\nERROR", for: "error")
    #expect(search.matchCount == 3)
}

@Test func visibleMatchesAreHighlightedByRowAndColumn() throws {
    let (_, search) = try searched("ab cat\r\ncat cat", for: "cat")
    let highlights = search.visibleHighlights(rows: 4, columns: 20)
    #expect(Set(highlights.map { "\($0.row):\($0.columns)" }) == ["0:3...5", "1:0...2", "1:4...6"])
    #expect(highlights.count == 3)
    #expect(!highlights.contains { $0.isSelected }, "nothing is selected until Find Next")
}

@Test func findNextSelectsTheNewestMatchFirst() throws {
    let (_, search) = try searched("cat one\r\ncat two", for: "cat")
    search.selectNext()
    #expect(search.selectedIndex == 0)
    let selected = search.visibleHighlights(rows: 4, columns: 20).filter(\.isSelected)
    #expect(selected.map(\.row) == [1], "the newest is the lowest on screen")
    search.selectNext()
    #expect(search.selectedIndex == 1)
}

@Test func aMatchThatWrapsIsHighlightedOnBothRows() throws {
    // "needle" split by the right margin at column 10.
    let (_, search) = try searched("xxxxxxxneedle", for: "needle", columns: 10)
    let highlights = search.visibleHighlights(rows: 4, columns: 10)
    #expect(highlights.count == 2)
    #expect(highlights.contains(TerminalSearch.Highlight(row: 0, columns: 7...9, isSelected: false)))
    #expect(highlights.contains(TerminalSearch.Highlight(row: 1, columns: 0...2, isSelected: false)))
}

@Test func clearingTheNeedleClearsTheMatches() throws {
    let (_, search) = try searched("cat", for: "cat")
    search.needle = nil
    search.advance()
    #expect(search.matchCount == 0)
    #expect(search.visibleHighlights(rows: 4, columns: 20).isEmpty)
}
