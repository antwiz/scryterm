import AppKit
import Foundation
import TTYAttention
import TTYChanges
import TTYEditor
import TTYPty
import TTYRender
import TTYSession
import TTYVT
import Testing

@testable import TTYApp

@MainActor
private func makeContainer() throws -> PaneContainerView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let size = PtySize(
        columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
        cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    func view() throws -> TerminalView {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]), size: size)
        return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    }
    let container = PaneContainerView(first: try view()) { _ in try view() }
    container.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    return container
}

@MainActor
private func teardown(_ container: PaneContainerView) {
    for view in container.terminalViews { view.session.terminate() }
}

/// A folder of its own for each test, removed afterwards.
private final class Folder {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("scry-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ name: String, _ data: Data) throws -> URL {
        let file = url.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }
    func write(_ name: String, _ text: String) throws -> URL { try write(name, Data(text.utf8)) }
}

// MARK: - Panes

@MainActor
@Test func aFileOpensBesideItsPaneAndTakesFocus() throws {
    let folder = try Folder()
    let file = try folder.write("README.md", "# Hello\n")
    let container = try makeContainer()
    defer { teardown(container) }
    let terminal = try #require(container.focusedView)

    #expect(container.openFile(file, beside: terminal))
    #expect(container.paneCount == 2)
    #expect(container.focusedEditor?.title == "README.md")
    // The pane the user means is still the terminal: a new split starts in
    // its folder and the window keeps its title.
    #expect(container.focusedView === terminal)
    // A session restores the shell, not the file.
    #expect(try #require(container.arrangement).tree.leaves == [terminal])
}

@MainActor
@Test func aCleanEditorTakesTheNextFileInPlace() throws {
    let folder = try Folder()
    let a = try folder.write("a.swift", "let a = 1\n")
    let b = try folder.write("b.swift", "let b = 2\n")
    let container = try makeContainer()
    defer { teardown(container) }

    container.openFile(a)
    container.openFile(b)
    #expect(container.paneCount == 2, "following an agent from file to file keeps one editor")
    #expect(container.focusedEditor?.title == "b.swift")

    container.openFile(b)
    #expect(container.paneCount == 2, "a file already open is shown where it is")
}

@MainActor
@Test func anEditorWithUnsavedEditsIsNotReplaced() throws {
    let folder = try Folder()
    let a = try folder.write("a.swift", "let a = 1\n")
    let b = try folder.write("b.swift", "let b = 2\n")
    let container = try makeContainer()
    defer { teardown(container) }

    container.openFile(a)
    let first = try #require(container.focusedEditor)
    first.textView.insertText("// edit\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(first.isDirty)
    container.openFile(b)
    #expect(container.paneCount == 3)
    #expect(container.unsavedEditors.map(\.title) == ["a.swift"])
}

@MainActor
@Test func closingAnEditorGivesFocusBackToTheTerminal() throws {
    let folder = try Folder()
    let file = try folder.write("notes.txt", "hi\n")
    let container = try makeContainer()
    defer { teardown(container) }
    let terminal = try #require(container.focusedView)

    container.openFile(file)
    container.closeFocused()
    #expect(container.paneCount == 1)
    #expect(container.focusedEditor == nil)
    #expect(container.view(for: container.focused) === terminal)
}

@MainActor
@Test func aBinaryFileIsNotOpened() throws {
    let folder = try Folder()
    let file = try folder.write("logo.png", Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 1]))
    let container = try makeContainer()
    defer { teardown(container) }
    #expect(!container.openFile(file))
    #expect(container.paneCount == 1)
}

// MARK: - The editor

@MainActor
@Test func savingKeepsTheFilesLineEndings() throws {
    let folder = try Folder()
    let file = try folder.write("win.txt", "one\r\ntwo\r\n")
    let editor = try EditorView(url: file)
    #expect(editor.textView.string == "one\ntwo\n")
    editor.textView.insertText("zero\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(editor.save())
    #expect(try Data(contentsOf: file) == Data("zero\r\none\r\ntwo\r\n".utf8))
    #expect(!editor.isDirty)
}

@MainActor
@Test func savingKeepsAnExecutableExecutable() throws {
    let folder = try Folder()
    let file = try folder.write("run.sh", "#!/bin/sh\necho hi\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    let editor = try EditorView(url: file)
    editor.textView.insertText("# note\n", replacementRange: NSRange(location: 10, length: 0))
    #expect(editor.save())
    let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    #expect(mode == 0o755)
}

@MainActor
@Test func anUntouchedBufferFollowsTheDisk() throws {
    let folder = try Folder()
    let file = try folder.write("a.swift", "let a = 1\n")
    let editor = try EditorView(url: file)
    try Data("let a = 2\n".utf8).write(to: file)
    editor.reloadFromDisk()
    #expect(editor.textView.string == "let a = 2\n")
    #expect(!editor.isDirty)
}

@MainActor
@Test func editsAreNotThrownAwayWhenTheDiskChanges() throws {
    let folder = try Folder()
    let file = try folder.write("a.swift", "let a = 1\n")
    let editor = try EditorView(url: file)
    editor.textView.insertText("// mine\n", replacementRange: NSRange(location: 0, length: 0))
    try Data("let a = 2\n".utf8).write(to: file)
    editor.reloadFromDisk()
    #expect(editor.textView.string == "// mine\nlet a = 1\n", "the buffer keeps the user's edits")
    #expect(editor.isDirty)
    editor.reloadFromDisk(force: true)
    #expect(editor.textView.string == "let a = 2\n", "until they choose the disk's")
}

@MainActor
@Test func ourOwnSaveIsNotReadBackAsAChange() throws {
    let folder = try Folder()
    let file = try folder.write("a.swift", "let a = 1\n")
    let editor = try EditorView(url: file)
    editor.textView.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    editor.save()
    editor.textView.insertText("y", replacementRange: NSRange(location: 0, length: 0))
    editor.reloadFromDisk()
    #expect(editor.textView.string == "yxlet a = 1\n")
}

@MainActor
@Test func markdownOpensFormattedAndOnlyMarkdownHasAFormattedView() throws {
    let folder = try Folder()
    let swift = try EditorView(url: try folder.write("a.swift", "let a = 1\n"))
    #expect(swift.mode == .source)
    swift.show(.preview)
    #expect(swift.mode == .source)
    let markdown = try EditorView(url: try folder.write("a.md", "# A\n"))
    #expect(markdown.mode == .preview, "Markdown is for reading")
    markdown.toggleMarkdownPreview(nil)
    #expect(markdown.mode == .source)
}

@MainActor
@Test func typingInTheFormattedTextEditsTheMarkdown() throws {
    let folder = try Folder()
    let editor = try EditorView(url: try folder.write("a.md", "# Title\n\nSome **bold** text.\n"))
    editor.apply(.defaults)
    let shown = editor.formattedView.string as NSString
    #expect(shown == "Title\nSome bold text.")
    let at = shown.range(of: "bold").location + 4
    editor.formattedView.setSelectedRange(NSRange(location: at, length: 0))
    editor.formattedView.insertText("er", replacementRange: NSRange(location: at, length: 0))
    #expect(editor.textView.string == "# Title\n\nSome **bolder** text.\n")
    #expect(editor.formattedView.string == "Title\nSome bolder text.")
    #expect(editor.formattedView.selectedRange().location == at + 2, "the caret follows the typing")
    #expect(editor.isDirty)

    // The bullet the formatting draws is not text: nothing changes.
    let list = try EditorView(url: try folder.write("b.md", "- item\n"))
    list.apply(.defaults)
    list.formattedView.setSelectedRange(NSRange(location: 0, length: 1))
    list.formattedView.insertText("x", replacementRange: NSRange(location: 0, length: 1))
    #expect(list.textView.string == "- item\n")
}

@MainActor
@Test func theCloseButtonClosesItsEditor() throws {
    let folder = try Folder()
    let file = try folder.write("notes.md", "hi\n")
    let container = try makeContainer()
    defer { teardown(container) }
    container.openFile(file)
    let editor = try #require(container.focusedEditor)
    func button(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityLabel() == "Close file" { return button }
        return view.subviews.lazy.compactMap(button(in:)).first
    }
    try #require(button(in: editor)).performClick(nil)
    #expect(container.paneCount == 1)
    #expect(container.focusedEditor == nil)
}

@MainActor
@Test func revealingALineMovesTheCaretThere() throws {
    let folder = try Folder()
    let editor = try EditorView(url: try folder.write("a.txt", "one\ntwo\nthree\n"))
    editor.reveal(FileLocation(path: "a.txt", line: 3, column: 2))
    #expect(editor.textView.selectedRange().location == 9)
}

// MARK: - Links to files

private func row(_ text: String) -> [Terminal.CellText] {
    text.map { $0 == " " ? .blank : .text(String($0)) }
}

@Test func aPrintedPathIsALinkWithItsLine() throws {
    let cells = row("error: Sources/App/main.swift:12:5: expected")
    let match = try #require(Links.detectFile(in: cells, at: 12))
    #expect(match.location == FileLocation(path: "Sources/App/main.swift", line: 12, column: 5))
    #expect(Links.detectFile(in: cells, at: 2) == nil, "a word is not a path")
}

@Test func aPathInsideAURLIsTheURLs() {
    #expect(Links.detectFile(in: row("see https://example.com/docs/a.md now"), at: 30) == nil)
}

@Test func aPrintedPathLinksOnlyToAFileThatExists() throws {
    let folder = try Folder()
    _ = try folder.write("docs/a.md", "x")
    let found = Links.resolve(FileLocation(path: "docs/a.md"), in: folder.url.path)
    #expect(found?.lastPathComponent == "a.md")
    #expect(Links.resolve(FileLocation(path: "docs/missing.md"), in: folder.url.path) == nil)
    #expect(Links.resolve(FileLocation(path: "docs"), in: folder.url.path) == nil, "a folder is not a file to edit")
    #expect(Links.resolve(FileLocation(path: "a.md"), in: nil) == nil)
}

// MARK: - Recaps

@Test func aRecapSaysWhatTheAgentDidAndWhatItWaitsOn() {
    var turn = PaneJournal.Turn(agent: "Claude", task: "Fix login", started: 0)
    turn.ended = 120
    turn.outcome = .replied
    turn.files = ["a.swift"]
    let recap = PaneJournal.Recap(
        away: 600, turns: [turn],
        files: ["Sources/a.swift", "b.swift", "c.swift", "d.swift", "e.swift"],
        commands: [.init(line: "make test", exitCode: 2, ended: 300)])
    let text = RecapText(recap, now: 600, waitingOn: "Claude is asking to run a command")
    #expect(text.headline == "While you were away · 10m")
    #expect(text.lines.contains("Claude: Fix login · 2m · 1 file · replied"))
    #expect(text.lines.contains("5 files changed: a.swift, b.swift, c.swift, d.swift +1"))
    #expect(text.lines.contains("1 command finished · make test exited 2"))
    #expect(text.lines.last == "Now: Claude is asking to run a command")
}

@Test func theActivityCardShowsTheLastTurnOnlyWhileItsAgentIsThere() {
    var journal = PaneJournal()
    var attention = PaneAttention()
    attention.noteTitle("◐ Write tests", visible: false, now: 0)
    journal.observe(attention, now: 0)
    attention.noteTitle("✳ Write tests", visible: false, now: 90)
    journal.observe(attention, now: 90)
    #expect(TabActivity.lastTurn(journal, attention: attention) == "Write tests · 1m · replied")
    #expect(TabActivity.lastTurn(journal, attention: PaneAttention()) == nil)
}

@Test func aRecapListsWhatWasWrittenNotWhatWasBuilt() {
    let root = "/r"
    #expect(RepositoryWatcher.written("/r/Sources/a.swift", root: root) == "Sources/a.swift")
    #expect(RepositoryWatcher.written("/r/.git/index", root: root) == nil)
    #expect(RepositoryWatcher.written("/r/node_modules/x/y.js", root: root) == nil)
    #expect(RepositoryWatcher.written("/r/.build/debug/a.o", root: root) == nil)
    #expect(RepositoryWatcher.written("/r/a.swift.swp", root: root) == nil)
    #expect(RepositoryWatcher.written("/elsewhere/a", root: root) == nil)
}

@Test func aWriteWatchNeverCoversTheHomeFolder() {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    #expect(TerminalView.watchRoot(for: home) == nil)
    #expect(TerminalView.watchRoot(for: "/") == nil)
}

@MainActor
@Test func aChangedFileOpensAtItsChangeWithTheLinesKnown() throws {
    let git = try #require(GitChanges.locate())
    let folder = try Folder()
    let root = folder.url.path
    func sh(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git.git)
        process.arguments =
            ["-C", root, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
    }
    try sh(["init", "-q"])
    let file = try folder.write("a.txt", "one\ntwo\nthree\n")
    try sh(["add", "."])
    try sh(["commit", "-q", "-m", "first"])
    try "one\nTWO\nthree\nfour\n".write(to: file, atomically: true, encoding: .utf8)
    _ = try folder.write("new.txt", "fresh\n")

    let changed = try #require(EditorView.lookUpChanges(of: file))
    #expect(changed.hunks.map(\.newStart) == [2, 4])
    let fresh = try #require(EditorView.lookUpChanges(of: folder.url.appendingPathComponent("new.txt")))
    #expect(fresh.status == .untracked && fresh.hunks.first?.newCount == 1, "a new file is all change")
}

@MainActor
@Test func aPickedCommitsLinesAreTheOnesItWrote() async throws {
    let git = try #require(GitChanges.locate())
    let folder = try Folder()
    let root = folder.url.path
    func sh(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git.git)
        process.arguments =
            ["-C", root, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
    }
    try sh(["init", "-q"])
    let file = try folder.write("a.txt", "one\ntwo\n")
    try sh(["add", "."])
    try sh(["commit", "-q", "-m", "First"])
    try "one\ntwo\nthree\n".write(to: file, atomically: true, encoding: .utf8)
    try sh(["commit", "-q", "-a", "-m", "Second"])
    // Edited since: the picked lines follow the file as it is now.
    try "zero\none\ntwo\nthree\n".write(to: file, atomically: true, encoding: .utf8)

    let second = try #require(try git.log(root: root).first)
    #expect(EditorView.lookUpLines(of: second, in: file) == [4])
}

@MainActor
@Test func historyMeasuresChangesByDoublings() {
    #expect(HistoryView.storeys(0, of: 14) == 1)
    #expect(HistoryView.storeys(3, of: 14) < HistoryView.storeys(100, of: 14))
    #expect(HistoryView.storeys(1_000_000, of: 14) == 14)
    let now = Date(timeIntervalSince1970: 1_000_000)
    #expect(HistoryView.age(of: now.addingTimeInterval(-30), now: now) == "now")
    #expect(HistoryView.age(of: now.addingTimeInterval(-7200), now: now) == "2h")
    #expect(HistoryView.age(of: now.addingTimeInterval(-3 * 86400), now: now) == "3d")
}
