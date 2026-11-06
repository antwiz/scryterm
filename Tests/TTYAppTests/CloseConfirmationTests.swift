import AppKit
import Testing
import TTYPty
import TTYRender
import TTYSession
@testable import TTYApp

@Test func nothingRunningMeansNothingToAsk() {
    #expect(CloseConfirmation.Prompt(closing: .pane, programs: []) == nil)
}

@Test func thePromptNamesWhatWouldStop() throws {
    let one = try #require(CloseConfirmation.Prompt(closing: .pane, programs: ["vim"]))
    #expect(one.title == "Close this pane?")
    #expect(one.detail == "vim is still running in it. Closing will stop it.")
    #expect(one.confirm == "Close")

    let three = try #require(CloseConfirmation.Prompt(closing: .window, programs: ["vim", "cargo", "ssh"]))
    #expect(three.detail == "vim and 2 others are still running in it. Closing will stop them.")

    let quit = try #require(CloseConfirmation.Prompt(closing: .app, programs: ["vim", "ssh"]))
    #expect(quit.title == "Quit ttyerminal?")
    #expect(quit.detail == "vim and 1 other are still running. Closing will stop them.")
    #expect(quit.confirm == "Quit")
}

/// A pane running `script` under /bin/sh.
@MainActor
private func pane(_ script: String) throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
        size: PtySize(columns: 30, rows: 6,
                      cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                      cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
}

@MainActor
@Test func aPaneKnowsWhenAProgramIsRunningInIt() async throws {
    let idle = try pane("read line")
    let busy = try pane("set -m; sleep 5")
    defer {
        idle.session.terminate()
        busy.session.terminate()
    }
    let panes = PaneContainerView(first: busy) { _ in try pane("read line") }
    for _ in 0..<100 where busy.runningProgram == nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(busy.runningProgram == "sleep")
    #expect(idle.runningProgram == nil)
    #expect(panes.runningPrograms == ["sleep"])
}
