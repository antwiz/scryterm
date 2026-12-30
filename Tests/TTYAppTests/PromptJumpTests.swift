import AppKit
import Carbon.HIToolbox
import TTYPty
import TTYRender
import TTYSession
import TTYVT
import Testing

@testable import TTYApp

/// Two commands with more output than fits, then a prompt, then `cat`.
private let script = #"""
    for name in one two; do
        printf '\033]133;A\007$ \033]133;B\007%s\r\n\033]133;C\007' $name
        for line in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "$name $line"; done
        printf '\033]133;D;0\007'
    done
    printf '\033]133;A\007$ \033]133;B\007ready'
    exec cat
    """#

@MainActor
private func pane() async throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
        size: PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight))
    let view = try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    for _ in 0..<250 where !shown(view).contains("ready") { try await Task.sleep(for: .milliseconds(20)) }
    try #require(shown(view).contains("ready"))
    return view
}

@MainActor
private func shown(_ view: TerminalView) -> String {
    view.session.withTerminal { terminal in
        (0..<6).map { row in
            terminal.rowText(row: row, columns: 30).map { cell in
                if case .text(let text) = cell { text } else { " " }
            }.joined()
        }.joined(separator: "\n")
    }
}

@MainActor
private func key(_ characters: String, _ code: Int) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: UInt16(code)))
}

@MainActor
@Test func thePromptCommandsMoveThePaneAndAskForAFrame() async throws {
    let view = try await pane()
    defer { view.session.terminate() }
    view.needsRedraw = false
    view.scrollToPreviousPrompt(nil)
    #expect(shown(view).hasPrefix("$ two"))
    #expect(view.needsRedraw, "no output arrives to draw it")
    view.scrollToPreviousPrompt(nil)
    #expect(shown(view).hasPrefix("$ one"))
    view.scrollToNextPrompt(nil)
    #expect(shown(view).hasPrefix("$ two"))
    view.scrollToNextPrompt(nil)
    #expect(shown(view).contains("ready"))
}

@MainActor
@Test func typingBringsAScrolledPaneBackToWhatIsTyped() async throws {
    let view = try await pane()
    defer { view.session.terminate() }

    view.scrollToPreviousPrompt(nil)
    #expect(!shown(view).contains("ready"))
    #expect(view.handle(try key("h", kVK_ANSI_H), action: .press))
    #expect(shown(view).contains("ready"), "a key")

    view.scrollToPreviousPrompt(nil)
    view.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(shown(view).contains("ready"), "dictation, or the emoji picker")

    view.scrollToPreviousPrompt(nil)
    view.pasteboard = NSPasteboard(name: .init("scry-scrollback-\(UUID().uuidString)"))
    view.pasteboard.clearContents()
    view.pasteboard.setString("pasted", forType: .string)
    view.paste()
    #expect(shown(view).contains("ready"), "a paste")
}

@MainActor
@Test func outputLeavesAScrolledPaneWhereItIs() async throws {
    let view = try await pane()
    defer { view.session.terminate() }
    view.scrollToPreviousPrompt(nil)
    let reading = shown(view)
    let before = view.session.outputGeneration
    try view.session.send("more\r")
    for _ in 0..<250 where view.session.outputGeneration == before { try await Task.sleep(for: .milliseconds(20)) }
    #expect(view.session.outputGeneration != before)
    #expect(shown(view) == reading)
}
