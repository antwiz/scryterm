import Foundation
import TTYVT
import Testing

/// A shell's round of OSC 133 marks: prompt, input, the command's output and
/// its end. The line goes in `cmdline_url`, percent-encoded, as our zsh
/// integration sends it.
private func run(_ line: String, printing output: String, exit code: Int32, on terminal: Terminal) {
    let encoded = line.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? line
    terminal.write("\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}\(line)\r\n")
    terminal.write("\u{1b}]133;C;cmdline_url=\(encoded)\u{07}")
    terminal.write(output)
    terminal.write("\u{1b}]133;D;\(code)\u{07}")
}

@Test func commandsAreKeptWithTheirOutputAndStatus() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    terminal.keepCommands(10)
    terminal.write("\u{1b}]7;file://host/tmp/work\u{07}")
    run("ls", printing: "a.txt\r\nb.txt\r\n", exit: 0, on: terminal)
    run("make test", printing: "boom\r\n", exit: 2, on: terminal)

    let commands = terminal.recentCommands()
    #expect(commands.map(\.line) == ["ls", "make test"])
    #expect(commands.map(\.output) == ["a.txt\nb.txt", "boom"])
    #expect(commands.map(\.exitCode) == [0, 2])
    #expect(commands.map(\.serial) == [1, 2])
    #expect(commands.allSatisfy { !$0.isRunning })
    #expect(commands.first?.directory == "file://host/tmp/work")
}

@Test func aRunningCommandHasWhatItPrintedSoFar() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    terminal.keepCommands(10)
    terminal.write(
        "\u{1b}]133;A\u{07}$ \u{1b}]133;B\u{07}npm run dev\r\n\u{1b}]133;C;cmdline_url=npm%20run%20dev\u{07}")
    terminal.write("ready on :3000\r\n")
    let running = try #require(terminal.recentCommands().last)
    #expect(running.isRunning)
    #expect(running.output == "ready on :3000")
}

@Test func outputFollowsItsTextIntoTheScrollback() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.keepCommands(10)
    run("seq", printing: (1...12).map(String.init).joined(separator: "\r\n") + "\r\n", exit: 0, on: terminal)
    run("true", printing: "", exit: 0, on: terminal)

    let commands = terminal.recentCommands()
    #expect(commands.first?.output == (1...12).map(String.init).joined(separator: "\n"))
    #expect(commands.last?.output == "")
}

@Test func longOutputKeepsItsEnd() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    terminal.keepCommands(10)
    run("seq", printing: (1...50).map(String.init).joined(separator: "\r\n") + "\r\n", exit: 0, on: terminal)

    let command = try #require(terminal.recentCommands(rowLimit: 5).first)
    #expect(command.outputTruncated)
    #expect(command.output == (46...50).map(String.init).joined(separator: "\n"))
}

@Test func onlyTheLimitIsKeptAndNothingBeforeItWasAsked() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    run("before", printing: "x\r\n", exit: 0, on: terminal)
    terminal.keepCommands(2)
    for name in ["one", "two", "three"] { run(name, printing: "\(name)\r\n", exit: 0, on: terminal) }
    #expect(terminal.recentCommands().map(\.line) == ["two", "three"])

    terminal.keepCommands(0)
    #expect(terminal.recentCommands().isEmpty)
    #expect(!terminal.keepsCommands)
}

@Test func keptCommandsAndEventsShareTheCallback() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    final class Box: @unchecked Sendable { var steps: [TerminalEvent] = [] }
    let box = Box()
    terminal.setEventHandler { box.steps.append($0) }
    terminal.keepCommands(5)
    run("ls", printing: "a\r\n", exit: 0, on: terminal)
    #expect(box.steps.contains(.command(.finished(exitCode: 0))))
    #expect(terminal.recentCommands().count == 1)

    // Letting go of the events keeps the commands.
    terminal.setEventHandler(nil)
    run("pwd", printing: "/\r\n", exit: 0, on: terminal)
    #expect(terminal.recentCommands().map(\.line) == ["ls", "pwd"])
}

@Test func aClearedScreenLosesTheOutputButNotTheCommand() throws {
    let terminal = try Terminal(columns: 40, rows: 6)
    terminal.keepCommands(5)
    run("cat secrets", printing: "hello\r\n", exit: 0, on: terminal)
    // `clear` on macOS: home, erase the screen and the scrollback.
    terminal.write("\u{1b}[H\u{1b}[2J\u{1b}[3J")
    let command = try #require(terminal.recentCommands().first)
    #expect(command.line == "cat secrets")
    #expect(command.output == nil || command.output == "")
}

@Test func onlyTheOutputAskedForIsRead() throws {
    let terminal = try Terminal(columns: 40, rows: 10)
    terminal.keepCommands(10)
    run("one", printing: "1\r\n", exit: 0, on: terminal)
    run("two", printing: "2\r\n", exit: 0, on: terminal)
    let commands = terminal.recentCommands(outputOf: { $0 == 2 })
    #expect(commands.map(\.output) == [nil, "2"])
}
