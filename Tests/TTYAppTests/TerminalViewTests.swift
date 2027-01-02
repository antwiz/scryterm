import AppKit
import Carbon.HIToolbox
import Foundation
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import Testing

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
private func makeView(
    script: String,
    interpreter: [String] = ["/bin/sh"],
    columns: Int = 40,
    rows: Int = 8,
    pixelize: Bool = false,
    pixelScale: Int = 1
) throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(
        .init(
            family: "Menlo", size: 13,
            pixel: pixelize ? .threshold(value: 110, scale: pixelScale) : .off
        ),
        displayScale: 2
    )
    var options = TerminalRenderer.Options()
    options.pixelScale = pixelScale
    let session = try TerminalSession(
        .init(executable: interpreter[0], arguments: interpreter + ["-c", script]),
        size: PtySize(
            columns: columns,
            rows: rows,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight
        )
    )
    return try TerminalView(session: session, glyphs: glyphs, options: options)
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
        // The run loop, not a sleep: a coalesced resize lands on a timer.
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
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

/// A full-screen program in miniature, for what a resize does to one: it
/// learns its width only from SIGWINCH, as Claude Code and every Ink app do,
/// draws a ruler exactly that wide over an edited line, and redraws on
/// every key. Python, not sh: bash claims a controlling terminal for itself
/// and so hid a child spawned without one -- the bug where no program heard
/// of a resize and drew at its first width forever. (zsh would do, but it
/// runs a trap only once it waits on a child, never inside `read`.)
private let rulerProgram = #"""
    import os, signal, tty
    tty.setraw(0)
    cols = os.get_terminal_size(0).columns
    line = ""
    def draw():
        os.write(1, ("\x1b[H" + "=" * cols + "\r\n> " + line + "\x1b[K\r\nwidth %d\x1b[K" % cols).encode())
    def resized(*_):
        global cols
        cols = os.get_terminal_size(0).columns
        os.write(1, b"\x1b[2J")
        draw()
    signal.signal(signal.SIGWINCH, resized)
    draw()
    while True:
        key = os.read(0, 1)
        if not key:
            break
        line = line[:-1] if key == b"\x7f" else line + key.decode()
        draw()
    """#

@MainActor
@Test func aProgramRedrawsCleanlyAcrossResizesWhileTyping() throws {
    let view = try makeView(
        script: rulerProgram, interpreter: ["/usr/bin/python3", "-I"], columns: 60, rows: 10)
    let window = TerminalWindow(title: "t", tree: .leaf(view), focusing: 0) { _ in
        throw CancellationError()
    }
    defer {
        window.host.confirmClose = nil
        view.session.terminate()
        window.window.orderOut(nil)
    }

    func type(_ keys: [(Int, String)]) {
        for (code, characters) in keys {
            view.handle(keyEvent(keyCode: code, characters: characters), action: .press)
        }
    }

    /// The screen as the program meant it: a ruler that fills the row
    /// exactly, the line as typed, and the width it is drawing for agreeing
    /// with the terminal's. A program drawing for a stale width wraps its
    /// ruler into the next row, which is the garbage this guards against.
    func drawnCleanly(_ line: String) throws -> Bool {
        try waitForScreen(view) { screen in
            guard !view.hasPendingResize else { return false }
            let columns = view.session.size.columns
            let rows = screen.split(separator: "\n", omittingEmptySubsequences: false)
            guard rows.count >= 3 else { return false }
            return rows[0] == Substring(String(repeating: "=", count: columns))
                && rows[1].trimmingCharacters(in: .whitespaces) == "> \(line)".trimmingCharacters(in: .whitespaces)
                && rows[2].trimmingCharacters(in: .whitespaces) == "width \(columns)"
        }
    }

    #expect(try drawnCleanly(""), "the first frame")

    let wide = view.session.size.columns
    window.window.setContentSize(NSSize(width: 420, height: 300))
    #expect(try drawnCleanly(""), "narrower")
    let narrow = view.session.size.columns
    #expect(narrow < wide)

    type([(kVK_ANSI_H, "h"), (kVK_ANSI_E, "e"), (kVK_ANSI_L, "l"), (kVK_ANSI_L, "l"), (kVK_ANSI_O, "o")])
    #expect(try drawnCleanly("hello"), "typed into the narrower window")
    type([(kVK_Delete, "\u{7f}"), (kVK_Delete, "\u{7f}")])
    #expect(try drawnCleanly("hel"), "deleted")

    window.window.setContentSize(NSSize(width: 900, height: 300))
    // Typing can finish inside the coalescer's quiet spell after the last
    // resize, and then this one is held, as a resize in a burst should be.
    // Pump the run loop -- never sleep -- until it lands.
    let deadline = Date().addingTimeInterval(1)
    while view.hasPendingResize, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    #expect(view.session.size.columns > narrow)
    #expect(try drawnCleanly("hel"), "wider")
    type([(kVK_ANSI_P, "p")])
    #expect(try drawnCleanly("help"), "typed into the wider window")

    // A drag: a burst of resizes far quicker than the coalescer's quiet
    // spell, with a key in the middle. The program hears of the first at
    // once and of the last when the burst settles -- not of every step --
    // and the last width is the one that wins.
    // Longer than the quiet spell, so the drag starts a burst of its own.
    RunLoop.main.run(until: Date().addingTimeInterval(ResizeCoalescer<Int>.quiet * 2))
    let beforeDrag = view.session.size.columns
    var first: Int?
    for width in stride(from: 880.0, through: 520, by: -40) {
        window.window.setContentSize(NSSize(width: width, height: 300))
        first = first ?? view.session.size.columns
        if width == 720 { type([(kVK_Delete, "\u{7f}")]) }
    }
    #expect(first != beforeDrag, "the first step reaches the program at once")
    #expect(view.session.size.columns == first, "the steps after it are held")
    #expect(try drawnCleanly("hel"), "after a drag")
    #expect(view.session.size.columns < first ?? 0, "and the last one landed")
}

@MainActor
@Test func controlCReachesTheProgramAsASignal() throws {
    // Ctrl-C is encoded as 0x03 and the tty's line discipline turns it into
    // SIGINT, which is why a terminal never sends a signal itself.
    //
    // Short sleeps, not one long one: a shell runs its trap once the command
    // it waits for ends, and a key that arrives after `ready` but before the
    // sleep has started interrupts the shell alone.
    let view = try makeView(
        script: "trap 'printf interrupted; exit 0' INT; printf ready; while :; do sleep 0.1; done")
    defer { view.session.terminate() }

    #expect(try waitForScreen(view) { $0.contains("ready") })
    view.handle(
        keyEvent(keyCode: kVK_ANSI_C, characters: "\u{3}", modifiers: .control),
        action: .press
    )

    #expect(try waitForScreen(view) { $0.contains("interrupted") })
}

@MainActor
@Test func commandCombinationsAreLeftToTheApp() throws {
    // Cmd-Q belongs to the menu bar, not the program. Forwarding it would
    // make every pane swallow the app's own shortcuts.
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
    // Points, not pixels: the surface is this times the backing scale. A
    // headless runner's display is 1x, where the two are equal, so compare
    // through the scale rather than asking for the points to be smaller.
    let surface = view.renderer.surfaceSize(columns: 40, rows: 8)
    #expect(abs(fitting.width * view.backingScale - Double(surface.width)) < 0.01)
    #expect(abs(fitting.height * view.backingScale - Double(surface.height)) < 0.01)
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
@Test func pointConversionUsesTheDisplayScaleNotTheFontScale() throws {
    // A pixelized provider rasterizes at 1x on purpose and is magnified
    // afterwards. Converting points with the *font's* scale then sizes the
    // window as if the display were 1x, and the grid comes out twice as wide
    // as asked for -- which is exactly what happened.
    let view = try makeView(
        script: "sleep 5", columns: 44, rows: 9, pixelize: true, pixelScale: 2
    )
    defer { view.session.terminate() }

    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let surface = view.renderer.surfaceSize(columns: 44, rows: 9)
    let fitting = view.fittingSize(columns: 44, rows: 9)

    #expect(abs(fitting.width - Double(surface.width) / scale) < 0.5)
    #expect(abs(fitting.height - Double(surface.height) / scale) < 0.5)

    // And a window at that size must yield back the grid that was asked for.
    let grid = view.renderer.gridSize(
        width: Int((fitting.width * scale).rounded()),
        height: Int((fitting.height * scale).rounded())
    )
    #expect(grid.columns == 44)
    #expect(grid.rows == 9)
}

@MainActor
@Test func magnifiedCellsAreLargerInPoints() throws {
    let plain = try makeView(script: "sleep 5", pixelize: true, pixelScale: 1)
    defer { plain.session.terminate() }
    let magnified = try makeView(script: "sleep 5", pixelize: true, pixelScale: 3)
    defer { magnified.session.terminate() }

    #expect(magnified.cellSizeInPoints.width == plain.cellSizeInPoints.width * 3)
    #expect(magnified.cellSizeInPoints.height == plain.cellSizeInPoints.height * 3)
}

@MainActor
@Test func draggingSelectsTextAndCopiesIt() throws {
    let view = try makeView(script: "printf 'copy this line'; sleep 5", columns: 40, rows: 6)
    defer { view.session.terminate() }

    #expect(try waitForScreen(view) { $0.contains("copy this line") })

    // Drag across "copy" -- press at column 0, drag to column 4.
    // AppKit reports a location in window coordinates, origin bottom-left;
    // the view is flipped, so converting into it inverts y. Build the point
    // the way AppKit would rather than in view space.
    let cell = view.renderer.scaledCellSize
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let padding = CGFloat(view.renderer.options.padding)
    func point(column: Int) -> NSPoint {
        let viewX = (padding + CGFloat(column) * CGFloat(cell.width) + 2) / scale
        let viewY = (padding + 2) / scale
        return NSPoint(x: viewX, y: view.bounds.height - viewY)
    }

    view.mouseDown(with: mouseEvent(type: .leftMouseDown, at: point(column: 0)))
    view.mouseDragged(with: mouseEvent(type: .leftMouseDragged, at: point(column: 4)))
    view.mouseUp(with: mouseEvent(type: .leftMouseUp, at: point(column: 4)))

    let selected = try #require(view.session.selectedText())
    #expect(selected.hasPrefix("copy"))

    // One of its own: the general one is the clipboard of whoever is
    // running the tests.
    view.pasteboard = NSPasteboard.withUniqueName()
    defer { view.pasteboard.releaseGlobally() }
    #expect(view.copySelection())
    #expect(view.pasteboard.string(forType: .string) == selected)
}

@MainActor
@Test func copyingWithNoSelectionDoesNothing() throws {
    let view = try makeView(script: "sleep 5")
    defer { view.session.terminate() }
    #expect(!view.copySelection(), "nothing selected means nothing to copy")
}

@MainActor
@Test func selectAllReachesTheWholeBuffer() throws {
    let view = try makeView(script: "printf 'alpha\\nbeta\\n'; sleep 5", columns: 30, rows: 6)
    defer { view.session.terminate() }

    #expect(try waitForScreen(view) { $0.contains("beta") })
    view.selectAll()

    let text = try #require(view.session.selectedText())
    #expect(text.contains("alpha"))
    #expect(text.contains("beta"))
}

@MainActor
@Test func safePasteReachesTheProgramWithoutConfirmation() throws {
    let view = try makeView(script: "read line; printf 'pasted:%s' \"$line\"", columns: 40, rows: 6)
    defer { view.session.terminate() }

    Thread.sleep(forTimeInterval: 0.3)
    // One line, so no newline to run: safe, and no prompt.
    #expect(try view.session.paste("hello"))
    try view.session.send("\r")

    #expect(try waitForScreen(view) { $0.contains("pasted:hello") })
}

@MainActor
@Test func multilinePasteIsRefusedUntilAllowed() throws {
    let view = try makeView(script: "sleep 5")
    defer { view.session.terminate() }

    // A newline would make the shell *run* the text rather than leave it on
    // the command line, so it needs confirmation.
    #expect(try view.session.paste("first\nsecond") == false)
    #expect(try view.session.paste("first\nsecond", allowUnsafe: true))
}

@MainActor
@Test func multilinePasteNeedsNoConfirmationUnderBracketedPaste() throws {
    let view = try makeView(script: "printf '\\033[?2004hready'; sleep 5")
    defer { view.session.terminate() }
    #expect(try waitForScreen(view) { $0.contains("ready") })

    #expect(try view.session.paste("first\nsecond"))
    #expect(try view.session.paste("first\u{1b}[201~\nsecond") == false)
}

/// The program echoes what it hears, made readable by `cat -v`.
@MainActor
@Test func aProgramThatAsksForMotionHearsHoversAndEveryButtonsDrag() throws {
    func heard(mode: Int, _ act: (TerminalView, (Int) -> NSPoint) -> Void) throws -> TerminalView {
        let view = try makeView(
            script: "stty raw -echo; printf '\\033[?\(mode)h\\033[?1006hready'; exec cat -v", columns: 40, rows: 6)
        #expect(try waitForScreen(view) { $0.contains("ready") })
        let cell = view.renderer.scaledCellSize
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let padding = CGFloat(view.renderer.options.padding)
        act(view) { column in
            NSPoint(
                x: (padding + CGFloat(column) * CGFloat(cell.width) + 2) / scale,
                y: view.bounds.height - (padding + 2) / scale)
        }
        // A press is reported in every mode, so once it is on screen
        // everything before it would be too.
        view.rightMouseDown(with: mouseEvent(type: .rightMouseDown, at: NSPoint(x: 9, y: view.bounds.height - 9)))
        #expect(try waitForScreen(view) { $0.contains("<2;") })
        return view
    }

    // A report is a button code, plus 32 for motion; 3 is no button.
    let every = try heard(mode: 1003) { view, point in
        view.mouseMoved(with: mouseEvent(type: .mouseMoved, at: point(3)))
        view.rightMouseDragged(with: mouseEvent(type: .rightMouseDragged, at: point(5)))
        view.otherMouseDragged(with: mouseEvent(type: .otherMouseDragged, at: point(7)))
    }
    defer { every.session.terminate() }
    #expect(try waitForScreen(every) { $0.contains("<35;4;") && $0.contains("<34;6;") && $0.contains("<33;8;") })

    // Mode 1002 is drags alone: a hover is not the program's business.
    let drags = try heard(mode: 1002) { view, point in
        view.mouseMoved(with: mouseEvent(type: .mouseMoved, at: point(3)))
        view.rightMouseDragged(with: mouseEvent(type: .rightMouseDragged, at: point(5)))
    }
    defer { drags.session.terminate() }
    #expect(try waitForScreen(drags) { $0.contains("<34;6;") && !$0.contains("<35;") })
}

private func mouseEvent(type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
    NSEvent.mouseEvent(
        with: type,
        location: point,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: 0,
        context: nil,
        eventNumber: 0,
        clickCount: 1,
        pressure: 1
    )!
}

// MARK: - Particles

@MainActor
@Test func aKeystrokeSparksWhenTheThemeHasTypingParticles() throws {
    let view = try makeView(script: "cat")
    defer { view.session.terminate() }
    view.apply(try stylesheet("particles.typing { count: 7; lifetime: 2; }"))
    let key = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false,
        keyCode: 0
    )!
    view.keyDown(with: key)
    #expect(view.renderer.liveParticles == 7)
    #expect(view.renderer.particlesAnimating)
}

@MainActor
@Test func runningACommandThrowsNoParticles() throws {
    let view = try makeView(script: "cat")
    defer { view.session.terminate() }
    view.apply(try stylesheet("particles.typing { count: 7; lifetime: 2; }"))
    let key = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
        keyCode: 36
    )!
    view.keyDown(with: key)
    view.receive([.command(.finished(exitCode: 0)), .command(.finished(exitCode: 1))], visible: true)
    #expect(view.renderer.liveParticles == 0)
}

// MARK: - Focus reporting

/// A program that shows what it reads: no line buffering and no echo, so the
/// tty adds nothing, and `cat -v` so an escape shows up as `^[` instead of
/// being acted on by the terminal.
private func focusListener(asking: Bool = true) -> String {
    let ask = asking ? "printf '\\033[?1004h'; " : ""
    return "stty -icanon -echo min 1; \(ask)printf 'ready\\n'; exec cat -uv"
}

/// Everything the listener has read. A sentinel goes in behind the reports, so
/// the answer cannot miss one that was still on its way, and "nothing arrived"
/// is an observation instead of a timeout.
@MainActor
private func heardByListener(_ view: TerminalView) throws -> String {
    try view.session.send("#")
    var heard = ""
    #expect(
        try waitForScreen(view) { screen in
            guard let start = screen.range(of: "ready"),
                let end = screen.range(of: "#", range: start.upperBound..<screen.endIndex)
            else { return false }
            heard = screen[start.upperBound..<end.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return true
        })
    return heard
}

@MainActor
private func makeListener(asking: Bool = true) throws -> TerminalView {
    let view = try makeView(script: focusListener(asking: asking))
    #expect(try waitForScreen(view) { $0.contains("ready") })
    return view
}

@MainActor
@Test func aProgramThatAskedHearsFocusComeAndGo() throws {
    let view = try makeListener()
    defer { view.session.terminate() }

    view.reportFocus(true)
    view.reportFocus(false)

    #expect(try heardByListener(view) == "^[[I^[[O")
}

@MainActor
@Test func aProgramThatDidNotAskHearsNothing() throws {
    let view = try makeListener(asking: false)
    defer { view.session.terminate() }

    view.reportFocus(true)
    view.reportFocus(false)

    #expect(try heardByListener(view) == "")
}

@MainActor
@Test func focusReportsAreNotRepeated() throws {
    // The window and the app both resign when the user leaves, and both come
    // back when they return, so every change arrives here twice.
    let view = try makeListener()
    defer { view.session.terminate() }

    view.reportFocus(false)  // A pane starts unfocused: this is no change.
    view.reportFocus(true)
    view.reportFocus(true)
    view.reportFocus(false)
    view.reportFocus(false)

    #expect(try heardByListener(view) == "^[[I^[[O")
}

@MainActor
@Test func theNextProgramIsToldEvenIfTheLastOneHeardTheSame() throws {
    // A program hears "lost" and quits while the user is away; they come back,
    // and the next program asks. When the user leaves again that program is
    // owed a "lost", though the last report on this pty was also a "lost".
    let view = try makeListener()
    defer { view.session.terminate() }

    view.reportFocus(true)
    view.reportFocus(false)
    view.session.withTerminal { $0.write("\u{1b}[?1004l") }
    view.reportFocus(true)
    view.session.withTerminal { $0.write("\u{1b}[?1004h") }
    view.reportFocus(false)

    #expect(try heardByListener(view) == "^[[I^[[O^[[O")
}

@MainActor
@Test func aRequestAlreadyToldOfAChangeIsNotToldAgain() throws {
    // The listener turned the mode on before printing "ready", and the
    // answer to that request is still waiting for the main actor when the
    // user arrives. The change has told the program; the answer must not
    // repeat it.
    let view = try makeListener()
    defer { view.session.terminate() }

    view.reportFocus(true)
    view.answerFocusReportingRequest()

    #expect(try heardByListener(view) == "^[[I")
}

/// A listener that turns focus reporting on when it reads `h` and off at `l`,
/// one byte at a time so a command takes effect before the next is read.
private let askingOnRequest = """
    stty -icanon -echo min 1; printf 'ready\\n'
    while c=$(dd bs=1 count=1 2>/dev/null); do
      case "$c" in
        h) printf '\\033[?1004h' ;;
        l) printf '\\033[?1004l' ;;
        *) printf '%s' "$c" | cat -v ;;
      esac
    done
    """

/// Waits without holding the main actor, so the view's main-actor hops run.
@MainActor
private func eventually(
    upTo timeout: TimeInterval = 5, _ condition: () throws -> Bool
) async throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() { return true }
        try await Task.sleep(for: .milliseconds(20))
    }
    return try condition()
}

@MainActor
private func screenText(_ view: TerminalView) throws -> String {
    var text = ""
    _ = try waitForScreen(view, upTo: 0) {
        text = $0
        return true
    }
    return text
}

@MainActor
@Test func aProgramThatAsksWhileTheUserIsAwayIsToldAtOnce() async throws {
    // The case Codex is in when it starts in a pane the user has left: no
    // change of focus is coming to tell it.
    let view = try makeView(script: askingOnRequest)
    defer { view.session.terminate() }
    #expect(try waitForScreen(view) { $0.contains("ready") })

    try view.session.send("h")

    #expect(try await eventually { try screenText(view).contains("^[[O") })
    #expect(try heardByListener(view) == "^[[O")
}

@MainActor
@Test func aProgramThatAsksWhileTheUserIsLookingIsToldSo() async throws {
    let view = try makeView(script: askingOnRequest)
    defer { view.session.terminate() }
    #expect(try waitForScreen(view) { $0.contains("ready") })
    view.reportFocus(true)  // Not asked yet: nothing goes out.

    try view.session.send("h")

    #expect(try await eventually { try screenText(view).contains("^[[I") })
    #expect(try heardByListener(view) == "^[[I")
}

@MainActor
@Test func askingAgainAfterTurningItOffIsAnsweredAgain() async throws {
    // A program restarting, as far as the terminal can tell.
    let view = try makeView(script: askingOnRequest)
    defer { view.session.terminate() }
    #expect(try waitForScreen(view) { $0.contains("ready") })

    try view.session.send("h")
    #expect(try await eventually { try screenText(view).contains("^[[O") })
    try view.session.send("l")
    #expect(try await eventually { view.session.focusReportingRequest == nil })
    try view.session.send("h")

    #expect(try await eventually { try screenText(view).contains("^[[O^[[O") })
    #expect(try heardByListener(view) == "^[[O^[[O")
}

@MainActor
@Test func gainingFirstResponderOutOfSightIsNotFocus() throws {
    // A window sets its first responder before it is key, and a pane focused
    // in a background window is not one the user is looking at.
    let view = try makeListener()
    defer { view.session.terminate() }

    #expect(view.becomeFirstResponder())

    #expect(try heardByListener(view) == "")
}

/// A pane in a real window that never goes on screen, because the responder
/// chain and the window's observers are what is under test. It reports as
/// focused to begin with: a test process cannot become the active app.
@MainActor
private func makeFocusedWindow() throws -> (TerminalWindow, TerminalView) {
    _ = NSApplication.shared
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", focusListener()]),
        size: PtySize(
            columns: 40, rows: 8,
            cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight
        )
    )
    let window = try TerminalWindow(
        title: "focus", session: session, glyphs: glyphs,
        options: TerminalRenderer.Options(),
        makePane: { _ in throw CocoaError(.featureUnsupported) }
    )
    let view = window.view
    #expect(window.window.firstResponder === view)
    #expect(try waitForScreen(view) { $0.contains("ready") })
    view.reportFocus(true)
    return (window, view)
}

@MainActor
@Test func losingFirstResponderIsLosingFocus() throws {
    let (window, view) = try makeFocusedWindow()
    defer { view.session.terminate() }

    window.window.makeFirstResponder(nil)

    #expect(try heardByListener(view) == "^[[I^[[O")
}

@MainActor
@Test func leavingTheWindowIsLosingFocus() throws {
    // AppKit sends no `resignFirstResponder` for this one.
    let (_, view) = try makeFocusedWindow()
    defer { view.session.terminate() }

    view.removeFromSuperview()

    #expect(try heardByListener(view) == "^[[I^[[O")
}

@MainActor
@Test func theWindowLosingKeyTellsItsFocusedPane() throws {
    let (window, view) = try makeFocusedWindow()
    defer { view.session.terminate() }

    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window.window)

    #expect(try heardByListener(view) == "^[[I^[[O")
}

@MainActor
@Test func theAppGoingToTheBackgroundTellsTheFocusedPane() throws {
    let (window, view) = try makeFocusedWindow()
    defer { view.session.terminate() }

    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window.window)

    #expect(try heardByListener(view) == "^[[I^[[O", "both fire on the way out; one report")
}

// MARK: - The wheel on the alternate screen

/// A wheel line as a mouse sends it: one notch, no precise deltas.
private func wheelNotch(up: Bool) throws -> NSEvent {
    let cg = try #require(
        CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
            wheel1: up ? 1 : -1, wheel2: 0, wheel3: 0))
    return try #require(NSEvent(cgEvent: cg))
}

@MainActor
@Test func theWheelOnTheAlternateScreenSendsArrowsAsKeys() throws {
    // A pager on the alternate screen, in application cursor mode (DECCKM),
    // as less and vim put the terminal: an arrow there is ESC O A, and a
    // program that reads keys by terminfo knows no other.
    let view = try makeView(
        script: "stty -icanon -echo min 1; printf '\\033[?1049h\\033[?1hready\\n'; exec cat -uv")
    defer { view.session.terminate() }
    #expect(try waitForScreen(view) { $0.contains("ready") })

    view.scrollWheel(with: try wheelNotch(up: true))
    view.scrollWheel(with: try wheelNotch(up: false))

    // Read first, so a failure says what was heard: a `try` inside the
    // expectation reports only the expression.
    let heard = try heardByListener(view)
    #expect(heard == "^[OA^[OB")
}

@MainActor
@Test func clickingThePlusOpensATabInFront() throws {
    let view = try makeView(script: "sleep 30")
    let opened = try makeView(script: "sleep 30")
    let window = TerminalWindow(title: "t", tree: .leaf(view), focusing: 0) { _ in opened }
    defer {
        view.session.terminate()
        opened.session.terminate()
        window.window.orderOut(nil)
    }
    let bar = window.host.tabBar
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    style.showWithSingleTab = true
    bar.style = style
    // A lone tab's bar is hidden until a theme is applied, and a hidden
    // bar draws nothing to click on.
    bar.isHidden = false
    bar.frame = CGRect(x: 0, y: 0, width: 200, height: 400)
    let rep = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
    bar.cacheDisplay(in: bar.bounds, to: rep)

    let tab = try #require(bar.frame(ofTab: 0))
    let plus = try #require(bar.layoutNewTab(after: [tab]))
    bar.mouseDown(
        with: try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: bar.convert(CGPoint(x: plus.midX, y: plus.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)))
    #expect(window.host.tabCount == 2)
    #expect(window.view === opened)
}
