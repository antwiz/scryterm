import Dispatch
import Foundation
import Testing

@testable import TTYPty

/// Runs a shell command on a pty and returns everything it wrote plus how it
/// exited. Waits on the exit signal rather than sleeping, so a fast command
/// does not cost the timeout.
private func run(
    _ script: String,
    shell: String = "/bin/sh",
    size: PtySize = PtySize(columns: 80, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
    timeout: TimeInterval = 10,
    once ready: String? = nil,
    beforeExit: (@Sendable (PtyProcess) -> Void)? = nil
) throws -> (output: String, exit: PtyProcess.Exit?) {
    let collected = Collected()
    let finished = DispatchSemaphore(value: 0)

    let process = try PtyProcess(
        .init(executable: shell, arguments: [shell, "-c", script]),
        size: size,
        onOutput: { collected.append($0) },
        onExit: { exit in
            collected.setExit(exit)
            finished.signal()
        }
    )

    // What the script prints once its trap is set: a fixed wait is a guess.
    if let ready { #expect(eventually { collected.text.contains(ready) }, "never printed \(ready)") }
    beforeExit?(process)
    _ = finished.wait(timeout: .now() + timeout)
    return (collected.text, collected.exit)
}

/// Accumulates output arriving on the pty's read queue.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []
    private var _exit: PtyProcess.Exit?

    func append(_ buffer: UnsafeRawBufferPointer) {
        lock.withLock { bytes.append(contentsOf: buffer) }
    }

    func setExit(_ exit: PtyProcess.Exit) {
        lock.withLock { _exit = exit }
    }

    var text: String {
        lock.withLock { String(decoding: bytes, as: UTF8.self) }
    }

    var exit: PtyProcess.Exit? {
        lock.withLock { _exit }
    }
}

@Test func ptyAllocatesWithTheRequestedSize() throws {
    let pty = try Pty(size: PtySize(columns: 132, rows: 43, widthPx: 1056, heightPx: 731))
    defer { pty.close() }

    let size = try pty.size()
    #expect(size.columns == 132)
    #expect(size.rows == 43)
    #expect(size.widthPx == 1056)
    #expect(size.heightPx == 731)
    #expect(pty.slavePath.hasPrefix("/dev/"))
}

@Test func ptyHoldsTheSlaveUntilReleased() throws {
    // The window-size ioctls fail on a master with no slave open, so a pty
    // that reports its size is a pty whose slave is still held here.
    let pty = try Pty(size: PtySize(columns: 20, rows: 5))
    defer { pty.close() }

    #expect(pty.slaveFD != nil)
    #expect(throws: Never.self) { _ = try pty.size() }

    pty.releaseSlave()
    #expect(pty.slaveFD == nil)
    // Idempotent: a double release must not close an unrelated descriptor
    // that the process has since been handed.
    pty.releaseSlave()
    #expect(pty.slaveFD == nil)
}

@Test func ptyResizeRoundTrips() throws {
    let pty = try Pty(size: PtySize(columns: 80, rows: 24))
    defer { pty.close() }

    try pty.setSize(PtySize(columns: 100, rows: 30, cellWidthPx: 9, cellHeightPx: 18))
    let size = try pty.size()
    #expect(size.columns == 100)
    #expect(size.rows == 30)
    #expect(size.widthPx == 900)
    #expect(size.heightPx == 540)
}

@Test func closedPtyRejectsUse() throws {
    let pty = try Pty(size: PtySize(columns: 20, rows: 5))
    pty.close()

    #expect(throws: PtyError.closed) { try pty.setSize(PtySize(columns: 1, rows: 1)) }
    #expect(throws: PtyError.closed) { try pty.write("x") }
}

@Test func childOutputIsDeliveredAndExitCodeCaptured() throws {
    let result = try run("printf 'hello'; exit 7")
    #expect(result.output.contains("hello"))
    #expect(result.exit == .exited(code: 7))
}

@Test(arguments: ["/bin/sh", "/bin/zsh"])
func childGetsAControllingTerminal(shell: String) throws {
    // /dev/tty opens only for a process that has a controlling terminal, and
    // opening it never acquires one. `tty` is no test: it names stdin's
    // device, controlling or not. zsh is here because it opens the tty with
    // O_NOCTTY and so never claims one itself; /bin/sh (bash) does, which
    // hid a child spawned with none for as long as only sh was tested.
    let result = try run(": </dev/tty && printf controlling || printf none", shell: shell)
    #expect(result.output.contains("controlling"))
    #expect(result.exit == .exited(code: 0))
}

@Test func childSeesTheWindowSize() throws {
    let result = try run(
        "printf '%sx%s' \"$(tput cols)\" \"$(tput lines)\"",
        size: PtySize(columns: 97, rows: 31, cellWidthPx: 8, cellHeightPx: 17)
    )
    #expect(result.output.contains("97x31"))
}

@Test func childSeesTermAndNoStaleGeometryInTheEnvironment() throws {
    // COLUMNS and LINES are stripped because a stale value would contradict
    // the real tty, and some programs trust the environment over the ioctl.
    let result = try run("printf 'TERM=%s COLUMNS=[%s] LINES=[%s]' \"$TERM\" \"$COLUMNS\" \"$LINES\"")
    #expect(result.output.contains("TERM=xterm-256color"))
    let identity = try run("printf '%s %s' \"$COLORTERM\" \"$TERM_PROGRAM\"")
    #expect(identity.output.contains("truecolor scry"))
    #expect(result.output.contains("COLUMNS=[]"))
    #expect(result.output.contains("LINES=[]"))
}

@Test(arguments: ["/bin/sh", "/bin/zsh"])
func resizeDeliversSigwinchToTheChild(shell: String) throws {
    // The child reports the size it sees after being woken by SIGWINCH. This
    // covers the whole path: ioctl on the master, signal to the foreground
    // process group, ioctl by the child. The kernel signals only a tty's
    // own session, so a child without a controlling terminal never hears.
    let result = try run(
        """
        trap 'printf "resized:%s" "$(stty size)"; exit 0' WINCH
        printf 'ready'
        sleep 5 &
        wait
        """,
        shell: shell,
        once: "ready",
        beforeExit: { process in
            try? process.setSize(
                PtySize(columns: 120, rows: 40, cellWidthPx: 8, cellHeightPx: 17)
            )
        }
    )
    #expect(result.output.contains("ready"))
    #expect(result.output.contains("resized:40 120"))
}

@Test(arguments: ["/bin/sh", "/bin/zsh"])
func controlCInterruptsTheForegroundJob(shell: String) throws {
    // ^C becomes SIGINT in the line discipline, for the tty's foreground
    // process group -- which exists only in the session the tty controls.
    let result = try run(
        """
        trap 'printf interrupted; exit 0' INT
        printf 'ready'
        sleep 5 &
        wait
        """,
        shell: shell,
        once: "ready",
        beforeExit: { process in
            try? process.pty.write([0x03])
        }
    )
    #expect(result.output.contains("interrupted"))
}

@Test func signalReachesTheChildsProcessGroup() throws {
    let result = try run(
        "sleep 30",
        beforeExit: { process in
            Thread.sleep(forTimeInterval: 0.3)
            process.terminate()
        }
    )
    #expect(result.exit == .signaled(signal: SIGTERM))
}

@Test func inputWrittenToThePtyReachesTheChild() throws {
    let result = try run(
        "read line; printf 'got:%s' \"$line\"",
        beforeExit: { process in
            Thread.sleep(forTimeInterval: 0.3)
            try? process.pty.write("ping\n")
        }
    )
    #expect(result.output.contains("got:ping"))
}

/// A program that is not reading leaves the tty full. A write must not wait
/// for it -- replies are written under the terminal lock -- and must not
/// drop what it could not deliver yet.
@Test func aWriteToAFullTtyQueuesRatherThanWaits() throws {
    let count = 20_000
    let took = Took()
    let result = try run(
        // Raw, so the line discipline neither edits nor discards; asleep,
        // so the tty fills long before anyone reads it.
        "stty raw -echo; sleep 1; head -c \(count) | wc -c | tr -d ' '",
        beforeExit: { process in
            Thread.sleep(forTimeInterval: 0.3)
            let start = Date()
            try? process.pty.write([UInt8](repeating: UInt8(ascii: "x"), count: count))
            took.set(Date().timeIntervalSince(start))
        }
    )
    #expect(result.output.contains("\(count)"))
    #expect(try #require(took.value) < 0.25)
}

/// A pty that is closed with bytes still waiting drops them and refuses
/// more, rather than writing to whatever file reuses its descriptor.
@Test func closingDropsWhatWasWaiting() throws {
    let pty = try Pty(size: PtySize(columns: 20, rows: 5))
    // Nobody ever opens the slave for reading, so the tty fills.
    try pty.write([UInt8](repeating: 0x61, count: 64 * 1024))
    pty.close()
    #expect(throws: PtyError.closed) { try pty.write("x") }
    #expect(pty.foregroundProcessGroup == nil)
}

private final class Took: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: TimeInterval?
    func set(_ value: TimeInterval) { lock.withLock { _value = value } }
    var value: TimeInterval? { lock.withLock { _value } }
}

@Test func largeOutputIsDeliveredWhole() throws {
    // Exceeds both the pty buffer and the reader's 64 KiB buffer, so this
    // covers the drain loop across many reads.
    let count = 200_000
    let result = try run("printf 'x%.0s' $(seq 1 \(count))", timeout: 30)
    let xs = result.output.filter { $0 == "x" }.count
    #expect(xs == count)
    #expect(result.exit == .exited(code: 0))
}

@Test func outputSlowToHandleArrivesWholeInOrderAndBeforeTheExit() throws {
    let collected = Collected()
    let atExit = Collected()
    let finished = DispatchSemaphore(value: 0)
    let process = try PtyProcess(
        .init(executable: "/usr/bin/seq", arguments: ["seq", "1", "120000"]),
        size: PtySize(columns: 80, rows: 24),
        onOutput: {
            usleep(UInt32(max(1, $0.count / 100)))
            collected.append($0)
        },
        onExit: { exit in
            Array(collected.text.utf8).withUnsafeBytes { atExit.append($0) }
            atExit.setExit(exit)
            finished.signal()
        }
    )
    #expect(finished.wait(timeout: .now() + 60) == .success)
    #expect(atExit.exit == .exited(code: 0))
    // The kernel turns a newline into a return and a newline, and when its
    // buffer fills between the two it sends the return again.
    let text = atExit.text.replacingOccurrences(of: "\r\r\n", with: "\r\n")
    #expect(text == (1...120_000).map { "\($0)\r\n" }.joined())
    withExtendedLifetime(process) {}
}

@Test func anExitIsReportedOverAProgramStillPrinting() throws {
    // The shell goes and what it started prints on, holding the tty open.
    let result = try run("trap '' HUP; yes & sleep 0.2; exit 3", timeout: 10)
    #expect(result.exit == .exited(code: 3))
}

@Test func aPaneClosedInFullFlowLetsGoOfItsChild() throws {
    let collected = Collected()
    var process: PtyProcess? = try PtyProcess(
        .init(executable: "/usr/bin/yes", arguments: ["yes"]),
        size: PtySize(columns: 80, rows: 24),
        onOutput: {
            usleep(UInt32(max(1, $0.count / 100)))
            collected.append($0)
        },
        onExit: { _ in }
    )
    let pid = try #require(process?.pid)
    #expect(eventually { collected.text.utf8.count > 600_000 })
    process = nil
    #expect(eventually { isReaped(pid) })
}

@Test func theForegroundProcessesWorkingDirectoryIsReadable() async throws {
    let process = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "cd /tmp && exec sleep 5"]),
        size: PtySize(columns: 40, rows: 5, cellWidthPx: 8, cellHeightPx: 16),
        onOutput: { _ in }, onExit: { _ in }
    )
    defer { process.terminate() }
    var directory: String?
    for _ in 0..<40 {
        directory = process.workingDirectory
        if directory?.hasSuffix("/tmp") == true { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    // /tmp is a symlink to /private/tmp; the kernel reports the real path.
    #expect(directory == "/private/tmp")
}

@Test func aChildsLocaleIsOneThatExists() {
    #expect(PtyProcess.utf8Locale(for: "en_US") == "en_US.UTF-8")
    // A region override in the system's identifier is not part of a POSIX name.
    #expect(PtyProcess.utf8Locale(for: "en_GB@rg=frzzzz") == "en_GB.UTF-8")
    // Nor does every system locale have a POSIX one.
    #expect(PtyProcess.utf8Locale(for: "en_001") == "en_US.UTF-8")
}

/// Polls `condition` until it holds or `timeout` passes: a child takes a
/// moment to fork and take the foreground.
private func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.02)
    }
    return condition()
}

@Test func aShellWaitingForInputRunsNoForegroundProgram() throws {
    // `read` is a builtin: the shell is its own foreground job, as at a prompt.
    let printed = DispatchSemaphore(value: 0)
    let process = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "echo up; read line"]),
        size: PtySize(columns: 80, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
        onOutput: { _ in printed.signal() }, onExit: { _ in }
    )
    defer { process.terminate() }
    #expect(printed.wait(timeout: .now() + 5) == .success)
    #expect(process.foregroundProgram == nil)
}

@Test func aJobTheShellStartedIsTheForegroundProgram() throws {
    // With job control on, the shell puts what it runs in a process group of
    // its own and hands it the terminal, exactly as at an interactive prompt.
    let process = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "set -m; sleep 5"]),
        size: PtySize(columns: 80, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
        onOutput: { _ in }, onExit: { _ in }
    )
    defer { process.terminate() }
    #expect(eventually { process.foregroundProgram == "sleep" })
}

/// Whether a process is gone and reaped: a zombie still takes a signal.
/// Never `waitpid`, which would reap it here and hide what is being tested.
private func isReaped(_ pid: pid_t) -> Bool {
    Darwin.kill(pid, 0) != 0 && errno == ESRCH
}

/// Closing a pane signals its child and lets go of it at once.
@Test(arguments: ["read line", "exit 0", "trap '' TERM HUP; sleep 1"])
func aChildLetGoOfIsStillReaped(script: String) throws {
    var process: PtyProcess? = try PtyProcess(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
        size: PtySize(columns: 80, rows: 24, cellWidthPx: 8, cellHeightPx: 17),
        onOutput: { _ in }, onExit: { _ in }
    )
    let pid = try #require(process?.pid)
    process?.terminate()
    process = nil
    #expect(eventually { isReaped(pid) })
}
