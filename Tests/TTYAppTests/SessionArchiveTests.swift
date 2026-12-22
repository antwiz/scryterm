import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing

@testable import TTYApp

@MainActor
private func pane(in directory: String = "/private/tmp", script: String = "sleep 30") throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script], workingDirectory: directory),
        size: PtySize(
            columns: 30, rows: 6,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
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

private func temporaryFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
}

@MainActor
@Test func aSplitStartsWhereThePaneItSplitIs() throws {
    var asked: [String?] = []
    let first = try pane(in: "/private/tmp")
    let panes = PaneContainerView(first: first) { directory in
        asked.append(directory)
        return try pane()
    }
    defer { for leaf in panes.tree.leaves { panes.view(for: leaf)?.session.terminate() } }
    panes.splitFocused(axis: .horizontal)
    #expect(asked == ["/private/tmp"])
}

@MainActor
@Test func aContainerBuiltFromATreeGivesTheSameArrangementBack() throws {
    let a = try pane()
    let b = try pane()
    let c = try pane()
    let tree = SplitTree<TerminalView>.leaf(a)
        .splitting(a, with: b, axis: .horizontal, ratio: 0.4)!
        .splitting(b, with: c, axis: .vertical)!
    let panes = PaneContainerView(tree: tree, focusing: 2) { _ in try pane() }
    defer { for view in [a, b, c] { view.session.terminate() } }
    #expect(panes.paneCount == 3)
    #expect(panes.focusedView === c)
    let arrangement = try #require(panes.arrangement)
    #expect(arrangement.tree == tree)
    #expect(arrangement.focused == 2)
}

@MainActor
@Test func windowsBecomeAnArchiveOfTabsSplitsAndDirectories() throws {
    let first = try pane(in: "/private/tmp")
    let window = TerminalWindow(title: "t", tree: .leaf(first), focusing: 0) { directory in
        try pane(in: directory ?? "/")
    }
    defer { shutDown(window) }
    window.splitRight()
    window.host.addTab(tree: .leaf(try pane(in: "/usr")), focusing: 0, select: false)

    let archive = SessionArchive([window]) { _ in "kept" }
    let saved = try #require(archive.windows.first)
    #expect(saved.tabs.count == 2)
    #expect(saved.activeTab == 0)
    #expect(
        saved.tabs[0].panes.leaves.map(\.directory) == ["/private/tmp", "/private/tmp"],
        "the split started where its pane was")
    #expect(saved.tabs[0].focused == 1, "the new split took focus")
    #expect(saved.tabs[1].panes.leaves.map(\.directory) == ["/usr"])
    #expect(saved.tabs[0].panes.leaves.allSatisfy { $0.history == "kept" })
    #expect(saved.frame == window.window.frame)
}

@MainActor
@Test func aPanesHistoryIsItsScrollbackAndComesBackAboveTheNewProgram() throws {
    let old = try pane(script: "printf 'earlier output\\n'; sleep 30")
    defer { old.session.terminate() }
    var history: [UInt8]?
    for _ in 0..<100 where history.map({ !String(decoding: $0, as: UTF8.self).contains("earlier") }) ?? true {
        Thread.sleep(forTimeInterval: 0.02)
        history = SessionArchive.history(of: old.session)
    }
    let saved = try #require(history)

    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "printf 'new prompt'; sleep 30"]),
        size: PtySize(
            columns: 30, rows: 6,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight),
        history: saved + SessionArchive.restoredMarker()
    )
    defer { session.terminate() }
    var text = ""
    for _ in 0..<100 where !text.contains("new prompt") {
        Thread.sleep(forTimeInterval: 0.02)
        text = session.withTerminal { String(decoding: (try? $0.primaryScreenHistory()) ?? [], as: UTF8.self) }
    }
    let earlier = try #require(text.range(of: "earlier output"))
    let marker = try #require(text.range(of: "restored from"))
    let prompt = try #require(text.range(of: "new prompt"))
    #expect(earlier.upperBound < marker.lowerBound && marker.upperBound < prompt.lowerBound)
}

@Test func aLongHistoryKeepsItsEndFromALineBreak() {
    let bytes = Array("first\nsecond\nthird\n".utf8)
    let trimmed = SessionArchive.trimmed(bytes, to: 9)
    #expect(String(decoding: trimmed, as: UTF8.self) == "\u{1b}[0mthird\n")
    #expect(SessionArchive.trimmed(bytes, to: 100) == bytes)
}

@Test func anArchiveIsSavedLoadedAndForgotten() throws {
    let store = SessionStore(folder: temporaryFolder())
    defer { store.clear() }
    #expect(store.load() == nil)

    let pane = SessionArchive.Pane(directory: "/tmp", history: "0.vt")
    let tab = SessionArchive.Tab(panes: .leaf(pane), focused: 0)
    let archive = SessionArchive(windows: [
        .init(
            frame: CGRect(x: 10, y: 20, width: 300, height: 200),
            tabs: [tab], activeTab: 0)
    ])
    try store.save(archive, histories: ["0.vt": Array("hello".utf8)])
    #expect(store.load() == archive)
    #expect(store.history(named: "0.vt") == Array("hello".utf8))

    // Saving again replaces the folder, so an old pane's history goes too.
    try store.save(SessionArchive(windows: []), histories: [:])
    #expect(store.history(named: "0.vt") == nil)

    let attributes = try FileManager.default.attributesOfItem(atPath: store.folder.path)
    #expect((attributes[.posixPermissions] as? Int) == 0o700, "scrollback is the user's alone")

    store.clear()
    #expect(store.load() == nil)
}

@Test func onlyABareFileNameIsReadAsAHistory() throws {
    let store = SessionStore(folder: temporaryFolder())
    defer { store.clear() }
    try store.save(SessionArchive(windows: []), histories: [:])
    #expect(store.history(named: "../../etc/passwd") == nil)
    #expect(store.history(named: "/etc/passwd") == nil)
    #expect(store.history(named: ".hidden") == nil)
}

@Test func anArchiveOfAnotherVersionIsNotRead() throws {
    let store = SessionStore(folder: temporaryFolder())
    defer { store.clear() }
    var archive = SessionArchive(windows: [])
    archive.version = SessionArchive.currentVersion + 1
    try store.save(archive, histories: [:])
    #expect(store.load() == nil)
}

@MainActor
@Test func aRuleThemeOutlastsTheWindowsUntilItLetsGo() throws {
    let view = try pane()
    defer { view.session.terminate() }
    var window = ResolvedTheme.defaults
    window.name = "Window"
    var alert = ResolvedTheme.defaults
    alert.name = "Alert"

    view.apply(window)
    view.ruleTheme = alert
    #expect(view.theme?.name == "Alert")
    window.name = "Window, reloaded"
    view.apply(window)
    #expect(view.theme?.name == "Alert", "a window theme change does not undo the rule")
    view.ruleTheme = nil
    #expect(view.theme?.name == "Window, reloaded")
}

@MainActor
@Test func aPanesContextIsItsDirectoryAndNoHostAtHome() throws {
    let view = try pane(in: "/private/tmp")
    defer { view.session.terminate() }
    let context = view.themeContext
    #expect(context.directory == "/private/tmp")
    #expect(context.host == nil, "a local shell is not on another machine")
    #expect(TerminalView.isThisMachine("localhost"))
    #expect(!TerminalView.isThisMachine("prod-db-1.example.com"))
}
