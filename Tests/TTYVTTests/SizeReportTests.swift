import TTYVT
import Testing

// What a program learns about the terminal's size in-band, asked the way
// programs ask. libghostty-vt encodes the replies; the terminal supplies the
// geometry through its size callback.

private let csi = "\u{1b}["

/// A terminal that knows its cells, and everything it replied while `body` ran.
private func replies(
    cellWidthPx: Int = 9, cellHeightPx: Int = 18, _ body: (Terminal) throws -> Void
) throws -> String {
    let terminal = try Terminal(columns: 80, rows: 24, cellWidthPx: cellWidthPx, cellHeightPx: cellHeightPx)
    var replies: [UInt8] = []
    terminal.setWritePTYHandler { replies += $0 }
    try body(terminal)
    return String(decoding: replies, as: UTF8.self)
}

@Test func theSizeInCellsIsAnswered() throws {
    #expect(try replies { $0.write("\(csi)18t") } == "\(csi)8;24;80t")
}

@Test func theSizeInPixelsIsTheGridTimesTheCell() throws {
    #expect(try replies { $0.write("\(csi)14t") } == "\(csi)4;432;720t")
    #expect(try replies { $0.write("\(csi)16t") } == "\(csi)6;18;9t")
}

@Test func enablingInBandReportsSendsOneAtOnce() throws {
    #expect(try replies { $0.write("\(csi)?2048h") } == "\(csi)48;24;80;432;720t")
}

@Test func aResizeReportsTheNewSizeToAProgramThatAsked() throws {
    let said = try replies { terminal in
        terminal.write("\(csi)?2048h")
        try terminal.resize(columns: 100, rows: 30, cellWidthPx: 10, cellHeightPx: 20)
        terminal.write("\(csi)18t")
    }
    #expect(said.hasSuffix("\(csi)48;30;100;600;1000t\(csi)8;30;100t"))
}

@Test func aTerminalThatDoesNotKnowItsCellsStaysSilent() throws {
    // Zero-pixel cells would be a lie a program could divide by.
    #expect(try replies(cellWidthPx: 0, cellHeightPx: 0) { $0.write("\(csi)18t") }.isEmpty)
}
