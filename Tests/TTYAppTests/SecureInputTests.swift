import AppKit
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

/// Stands in for the system's switch, which counts its calls.
@MainActor
private final class Switch {
    var count = 0
    lazy var input = SecureInput(
        enable: { [unowned self] in
            count += 1
            return true
        }, disable: { [unowned self] in count -= 1 })
}

@MainActor
private func pane(_ script: String, _ input: SecureInput) throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/bash", arguments: ["/bin/bash", "-c", script]),
        size: PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight))
    let view = try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    view.secureInput = input
    return view
}

/// Beats the pane, as its window does, until `condition` holds.
@MainActor
private func beat(_ view: TerminalView, until condition: () -> Bool) async throws -> Bool {
    for _ in 0..<250 {
        view.pollActivity(visible: true)
        if condition() { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return false
}

@MainActor
@Test func theKeyboardIsSecureForAsLongAsAPasswordIsRead() async throws {
    let system = Switch()
    let view = try pane("read -s -p password: x; echo; exec cat", system.input)
    defer { view.session.terminate() }
    view.reportFocus(true)
    #expect(try await beat(view) { system.count == 1 })
    view.pollActivity(visible: true)
    #expect(system.count == 1, "asked for once, however often it is looked at")
    try view.session.send("secret\r")
    #expect(try await beat(view) { system.count == 0 })
}

@MainActor
@Test func aPromptOutOfFocusDoesNotHoldTheKeyboard() async throws {
    let system = Switch()
    let view = try pane("read -s x", system.input)
    defer { view.session.terminate() }
    #expect(try await beat(view) { view.session.process.isReadingPassword })
    #expect(system.count == 0, "nobody is typing into it")
    view.reportFocus(true)
    #expect(system.count == 1)
    view.reportFocus(false)
    #expect(system.count == 0, "another app has the keyboard now")
}

@MainActor
@Test func movingBetweenTwoPromptsKeepsItOnOnce() async throws {
    let system = Switch()
    let first = try pane("read -s x", system.input)
    let second = try pane("read -s x", system.input)
    defer {
        first.session.terminate()
        second.session.terminate()
    }
    for view in [first, second] {
        #expect(try await beat(view) { view.session.process.isReadingPassword })
    }
    first.reportFocus(true)
    // Either order: a view may hear it has focus before the last one hears
    // it does not.
    second.reportFocus(true)
    first.reportFocus(false)
    #expect(system.count == 1)
    second.reportFocus(false)
    #expect(system.count == 0)
}

@MainActor
@Test func theSettingTurnsItOffAtOnce() async throws {
    let system = Switch()
    let view = try pane("read -s x", system.input)
    defer { view.session.terminate() }
    #expect(try await beat(view) { view.session.process.isReadingPassword })
    view.reportFocus(true)
    #expect(system.count == 1)
    system.input.isAllowed = false
    #expect(system.count == 0)
    view.pollActivity(visible: true)
    #expect(system.count == 0)
}
