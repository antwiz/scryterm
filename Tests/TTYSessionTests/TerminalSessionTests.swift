import Dispatch
import Foundation
import TTYPty
import TTYSession
import TTYVT
import Testing

/// Reads the visible grid out of a session the way a renderer would.
private func frame(_ session: TerminalSession) throws -> [String] {
    let state = try RenderState()
    try session.withTerminal { try state.update(from: $0) }

    let scratch = UnsafeMutableRawBufferPointer.allocate(byteCount: 64, alignment: 1)
    defer { scratch.deallocate() }

    var lines: [String] = []
    try state.forEachRow { row in
        var line = ""
        try row.forEachCell { cell in
            guard cell.graphemeCount > 0 else {
                line += " "
                return
            }
            let length = try cell.graphemeUTF8(into: scratch)
            line += String(
                decoding: UnsafeRawBufferPointer(rebasing: scratch[0..<length]),
                as: UTF8.self
            )
        }
        lines.append(line)
    }
    return lines
}

/// Starts a session and waits until `condition` holds, polling the terminal.
/// Returns false on timeout.
@discardableResult
private func wait(
    upTo timeout: TimeInterval = 5,
    for condition: () throws -> Bool
) throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() { return true }
        Thread.sleep(forTimeInterval: 0.02)
    }
    return try condition()
}

private let size = PtySize(columns: 40, rows: 6, cellWidthPx: 8, cellHeightPx: 17)

@Test func outputLandsInTheTerminal() throws {
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "printf 'in the grid'"]),
        size: size
    )
    defer { session.terminate() }

    #expect(try wait { try frame(session).first?.hasPrefix("in the grid") == true })
}

@Test func outputAppliedCallbackFires() throws {
    let applied = DispatchSemaphore(value: 0)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "printf hi"]),
        size: size,
        onOutputApplied: { applied.signal() }
    )
    defer { session.terminate() }

    #expect(applied.wait(timeout: .now() + 5) == .success)
    // The callback runs after the bytes are in the terminal, not before, so
    // the grid is already readable when it fires.
    #expect(try frame(session).first?.hasPrefix("hi") == true)
}

@Test func sendReachesTheProgramAndItsEchoLandsInTheGrid() throws {
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "read line; printf 'saw:%s' \"$line\""]),
        size: size
    )
    defer { session.terminate() }

    // Wait for the read to be pending, then type.
    Thread.sleep(forTimeInterval: 0.3)
    try session.send("pong\n")

    #expect(try wait { try frame(session).contains { $0.contains("saw:pong") } })
}

@Test func sessionTracksItsExit() throws {
    let exited = DispatchSemaphore(value: 0)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "exit 5"]),
        size: size,
        onExit: { _ in exited.signal() }
    )

    #expect(exited.wait(timeout: .now() + 5) == .success)
    #expect(session.exit == .exited(code: 5))
}

@Test func resizeUpdatesTheTerminalTheTtyAndTheReportedSize() throws {
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 10"]),
        size: size
    )
    defer { session.terminate() }

    let resized = PtySize(columns: 24, rows: 4, cellWidthPx: 9, cellHeightPx: 18)
    try session.resize(resized, cellWidthPx: 9, cellHeightPx: 18)

    #expect(session.size == resized)
    session.withTerminal { terminal in
        #expect(terminal.columns == 24)
        #expect(terminal.rows == 4)
    }
    #expect(try session.process.pty.size().columns == 24)

    let lines = try frame(session)
    #expect(lines.count == 4)
    #expect(lines.allSatisfy { $0.count == 24 })
}

@Test func anInBandSizeReportAgreesWithTheTty() throws {
    // A program that enabled mode 2048 hears of a resize twice: the report
    // libghostty-vt sends, and the tty it may ask on reading it. The tty is
    // resized first so the two never disagree.
    let program = #"""
        import os, re, sys, tty
        tty.setraw(0)
        os.write(1, b"\x1b[?2048h")
        seen = b""
        while seen.count(b"t") < 2:
            seen += os.read(0, 64)
        rows, cols = map(int, re.findall(rb"\x1b\[48;(\d+);(\d+);", seen)[-1])
        real = os.get_terminal_size(0)
        os.write(1, b"report %dx%d tty %dx%d\r\n" % (cols, rows, real.columns, real.lines))
        """#
    let session = try TerminalSession(
        .init(executable: "/usr/bin/python3", arguments: ["/usr/bin/python3", "-I", "-c", program]),
        size: size
    )
    defer { session.terminate() }
    Thread.sleep(forTimeInterval: 0.5)
    try session.resize(
        PtySize(columns: 52, rows: 9, cellWidthPx: 8, cellHeightPx: 17), cellWidthPx: 8, cellHeightPx: 17)
    #expect(try wait { try frame(session).joined().contains("report 52x9 tty 52x9") })
}

@Test func programSeesTheResizedGrid() throws {
    // The whole path: resize reflows the terminal, the tty reports the new
    // geometry, SIGWINCH wakes the program, and what it then prints lands in
    // a grid that is already the right shape.
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: [
                "/bin/sh", "-c",
                """
                trap 'printf "now:%sx%s" "$(tput cols)" "$(tput lines)"' WINCH
                sleep 10 &
                wait
                """,
            ]),
        size: size
    )
    defer { session.terminate() }

    Thread.sleep(forTimeInterval: 0.4)
    try session.resize(
        PtySize(columns: 31, rows: 5, cellWidthPx: 8, cellHeightPx: 17),
        cellWidthPx: 8,
        cellHeightPx: 17
    )

    #expect(try wait { try frame(session).contains { $0.contains("now:31x5") } })
}

@Test func concurrentReadsAndWritesDoNotCorruptTheTerminal() throws {
    // A program writing continuously while a renderer snapshots as fast as it
    // can. Any missing lock shows up here as a crash or malformed frame, not
    // as a wrong assertion.
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: [
                "/bin/sh", "-c",
                "i=0; while [ $i -lt 400 ]; do printf 'line %s\\r\\n' $i; i=$((i+1)); done",
            ]),
        size: PtySize(columns: 40, rows: 10, cellWidthPx: 8, cellHeightPx: 17)
    )
    defer { session.terminate() }

    let state = try RenderState()
    for _ in 0..<300 {
        try session.withTerminal { try state.beginUpdate(from: $0) }
        try state.endUpdate()
        var rows = 0
        try state.forEachRow { _ in rows += 1 }
        #expect(rows == 10)
        try state.markClean()
    }

    #expect(try wait { try frame(session).contains { $0.contains("line 399") } })
}

// MARK: - Events

@Test func eventsFromARealProgramReachTheHandler() async throws {
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: ["/bin/sh", "-c", "sleep 0.3; printf '\\a'; printf '\\033]9;hello\\007'; sleep 1"]),
        size: PtySize(columns: 40, rows: 5, cellWidthPx: 8, cellHeightPx: 16)
    )
    defer { session.terminate() }
    let received = EventLog()
    session.setEventHandler { received.append($0) }

    for _ in 0..<40 where received.events.count < 2 {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(received.events.contains(.bell))
    #expect(received.events.contains(.notification(title: "", body: "hello")))
    #expect(session.takeOutputActivity())
    #expect(!session.takeOutputActivity(), "taking it clears it")
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [TerminalEvent] = []
    var events: [TerminalEvent] { lock.withLock { stored } }
    func append(_ batch: [TerminalEvent]) { lock.withLock { stored += batch } }
}

@Test func eventsBeforeAHandlerIsSetAreKeptForIt() async throws {
    // A session starts before the view that listens to it exists; what a
    // program says in its first moments must not be lost.
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "printf '\\a'; sleep 1"]),
        size: PtySize(columns: 40, rows: 5, cellWidthPx: 8, cellHeightPx: 16)
    )
    defer { session.terminate() }
    try await Task.sleep(for: .milliseconds(400))

    let received = EventLog()
    session.setEventHandler { received.append($0) }
    #expect(received.events == [.bell])
}

@Test func theAgentStatusScriptReportsThroughTheTerminal() async throws {
    // Hooks run with their output captured; the script has to find the
    // terminal itself, and say something the terminal accepts.
    let script = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("scripts/agents/scry-status").path
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: [
                "/bin/sh", "-c",
                "sleep 0.2; '\(script)' blocked permission claude-code 'Run: ls -la?' >/dev/null; "
                    + "'\(script)' done '' claude-code </dev/null >/dev/null; '\(script)' bogus; sleep 1",
            ]),
        size: PtySize(columns: 40, rows: 5, cellWidthPx: 8, cellHeightPx: 16)
    )
    defer { session.terminate() }
    let received = EventLog()
    session.setEventHandler { received.append($0) }
    for _ in 0..<40 where received.events.count < 2 {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(
        received.events == [
            .programStatus(.init(state: .blocked, need: .permission, app: "claude-code", message: "Run: ls -la?")),
            .programStatus(.init(state: .done, app: "claude-code")),
        ])
}

/// Counts calls from the read queue.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func increment() { lock.withLock { _value += 1 } }
}

@Test func turningFocusReportingOnIsARequestEachTime() throws {
    // Asking again while it is on is not a new request; turning it off and on
    // is. The sleeps keep each change in its own read: the mode is checked
    // after each batch of output, not each sequence.
    let script = """
        sleep 0.3; printf '\\033[?1004h'; sleep 0.2; printf '\\033[?1004h'; sleep 0.2
        printf '\\033[?1004l'; sleep 0.2; printf '\\033[?1004h'; sleep 0.2; printf done; sleep 30
        """
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]), size: size
    )
    defer { session.terminate() }
    let requests = Counter()
    session.setFocusReportingRequestedHandler { requests.increment() }
    #expect(session.focusReportingRequest == nil)

    #expect(try wait { try frame(session).first?.hasPrefix("done") == true })
    #expect(requests.value == 2)
    #expect(session.focusReportingRequest == 2)
}

@Test func aHandlerSetAfterTheRequestHearsItAtOnce() throws {
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: ["/bin/sh", "-c", "printf '\\033[?1004hasked'; sleep 30"]),
        size: size
    )
    defer { session.terminate() }
    #expect(try wait { try frame(session).first?.hasPrefix("asked") == true })

    let requests = Counter()
    session.setFocusReportingRequestedHandler { requests.increment() }
    #expect(requests.value == 1)
}

/// A shell or editor may ask for the background on its first line, to pick
/// a light or dark scheme. It must hear the theme's colours, which go on the
/// terminal before the program starts.
@Test func aProgramsFirstColourQueryHearsTheConfiguredColours() throws {
    let session = try TerminalSession(
        .init(
            executable: "/bin/sh",
            arguments: ["/bin/sh", "-c", "stty -icanon -echo min 1; printf '\\033]11;?\\007'; exec cat -uv"]),
        size: size,
        configure: {
            $0.setDefaultColors(
                background: RGB(r: 0x12, g: 0x34, b: 0x56), foreground: RGB(r: 0xEE, g: 0xEE, b: 0xEE),
                cursor: nil, palette: [], generate: false)
        }
    )
    defer { session.terminate() }

    #expect(try wait { try frame(session).contains { $0.contains("rgb:1212/3434/5656") } })
}
