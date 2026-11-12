import TTYVT
import Testing

/// Feeds `input` through a terminal and returns the events it raised.
private func events(_ input: String) throws -> [TerminalEvent] {
    let terminal = try Terminal(columns: 40, rows: 6)
    var seen: [TerminalEvent] = []
    terminal.setEventHandler { seen.append($0) }
    terminal.write(input)
    return seen
}

@Test func aBellIsAnEvent() throws {
    #expect(try events("ring\u{07}") == [.bell])
}

@Test func notificationsArriveFromBothProtocols() throws {
    #expect(
        try events("\u{1b}]9;build finished\u{07}")
            == [.notification(title: "", body: "build finished")])
    #expect(
        try events("\u{1b}]777;notify;Tests;all green\u{07}")
            == [.notification(title: "Tests", body: "all green")])
}

@Test func progressReportsCarryTheirPercentage() throws {
    #expect(try events("\u{1b}]9;4;1;42\u{07}") == [.progress(.value(42))])
    #expect(try events("\u{1b}]9;4;3\u{07}") == [.progress(.indeterminate)])
    #expect(try events("\u{1b}]9;4;0\u{07}") == [.progress(.removed)])
}

@Test func programStatusIsDecoded() throws {
    // The example from the protocol's own documentation: msg is base64.
    let raised = try events(
        "\u{1b}]7501;state=blocked:kind=permission:app=terraform:msg=QXBwbHk/\u{1b}\\"
    )
    #expect(
        raised == [
            .programStatus(
                .init(
                    state: .blocked, need: .permission, app: "terraform", message: "Apply?"
                ))
        ])
}

@Test func shellCommandsReportTheirStepsAndExitCode() throws {
    let raised = try events(
        "\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}make\r\n\u{1b}]133;C\u{07}boom\r\n\u{1b}]133;D;2\u{07}"
    )
    #expect(raised.contains(.command(.promptStarted)))
    #expect(raised.contains(.command(.inputStarted)))
    #expect(raised.contains(.command(.finished(exitCode: 2))))
}

@Test func plainOutputRaisesNothing() throws {
    #expect(try events("just text\r\nand \u{1b}[1mbold\u{1b}[0m").isEmpty)
}

@Test func removingTheHandlerSilencesEvents() throws {
    let terminal = try Terminal(columns: 40, rows: 6)
    var count = 0
    terminal.setEventHandler { _ in count += 1 }
    terminal.write("\u{07}")
    terminal.setEventHandler(nil)
    terminal.write("\u{07}")
    #expect(count == 1)
}

@Test func theWriteHandlerStillWorksBesideTheEventHandler() throws {
    // One userdata pointer serves both; setting one must not break the other.
    let terminal = try Terminal(columns: 40, rows: 6)
    var replies: [[UInt8]] = []
    var bells = 0
    terminal.setWritePTYHandler { replies.append($0) }
    terminal.setEventHandler { if $0 == .bell { bells += 1 } }
    terminal.write("\u{1b}[6n\u{07}")  // cursor position query, then a bell
    #expect(!replies.isEmpty)
    #expect(bells == 1)
}

@Test func theCursorPositionIsReadFromTheTerminal() throws {
    let terminal = try Terminal(columns: 40, rows: 6)
    terminal.write("\u{1b}[3;6H")
    #expect(terminal.cursorPosition == (column: 5, row: 2))
}
