import TTYVT
import Testing

/// Three commands of ten lines each under a four-row screen, marked as the
/// shell integration marks them.
private func history(marked: Bool = true) throws -> Terminal {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.setScrollbackLimit(bytes: 1 << 20)
    func mark(_ step: String) -> String { marked ? "\u{1b}]133;\(step)\u{07}" : "" }
    for name in ["one", "two", "three"] {
        terminal.write("\(mark("A"))$ \(mark("B"))\(name)\r\n\(mark("C"))")
        for line in 1...10 { terminal.write("\(name) \(line)\r\n") }
        terminal.write(mark("D;0"))
    }
    terminal.write("\(mark("A"))$ \(mark("B"))")
    return terminal
}

private func top(_ terminal: Terminal) -> String {
    terminal.rowText(row: 0, columns: 20).map { cell in
        if case .text(let text) = cell { text } else { " " }
    }.joined().split(separator: " ").joined(separator: " ")
}

@Test func thePreviousPromptGoesToTheTopOfTheViewport() throws {
    let terminal = try history()
    for expected in ["$ three", "$ two", "$ one", "$ one"] {
        terminal.scrollViewport(.prompt(-1))
        #expect(top(terminal) == expected)
    }
}

@Test func theNextPromptComesBackDownToTheBottom() throws {
    let terminal = try history()
    let bottom = top(terminal)
    terminal.scrollViewport(.prompt(-3))
    #expect(top(terminal) == "$ one")
    terminal.scrollViewport(.prompt(1))
    #expect(top(terminal) == "$ two")
    terminal.scrollViewport(.prompt(1))
    #expect(top(terminal) == "$ three")
    terminal.scrollViewport(.prompt(1))
    #expect(top(terminal) == bottom, "the prompt being typed at is on the last screen")
}

@Test func withNoPromptsMarkedNothingMoves() throws {
    let terminal = try history(marked: false)
    terminal.scrollViewport(.delta(-12))
    let before = top(terminal)
    terminal.scrollViewport(.prompt(-1))
    #expect(top(terminal) == before)
    terminal.scrollViewport(.prompt(1))
    #expect(top(terminal) == before)
}
