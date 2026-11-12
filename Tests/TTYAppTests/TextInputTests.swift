import AppKit
import TTYPty
import TTYRender
import TTYSession
import TTYVT
import Testing

@testable import TTYApp

/// A pane whose tty echoes what it is sent, so what the program received
/// shows up on screen.
@MainActor
private func echoingPane() throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 5"]),
        size: PtySize(
            columns: 30, rows: 4,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    )
    let view = try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    view.frame = NSRect(x: 0, y: 0, width: 400, height: 120)
    return view
}

@MainActor
private func screenText(_ view: TerminalView) -> String {
    view.session.withTerminal { terminal in
        terminal.rowText(row: 0, columns: 30).compactMap {
            if case .text(let value) = $0 { value } else { nil }
        }.joined()
    }
}

@MainActor
private func waitFor(_ view: TerminalView, toShow text: String) async throws -> Bool {
    for _ in 0..<100 {
        if screenText(view).contains(text) { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return false
}

@MainActor
@Test func textAnInputMethodCommitsReachesTheProgram() async throws {
    let view = try echoingPane()
    defer { view.session.terminate() }
    view.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(try await waitFor(view, toShow: "日本"))
}

@MainActor
@Test func textStillBeingComposedIsShownButNeverSent() async throws {
    let view = try echoingPane()
    defer { view.session.terminate() }
    view.setMarkedText(
        "にほ", selectedRange: NSRange(location: 2, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(view.hasMarkedText())
    #expect(view.preedit?.stringValue == "にほ")

    view.unmarkText()
    #expect(view.preedit == nil)
    try await Task.sleep(for: .milliseconds(150))
    #expect(screenText(view).isEmpty, "the program saw none of it")
}

@MainActor
@Test func aDeadKeysCompositionSendsOnlyTheResult() async throws {
    // Option-E then E: the first key marks an accent, the second commits é.
    // Driven the way AppKit drives it, inside each key's handling.
    let view = try echoingPane()
    defer { view.session.terminate() }
    view.committedDuringKey = []
    view.setMarkedText(
        "´", selectedRange: NSRange(location: 1, length: 0),
        replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(view.committedDuringKey == [], "marking commits nothing")
    view.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(view.committedDuringKey == ["é"])
    #expect(!view.hasMarkedText(), "committing ends the composition")
    view.committedDuringKey = nil
}

@MainActor
@Test func anOrdinaryKeyStillReachesTheProgramThroughTheInputMethod() async throws {
    let view = try echoingPane()
    defer { view.session.terminate() }
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12
        ))
    view.keyDown(with: event)
    #expect(try await waitFor(view, toShow: "q"))
}
