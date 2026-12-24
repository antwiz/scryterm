import AppKit
import Foundation
import TTYApp
import TTYControl
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import scry

/// The app without its launch: no window on screen, no socket, and a config
/// file of its own, so nothing of the user's is read or written.
@MainActor
private final class App {
    let delegate: AppDelegate
    private let folder: URL
    private var views: [TerminalView] = []

    init(_ config: String = "") throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("scry-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("config")
        try config.write(to: file, atomically: true, encoding: .utf8)
        delegate = AppDelegate(options: try parseOptions(["--config", file.path]))
    }

    /// A pane in a window of its own, running `cat`, so what is typed into
    /// it shows.
    func open(_ id: String) throws -> TerminalView {
        let view = try pane(id)
        let window = TerminalWindow(title: id, tree: .leaf(view), focusing: 0) { [unowned self] _ in
            try self.pane("\(id)-next")
        }
        delegate.windows.append(window)
        return view
    }

    private func pane(_ id: String) throws -> TerminalView {
        let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
        let session = try TerminalSession(
            .init(executable: "/bin/cat", arguments: ["/bin/cat"]),
            size: PtySize(
                columns: 40, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                cellHeightPx: glyphs.glyphs.metrics.cellHeight))
        let view = try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
        view.controlID = id
        views.append(view)
        return view
    }

    func close() {
        for view in views { view.session.terminate() }
        delegate.windows.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
@Test func onlyAProgramInAPaneIsAnswered() throws {
    let app = try App()
    defer { app.close() }
    let view = try app.open("1")
    // This process started the pane; it is not in it.
    let refused = app.delegate.answer(ControlRequest(.list), from: getpid())
    #expect(!refused.ok)
    #expect(refused.panes == nil, "and is told nothing")
    var typed = ControlRequest(.send, pane: "1")
    typed.text = "whoami\r"
    #expect(!app.delegate.answer(typed, from: getpid()).ok)

    let answered = app.delegate.answer(ControlRequest(.list), from: view.session.process.pid)
    #expect(answered.panes?.map(\.id) == ["1"])
}

@MainActor
@Test func theControlSettingDecidesWhoIsAnswered() throws {
    let open = try App("control = all")
    defer { open.close() }
    #expect(open.delegate.answer(ControlRequest(.list), from: getpid()).ok)

    let shut = try App("control = off")
    defer { shut.close() }
    let view = try shut.open("1")
    #expect(!shut.delegate.answer(ControlRequest(.list), from: view.session.process.pid).ok)
}

@MainActor
@Test func whatIsSentReachesThePaneNamedAndNoOther() throws {
    let app = try App()
    defer { app.close() }
    let first = try app.open("1")
    let second = try app.open("2")
    var request = ControlRequest(.send, pane: "2")
    request.text = "hello"
    #expect(app.delegate.answer(request, from: first.session.process.pid).pane == "2")

    func text(_ id: String) -> String {
        app.delegate.answer(ControlRequest(.read, pane: id), from: first.session.process.pid).text ?? ""
    }
    let deadline = Date().addingTimeInterval(5)
    while !text("2").contains("hello"), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    #expect(text("2") == "hello")
    #expect(text("1") == "")
    #expect(!second.isCompanion)

    let missing = app.delegate.answer(ControlRequest(.read, pane: "9"), from: first.session.process.pid)
    #expect(missing.error == "no pane 9")
}

@MainActor
@Test func aCompanionIsNotTypedIntoReadOrClosedByAProgram() throws {
    let app = try App()
    defer { app.close() }
    // Beside the agent, as one is, and so that a companion wrongly closed
    // is a failure here rather than the last pane, which ends the app.
    let agent = try app.open("1")
    let panes = try #require(app.delegate.windows.last?.host.activePanes)
    #expect(panes.splitFocused(axis: .horizontal))
    let companion = try #require(panes.focusedView)
    companion.controlID = "2"
    panes.makeCompanion(companion)
    #expect(companion.isCompanion)

    for command in [ControlRequest.Command.send, .read, .close] {
        var request = ControlRequest(command, pane: "2")
        request.text = "whoami"
        let answer = app.delegate.answer(request, from: agent.session.process.pid)
        #expect(!answer.ok, "\(command)")
        #expect(answer.text == nil)
        #expect(answer.error?.contains("is a companion") == true)
    }
    #expect(panes.paneCount == 2, "still there")
}

@MainActor
@Test func aSplitForAProgramIsItsOwnAndLeavesFocusWhereItWas() throws {
    let app = try App()
    defer { app.close() }
    let view = try app.open("1")
    let answer = app.delegate.answer(ControlRequest(.split, pane: "1"), from: view.session.process.pid)
    #expect(answer.pane == "1-next")
    let panes = try #require(app.delegate.windows.first?.host.activePanes)
    #expect(panes.paneCount == 2)
    #expect(panes.focusedView === view, "the keyboard stays with the user")
    let created = try #require(panes.tree.leaves.compactMap { panes.view(for: $0) }.first { $0 !== view })
    #expect(created.openedBy === view)
}

@MainActor
@Test func aWaitSaysHowThePaneCameToRest() async throws {
    let app = try App()
    defer { app.close() }
    let asking = try app.open("1").session.process.pid
    _ = try app.open("2")
    func mood(_ id: String) -> String? { app.delegate.answer(ControlRequest(.wait, pane: id), from: asking).mood }
    #expect(mood("2") == "idle")

    var typed = ControlRequest(.send, pane: "2")
    typed.text = "make\r"
    #expect(app.delegate.answer(typed, from: asking).ok)
    #expect(mood("2") == "working", "what was just asked for has not started")
    #expect(mood("1") == "idle", "and the other pane was asked for nothing")

    let answer = await ControlRequest(.wait, pane: "2").answered(checkingEvery: .milliseconds(50)) {
        await app.delegate.answer(ControlRequest(.wait, pane: "2"), from: asking)
    }
    #expect(answer.mood == "idle", "cat reports no command, so it is given up on")
    #expect(app.delegate.answer(ControlRequest(.wait, pane: "9"), from: asking).error == "no pane 9")
}
