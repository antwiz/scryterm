import Testing
import TTYVT

// Focus reporting as a program sees it: it asks with DECSET 1004, and what it
// is told is CSI I and CSI O.

@Test func focusEventsEncodeAsCSIIAndCSIO() throws {
    #expect(try FocusEvent.gained.encoded() == Array("\u{1b}[I".utf8))
    #expect(try FocusEvent.lost.encoded() == Array("\u{1b}[O".utf8))
}

@Test func focusReportingIsOffUntilAProgramAsks() throws {
    let terminal = try Terminal(columns: 40, rows: 6)
    #expect(!terminal.isFocusReportingEnabled)

    terminal.write("\u{1b}[?1004h")
    #expect(terminal.isFocusReportingEnabled)

    terminal.write("\u{1b}[?1004l")
    #expect(!terminal.isFocusReportingEnabled)
}

@Test func aResetTurnsFocusReportingOff() throws {
    // RIS is how a program hands the terminal back clean; what follows it must
    // not receive reports it never asked for.
    let terminal = try Terminal(columns: 40, rows: 6)
    terminal.write("\u{1b}[?1004h")
    terminal.reset()
    #expect(!terminal.isFocusReportingEnabled)
}

@Test func askingForFocusReportsDoesNotAnswerByItself() throws {
    // The terminal does not know where focus is. Reports are the embedder's
    // to send, so a test of them has to go through the view.
    let terminal = try Terminal(columns: 40, rows: 6)
    var replies: [UInt8] = []
    terminal.setWritePTYHandler { replies += $0 }
    terminal.write("\u{1b}[?1004h")
    #expect(replies.isEmpty)
}
