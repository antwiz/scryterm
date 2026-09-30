import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
import TTYPty
import TTYRender
import TTYSession
import TTYVT
@testable import TTYApp

private func keyEvent(
    keyCode: Int,
    characters: String,
    modifiers: NSEvent.ModifierFlags = []
) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: UInt16(keyCode)
    )!
}

@MainActor
private func makeView(script: String, columns: Int = 40, rows: Int = 8) throws -> TerminalView {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
        size: PtySize(
            columns: columns,
            rows: rows,
            cellWidthPx: fonts.metrics.cellWidth,
            cellHeightPx: fonts.metrics.cellHeight
        )
    )
    return try TerminalView(
        session: session,
        fonts: fonts,
        pointSize: 13,
        options: TerminalRenderer.Options()
    )
}

/// Polls the terminal until `condition` holds or the timeout expires.
@MainActor
private func waitForScreen(
    _ view: TerminalView,
    upTo timeout: TimeInterval = 5,
    where condition: (String) -> Bool
) throws -> Bool {
    let state = try RenderState()
    let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
    defer { scratch.deallocate() }

    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        try view.session.withTerminal { try state.update(from: $0) }
        var screen = ""
        try state.forEachRow { row in
            try row.forEachCell { cell in
                guard cell.graphemeCount > 0 else {
                    screen += " "
                    return
                }
                let length = try cell.graphemeUTF8(into: scratch)
                screen += String(
                    decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]),
                    as: UTF8.self
                )
            }
            screen += "\n"
        }
        if condition(screen) { return true }
        Thread.sleep(forTimeInterval: 0.02)
    } while Date() < deadline
    return false
}

@MainActor
@Test func typingReachesTheProgram() throws {
    // The whole input path with no window involved: NSEvent in, encoder,
    // pty, program, and back out through the terminal grid.
    let view = try makeView(script: "read line; printf 'got:%s' \"$line\"")
    defer { view.session.terminate() }

    Thread.sleep(forTimeInterval: 0.3)
    #expect(view.handle(keyEvent(keyCode: kVK_ANSI_H, characters: "h"), action: .press))
    #expect(view.handle(keyEvent(keyCode: kVK_ANSI_I, characters: "i"), action: .press))
    #expect(view.handle(keyEvent(keyCode: kVK_Return, characters: "\r"), action: .press))

    #expect(try waitForScreen(view) { $0.contains("got:hi") })
}

@MainActor
@Test func controlCReachesTheProgramAsASignal() throws {
    // Ctrl-C is encoded as 0x03 and the tty's line discipline turns it into
    // SIGINT, which is why a terminal never sends a signal itself.
    let view = try makeView(script: "trap 'printf interrupted; exit 0' INT; sleep 10")
    defer { view.session.terminate() }

    Thread.sleep(forTimeInterval: 0.4)
    view.handle(
        keyEvent(keyCode: kVK_ANSI_C, characters: "\u{3}", modifiers: .control),
        action: .press
    )

    #expect(try waitForScreen(view) { $0.contains("interrupted") })
}

@MainActor
@Test func commandCombinationsAreLeftToTheApp() throws {
    // Cmd-Q belongs to the menu bar, not the program. Forwarding it would
    // make every terminal swallow the app's own shortcuts.
    let view = try makeView(script: "sleep 5")
    defer { view.session.terminate() }

    let handled = view.handle(
        keyEvent(keyCode: kVK_ANSI_Q, characters: "q", modifiers: .command),
        action: .press
    )
    #expect(!handled)
}

@MainActor
@Test func theViewSizesItselfToItsGrid() throws {
    let view = try makeView(script: "sleep 5", columns: 40, rows: 8)
    defer { view.session.terminate() }

    let fitting = view.fittingSize(columns: 40, rows: 8)
    #expect(fitting.width > 0)
    #expect(fitting.height > 0)
    // Points, not pixels: on a 2x display the surface is twice this.
    #expect(fitting.width < Double(view.renderer.surfaceSize(columns: 40, rows: 8).width))
}

@MainActor
@Test func capturingAFrameProducesTheGridAtFullSize() throws {
    let view = try makeView(script: "printf 'captured'; sleep 5", columns: 40, rows: 8)
    defer { view.session.terminate() }

    #expect(try waitForScreen(view) { $0.contains("captured") })

    // Self-capture rather than a screenshot: works with no screen-recording
    // permission and photographs the surface rather than the screen.
    let image = try view.captureImage()
    let surface = view.renderer.surfaceSize(columns: 40, rows: 8)
    #expect(image.width == surface.width)
    #expect(image.height == surface.height)
}

@MainActor
@Test func outputSchedulesAFrame() throws {
    // The frame loop is demand-driven; without this signal an idle pane would
    // either redraw forever or never notice output.
    let view = try makeView(script: "sleep 0.2; printf 'output'; sleep 5")
    defer { view.session.terminate() }

    let flag = Flag()
    view.session.setOutputAppliedHandler { flag.set() }

    let deadline = Date().addingTimeInterval(5)
    var signalled = false
    while Date() < deadline, !signalled {
        signalled = flag.takeIfSet()
        Thread.sleep(forTimeInterval: 0.02)
    }
    #expect(signalled)
}

@Test func theFlagIsOneShot() {
    let flag = Flag()
    #expect(!flag.takeIfSet())
    flag.set()
    #expect(flag.takeIfSet())
    #expect(!flag.takeIfSet(), "taking should clear it")
    flag.set()
    flag.set()
    #expect(flag.takeIfSet(), "repeated sets coalesce into one frame")
    #expect(!flag.takeIfSet())
}
