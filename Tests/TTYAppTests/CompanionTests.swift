import AppKit
import Foundation
import TTYAttention
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

private let shipped = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("shell-integration")

/// A container whose panes run `configuration`, in a home of their own.
@MainActor
private func makeContainer(_ configuration: PtyProcess.Configuration) throws -> PaneContainerView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let size = PtySize(
        columns: 80, rows: 24, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
        cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    func view() throws -> TerminalView {
        try TerminalView(
            session: try TerminalSession(configuration, size: size), glyphs: glyphs,
            options: TerminalRenderer.Options())
    }
    let container = PaneContainerView(first: try view()) { _ in try view() }
    container.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
    return container
}

@MainActor
private func teardown(_ container: PaneContainerView) {
    for view in container.terminalViews { view.session.terminate() }
}

/// A zsh with Scry's integration, its prompt `$ `, and no one's dotfiles.
private func integratedZsh(home: URL) throws -> PtyProcess.Configuration {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try "PS1='$ '\n".write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
    let configuration = PtyProcess.Configuration(
        executable: "/bin/zsh", arguments: ["-zsh"], environment: ["HOME": home.path])
    return ShellIntegration.apply(to: configuration, resources: shipped, environment: [:])
}

/// Waits without holding the main actor, so the view's main-actor hops run.
@MainActor
private func eventually(upTo timeout: TimeInterval = 5, _ condition: () -> Bool) async throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
@Test func aTabHasOneCompanionAtMost() throws {
    let container = try makeContainer(.init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]))
    defer { teardown(container) }
    let first = try #require(container.focusedView)
    #expect(container.splitCompanion())
    let second = try #require(container.focusedView)
    #expect(second !== first)
    #expect(container.companion === second)
    #expect(second.session.withTerminal { $0.keepsCommands }, "a companion keeps its commands")

    container.makeCompanion(first)
    #expect(container.companion === first)
    #expect(!second.isCompanion)
    #expect(!second.session.withTerminal { $0.keepsCommands }, "and a regular pane does not")

    container.makeCompanion(nil)
    #expect(container.companion == nil)
}

@MainActor
@Test func aCompanionWithoutShellIntegrationSharesNothing() throws {
    let container = try makeContainer(.init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]))
    defer { teardown(container) }
    let view = try #require(container.focusedView)
    #expect(throws: TerminalView.CompanionRefusal.notACompanion) { try view.companionCommands(count: 5) }
    container.makeCompanion(view)
    #expect(throws: TerminalView.CompanionRefusal.noShellIntegration) { try view.companionCommands(count: 5) }
}

@MainActor
@Test func aCompanionSharesTheUsersCommandsAndKeepsTheirSecrets() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let container = try makeContainer(try integratedZsh(home: home))
    defer { teardown(container) }
    let view = try #require(container.focusedView)
    container.makeCompanion(view)
    #expect(try await eventually { view.inputMarks > 0 }, "the shell drew a marked prompt")

    func run(_ line: String) async throws {
        let marks = view.inputMarks
        try view.session.send(line + "\r")
        #expect(try await eventually { view.inputMarks > marks }, "\(line) finished")
    }
    try await run("echo hello")
    try await run("export DEPLOY_HOOK_TOKEN=k9Xq2mZpL7")
    try await run("echo hook is k9Xq2mZpL7")
    try await run(" echo between us")
    try await run("false")

    let shared = try view.companionCommands(count: 10)
    #expect(shared.count == 5)
    #expect(shared[0].command.line == "echo hello")
    #expect(shared[0].command.output == "hello")
    #expect(shared[0].command.exitCode == 0)
    #expect(shared[0].command.directory != nil)

    #expect(shared[1].withheld != nil)
    #expect(shared[1].command.line == "export")

    #expect(shared[2].command.line == "echo hook is [redacted]")
    #expect(shared[2].command.output == "hook is [redacted]")

    #expect(shared[3].withheld != nil, "a leading space keeps a command private")
    #expect(shared[3].command.line == "")
    #expect(shared[3].command.output == nil)

    #expect(shared[4].command.exitCode == 1)
    let failed = try view.companionCommands(count: 5, failedOnly: true)
    #expect(failed.map(\.command.line) == ["false"])
    #expect(view.companionJustRead, "a read lights the mark")
}

@MainActor
@Test func aCompanionPausesWhileAnAgentRunsInIt() throws {
    let container = try makeContainer(.init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]))
    defer { teardown(container) }
    let view = try #require(container.focusedView)
    container.makeCompanion(view)
    // An agent shows itself by its title, as Claude Code's spinner does.
    view.session.withTerminal { $0.write("\u{1b}]0;\u{25D0} Fixing the build\u{07}") }
    view.pollTitle(visible: false)
    #expect(view.agentInCompanion != nil)
    #expect(throws: TerminalView.CompanionRefusal.self) { try view.companionCommands(count: 5) }
    #expect(container.companionMark(for: view)?.paused == true)
    // Nor can a pane running an agent be made one.
    container.makeCompanion(nil)
    #expect(!container.makeCompanion(view))
}

/// Shells put the running command in the title, so the title and program a
/// companion is listed under would tell what its filter withholds.
@MainActor
@Test func aCompanionIsListedWithoutItsTitleOrProgram() async throws {
    let container = try makeContainer(
        .init(
            executable: "/bin/sh",
            arguments: ["/bin/sh", "-c", "printf '\\033]0;deploy --token hunter2\\007'; set -m; sleep 30"]))
    defer { teardown(container) }
    let view = try #require(container.focusedView)
    #expect(try await eventually { view.listing.title != nil && view.listing.program == "sleep" })
    #expect(view.listing.title == "deploy --token hunter2")

    container.makeCompanion(view)
    #expect(view.listing.title == nil)
    #expect(view.listing.program == nil)
}
