import AppKit
import TTYAttention
import TTYPty
import TTYRender
import TTYSession
import TTYVT
import Testing

@testable import TTYApp

@Test func workIsDueFromTheReturnUntilItStartsOrIsGivenUpOn() {
    var work = ExpectedWork()
    work.typed("npm test", at: 10)
    #expect(!work.isDue(at: 10), "nothing was asked for without a Return")
    work.typed("npm test\r", at: 10)
    #expect(work.isDue(at: 10.1))
    #expect(!work.isDue(at: 10 + ExpectedWork.grace), "a key a program ignored starts nothing")
    work.typed("\r", at: 20)
    work.started()
    #expect(!work.isDue(at: 20.1))
    work.waitingForPrompt = 1
    #expect(work.isDue(at: 99))
}

@MainActor
private func pane(_ script: String = "exec cat") throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
        size: PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight))
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
}

@MainActor
@Test func aCommandIsAtRestOnceItEnds() throws {
    let view = try pane()
    defer { view.session.terminate() }
    #expect(view.restingMood() == .idle)
    view.noteTyped("make\r")
    #expect(view.restingMood() == nil, "typed, and not started yet")
    view.receive([.command(.outputStarted(command: "make"))], visible: true)
    #expect(view.restingMood() == nil)
    view.receive([.command(.finished(exitCode: 2))], visible: true)
    #expect(view.restingMood() == .failed)

    // One so quick that its start and end arrive together.
    view.noteTyped("true\r")
    view.receive([.command(.outputStarted(command: "true")), .command(.finished(exitCode: 0))], visible: true)
    #expect(view.restingMood() == .done)
}

@MainActor
@Test func anAgentIsAtRestWhenItsTurnIsOverOrItAsks() throws {
    let view = try pane()
    defer { view.session.terminate() }
    func report(_ state: TerminalEvent.ProgramStatus.State) {
        view.receive([.programStatus(.init(state: state, app: "claude-code"))], visible: true)
    }
    view.receive([.command(.outputStarted(command: "claude 'fix it'"))], visible: true)
    report(.idle)
    let now = ProcessInfo.processInfo.systemUptime
    #expect(view.restingMood(at: now) == nil, "it has a prompt it is about to begin")
    #expect(view.restingMood(at: now + ExpectedWork.grace + 1) == .idle)
    report(.working)
    #expect(view.restingMood(at: now + 60) == nil)
    report(.blocked)
    #expect(view.restingMood() == .waiting)
    report(.working)
    report(.done)
    #expect(view.restingMood() == .done)
    view.noteTyped("and the tests\r")
    #expect(view.restingMood() == nil, "its last turn is not the one asked about")
    report(.working)
    report(.done)
    #expect(view.restingMood() == .done)
}

@MainActor
@Test func aShellThatReportsNothingIsAtRestWhenNothingRunsInIt() async throws {
    // A job of its own, as an interactive shell gives each command.
    let view = try pane("set -m; sleep 0.5; read line")
    defer { view.session.terminate() }
    for _ in 0..<250 where view.runningProgram == nil { try await Task.sleep(for: .milliseconds(5)) }
    #expect(view.runningProgram == "sleep")
    #expect(view.restingMood() == nil)
    for _ in 0..<250 where view.runningProgram != nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(view.restingMood() == .idle)
}
