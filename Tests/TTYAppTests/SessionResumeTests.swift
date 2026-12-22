import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
}

@MainActor
private func pane(arguments: [String]) throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: arguments, workingDirectory: "/private/tmp"),
        size: PtySize(
            columns: 60, rows: 6,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
}

@MainActor
private func pane(_ script: String) throws -> TerminalView { try pane(arguments: ["/bin/sh", "-c", script]) }

@MainActor
private func window(_ view: TerminalView) -> TerminalWindow {
    TerminalWindow(title: "t", tree: .leaf(view), focusing: 0) { _ in try pane("sleep 30") }
}

@MainActor
private func shutDown(_ window: TerminalWindow) {
    window.host.confirmClose = nil
    for panes in window.host.allPanes {
        panes.onEmpty = nil
        for leaf in panes.tree.leaves { panes.view(for: leaf)?.session.terminate() }
    }
    window.window.orderOut(nil)
}

@MainActor
private func screen(_ view: TerminalView) -> String {
    view.session.withTerminal { (try? $0.text()) ?? "" }
}

@MainActor
private func wait(until condition: () -> Bool) async {
    for _ in 0..<250 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
}

// MARK: - Finding the conversation

/// A process that calls itself `claude`, and a home folder to describe it in.
private struct FakeClaude {
    let process: PtyProcess
    let home = temporaryFolder()
    let session = UUID()

    init(named name: String = "claude") throws {
        process = try PtyProcess(
            .init(executable: "/bin/sleep", arguments: [name, "30"]),
            size: PtySize(columns: 20, rows: 4, cellWidthPx: 8, cellHeightPx: 16),
            onOutput: { _ in }, onExit: { _ in })
    }

    func record(startedAt: Date = Date(), kind: String = "interactive") throws {
        let folder = home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fields: [String: Any] = [
            "sessionId": session.uuidString.lowercased(), "cwd": "/Users/me/my.app", "kind": kind,
            "startedAt": Int(startedAt.timeIntervalSince1970 * 1000),
        ]
        try JSONSerialization.data(withJSONObject: fields)
            .write(to: folder.appendingPathComponent("\(process.pid).json"))
    }

    func transcript(in folder: String = "-Users-me-my-app") throws {
        let folder = home.appendingPathComponent(".claude/projects/\(folder)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: folder.appendingPathComponent(session.uuidString.lowercased() + ".jsonl"))
    }

    func found(isAgent: Bool = true) -> AgentConversation? {
        AgentConversation.running(as: process.pid, isAgent: isAgent, home: home)
    }

    func end() {
        process.terminate()
        try? FileManager.default.removeItem(at: home)
    }
}

@Test func claudesConversationIsReadFromItsRecord() throws {
    let claude = try FakeClaude()
    defer { claude.end() }
    try claude.record()
    #expect(claude.found() == nil, "nothing said yet is nothing to resume")
    try claude.transcript()
    let found = try #require(claude.found())
    #expect(found == AgentConversation(agent: .claude, id: claude.session, directory: "/Users/me/my.app"))
    #expect(found.command == "claude --resume \(claude.session.uuidString.lowercased())")
}

@Test func aConversationThatMovedFolderIsStillFound() throws {
    let claude = try FakeClaude()
    defer { claude.end() }
    try claude.record()
    try claude.transcript(in: "-somewhere-else")
    #expect(claude.found()?.id == claude.session)
}

@Test func aRecordLeftByAnEarlierProcessIsNotThisOnes() throws {
    let claude = try FakeClaude()
    defer { claude.end() }
    try claude.record(startedAt: Date(timeIntervalSinceNow: -3600))
    try claude.transcript()
    #expect(claude.found() == AgentConversation(agent: .claude, id: nil), "the list, never another's conversation")
}

@Test func aRunNobodyIsInIsNotAConversation() throws {
    let claude = try FakeClaude()
    defer { claude.end() }
    try claude.record(kind: "print")
    try claude.transcript()
    #expect(claude.found(isAgent: false) == nil)
}

@Test func anAgentWithNoRecordOpensItsOwnList() throws {
    let pi = try FakeClaude(named: "pi")
    defer { pi.end() }
    #expect(pi.found()?.command == "pi --resume")
    #expect(pi.found(isAgent: false) == nil, "`pi --version` is not a conversation")
    let other = try FakeClaude(named: "vim")
    defer { other.end() }
    #expect(other.found() == nil)
}

@Test func anAgentIsKnownByItsProgramOrItsScripts() {
    typealias Agent = AgentConversation.Agent
    #expect(Agent(commandLine: ["/opt/homebrew/bin/claude", "--model", "opus"]) == .claude)
    #expect(Agent(commandLine: ["node", "/usr/local/bin/codex"]) == .codex)
    #expect(Agent(commandLine: ["vim", "claude"]) == nil)
    #expect(Agent(commandLine: []) == nil)
}

// MARK: - In the archive

@Test func aPanesConversationIsSavedAsNamesNotACommand() throws {
    let conversation = AgentConversation(agent: .claude, id: UUID())
    let saved = SessionArchive.Pane(directory: "/tmp", history: nil, conversation: conversation)
    let data = try JSONEncoder().encode(saved)
    #expect(!String(decoding: data, as: UTF8.self).contains("--resume"))
    #expect(try JSONDecoder().decode(SessionArchive.Pane.self, from: data).conversation == conversation)
}

@Test func anArchiveSurvivesAnAgentOrAnIdItDoesNotKnow() throws {
    func read(_ json: String) throws -> SessionArchive.Pane {
        try JSONDecoder().decode(SessionArchive.Pane.self, from: Data(json.utf8))
    }
    #expect(try read(#"{"directory":"/tmp"}"#).conversation == nil, "one saved before there were any")
    #expect(try read(#"{"agent":"someday"}"#).conversation == nil)
    let edited = try read(#"{"agent":"claude","agentSession":"x; rm -rf ~"}"#).conversation
    #expect(edited?.command == "claude --resume", "only an id ever reaches the command")
}

// MARK: - At the prompt

@MainActor
@Test func aResumeCommandWaitsForReturn() async throws {
    let view = try pane("printf 'ready$ '; read line; echo \"ran:$line\"; sleep 30")
    defer { view.session.terminate() }
    let conversation = AgentConversation(agent: .pi, id: nil)
    view.offer(conversation, mode: .type)
    await wait { screen(view).contains("pi --resume") }
    try await Task.sleep(for: .milliseconds(200))
    #expect(screen(view).contains("ready$ pi --resume"))
    #expect(!screen(view).contains("ran:"))
    #expect(view.conversation == conversation, "quitting again before Return keeps it")
    view.userInputCount += 1
    #expect(view.conversation == nil, "the user has decided")
}

@MainActor
@Test func aResumeCommandRunsWhenAskedTo() async throws {
    let view = try pane("printf 'ready$ '; read line; echo \"ran:$line\"; sleep 30")
    defer { view.session.terminate() }
    view.offer(AgentConversation(agent: .pi, id: nil), mode: .run)
    await wait { screen(view).contains("ran:") }
    #expect(screen(view).contains("ran:pi --resume"))
}

@MainActor
@Test func aResumeCommandStaysOutOfALineBeingTyped() async throws {
    let view = try pane("printf 'ready$ '; read line; sleep 30")
    defer { view.session.terminate() }
    view.offer(AgentConversation(agent: .pi, id: nil), mode: .run)
    view.userInputCount += 1
    try await Task.sleep(for: .seconds(1))
    #expect(screen(view).contains("ready$"))
    #expect(!screen(view).contains("pi"))
}

@MainActor
@Test func nothingIsOfferedWhenResumingIsOff() throws {
    let view = try pane("sleep 30")
    defer { view.session.terminate() }
    view.offer(AgentConversation(agent: .pi, id: nil), mode: .off)
    #expect(view.conversation == nil)
}

/// zsh, because its job control gives each command a process group of its
/// own, as in a real pane.
@MainActor
@Test func aPaneComesBackWhereItsAgentWasStarted() async throws {
    let view = try pane(arguments: ["/bin/sh", "-c", "exec /bin/zsh -fi"])
    defer { view.session.terminate() }
    // What shell integration reports at a prompt, and so before the `cd`.
    try view.session.send(
        "printf '\\e]7;file:///private/tmp\\e\\\\'; cd /usr/share && (exec -a pi sleep 30)\n")
    await wait { view.session.process.foregroundCommandLine?.first == "pi" }
    #expect(view.currentDirectory == "/private/tmp", "the shell has not said otherwise yet")
    let agent = AgentConversation(agent: .pi, id: nil)
    #expect(view.restoredDirectory(resuming: agent) == "/usr/share")
    #expect(view.restoredDirectory(resuming: nil) == "/private/tmp")
}

// MARK: - Saving while it runs

private func inode(_ url: URL) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? Int
}

@MainActor
@Test func theSessionIsSavedAsItRunsAndOnlyWhatChanged() async throws {
    let view = try pane("echo first; read a; echo second; read b; sleep 30")
    let window = window(view)
    let store = SessionStore(folder: temporaryFolder().appendingPathComponent("session"))
    defer {
        shutDown(window)
        try? FileManager.default.removeItem(at: store.folder.deletingLastPathComponent())
    }
    await wait { screen(view).contains("first") }
    let saver = SessionSaver(store: store)
    let start = Date()
    func history() -> String {
        String(decoding: store.history(named: view.historyName) ?? [], as: UTF8.self)
    }

    saver.save([window], keepingHistory: true, now: start)
    saver.wait()
    let archive = try #require(store.load())
    #expect(archive.finished == false && archive.saved == start)
    #expect(archive.windows[0].tabs[0].panes.leaves[0].directory == "/private/tmp")
    #expect(history().contains("first"))

    let folder = inode(store.folder)
    saver.save([window], keepingHistory: true, now: start + 100)
    saver.wait()
    #expect(inode(store.folder) == folder, "nothing changed, nothing written")

    try view.session.send("\n")
    await wait { screen(view).contains("second") }
    saver.save([window], keepingHistory: true, now: start + 15)
    saver.wait()
    #expect(!history().contains("second"), "a pane that prints all day is not written every time")

    // A layout change goes in at once, and carries the history over as it is.
    let file = inode(store.folder.appendingPathComponent(view.historyName))
    window.splitRight()
    saver.save([window], keepingHistory: true, now: start + 30)
    saver.wait()
    #expect(store.load()?.windows[0].tabs[0].panes.leaves.count == 2)
    #expect(inode(store.folder.appendingPathComponent(view.historyName)) == file, "linked, not written again")

    saver.save([window], keepingHistory: true, now: start + 75)
    saver.wait()
    #expect(history().contains("second"))

    saver.finish([window], keepingHistory: true, now: start + 80)
    #expect(store.load()?.finished == true)
    #expect(history().contains("second"))

    saver.save([window], keepingHistory: false, now: start + 90)
    saver.clear()
    #expect(store.load() == nil, "a save under way does not bring a forgotten session back")
}

@MainActor
@Test func aPaneUnderAFullScreenProgramKeepsWhatWasSaved() async throws {
    let view = try pane("echo shell output; read a; printf '\\033[?1049hEDITOR'; sleep 30")
    let window = window(view)
    let store = SessionStore(folder: temporaryFolder().appendingPathComponent("session"))
    defer {
        shutDown(window)
        try? FileManager.default.removeItem(at: store.folder.deletingLastPathComponent())
    }
    await wait { screen(view).contains("shell output") }
    let saver = SessionSaver(store: store)
    let start = Date()
    saver.save([window], keepingHistory: true, now: start)
    try view.session.send("\n")
    await wait { screen(view).contains("EDITOR") }
    window.splitRight()
    for later in [100.0, 200] { saver.save([window], keepingHistory: true, now: start + later) }
    saver.wait()
    let history = String(decoding: store.history(named: view.historyName) ?? [], as: UTF8.self)
    #expect(history.contains("shell output") && !history.contains("EDITOR"))
}

@Test func aSessionThatKeepsStoppingTheAppIsSetAside() throws {
    let store = SessionStore(folder: temporaryFolder().appendingPathComponent("session"))
    defer { try? FileManager.default.removeItem(at: store.folder.deletingLastPathComponent()) }
    #expect(store.beginRestoring(), "nothing saved, nothing to be wary of")
    let archive = SessionArchive(windows: [])

    try store.save(archive, histories: [:])
    #expect(store.beginRestoring())
    try store.save(archive, histories: [:])
    #expect(store.beginRestoring() && store.beginRestoring(), "a save in between starts the count again")
    #expect(store.load() == archive)
    #expect(!store.beginRestoring())
    #expect(store.load() == nil)
    #expect(SessionStore(folder: store.setAsideFolder).load() == archive, "kept, not deleted")
    #expect(store.beginRestoring())
}

@Test func aSessionTheAppDidNotFinishSaysItWasRecovered() {
    #expect(String(decoding: SessionArchive.restoredMarker(), as: UTF8.self).contains("restored from"))
    #expect(
        String(decoding: SessionArchive.restoredMarker(finished: false), as: UTF8.self).contains("recovered from"))
}
