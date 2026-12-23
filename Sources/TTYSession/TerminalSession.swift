import Dispatch
import Foundation
import TTYPty
import TTYVT

/// A running program, its pty, and the terminal state its output produces.
///
/// This exists to own one piece of discipline: the terminal is mutated by the
/// pty's read queue and read by a renderer on another thread, so every access
/// goes through a lock. ``withTerminal(_:)`` is the only way in, which makes
/// the rule impossible to forget.
///
/// A renderer's frame looks like this, holding the lock only for the half of
/// the update that needs the terminal:
///
/// ```swift
/// try session.withTerminal { try renderState.beginUpdate(from: $0) }
/// try renderState.endUpdate()   // no lock held; the reader may run again
/// ```
public final class TerminalSession: @unchecked Sendable {
    /// Guards `terminal`. Hold times are microseconds and nothing inside
    /// waits on I/O: the terminal's replies are queued by the pty, never
    /// waited for.
    private let terminalLock = TerminalLock()
    private let terminal: Terminal

    /// The child process and its pty.
    public private(set) var process: PtyProcess!

    private let stateLock = NSLock()
    private var _size: PtySize
    private var _exit: PtyProcess.Exit?

    /// Called after each batch of output has been applied to the terminal, on
    /// the pty's read queue. A renderer uses this to schedule a frame rather
    /// than polling.
    ///
    /// Settable because a view is built after its session: it needs the
    /// session's size to lay itself out, so it cannot be handed to the
    /// initializer.
    private let handlerLock = NSLock()
    private var _onOutputApplied: (@Sendable () -> Void)?
    private var onOutputApplied: (@Sendable () -> Void)? {
        handlerLock.withLock { _onOutputApplied }
    }

    /// Replaces the output-applied handler. Safe to call while output is
    /// arriving.
    public func setOutputAppliedHandler(_ handler: (@Sendable () -> Void)?) {
        handlerLock.withLock { _onOutputApplied = handler }
    }

    private var _onExit: (@Sendable (PtyProcess.Exit) -> Void)?

    /// How many times a program has turned focus reporting (mode 1004) on,
    /// and whether it is on now. Guarded by the terminal lock.
    private var focusReportingRequests = 0
    private var isFocusReporting = false
    private var _onFocusReportingRequested: (@Sendable () -> Void)?

    /// Installs the handler for a program turning on focus reporting, called
    /// on the read queue once the lock is released.
    ///
    /// libghostty-vt reports no mode changes, and the embedder owes a program
    /// the current focus the moment it asks: one that asks while the user is
    /// away otherwise believes it has focus. So the mode is checked after
    /// each batch of output, which is the only thing that can turn it on.
    /// If it is already on, the handler is called at once -- a program can
    /// ask before the view listening for it exists.
    public func setFocusReportingRequestedHandler(_ handler: (@Sendable () -> Void)?) {
        handlerLock.withLock { _onFocusReportingRequested = handler }
        if focusReportingRequest != nil { handler?() }
    }

    /// The program's request for focus reports in force, or nil when there
    /// is none. Each time the mode turns on it is a new request with a new
    /// number, so a reply can be matched to the request it answers.
    public var focusReportingRequest: Int? {
        withTerminal { terminal in
            terminal.isFocusReportingEnabled ? focusReportingRequests : nil
        }
    }

    /// Notes whether the last write turned focus reporting on. Called under
    /// the terminal lock.
    private func noteFocusReportingMode() -> Bool {
        let enabled = terminal.isFocusReportingEnabled
        defer { isFocusReporting = enabled }
        guard enabled, !isFocusReporting else { return false }
        focusReportingRequests += 1
        return true
    }

    /// About 48,000 lines at 120 columns, and an allowance per pane: with
    /// history compressed while a pane is idle, a full one holds about 2 MB.
    public static let defaultScrollbackLimit = 50_000_000

    private var compressor: ScrollbackCompressor!

    /// Says history may have been touched by something other than output --
    /// scrolled to, searched -- so what it uncompressed is compressed again.
    public func noteHistoryRead() { compressor.wake() }

    /// Installs the handler for render holds, called under the terminal lock:
    /// on the read queue as output is parsed, or from a resize.
    public func setRenderHoldHandler(_ handler: ((Terminal, _ held: Bool) -> Void)?) {
        withTerminal { terminal in
            guard let handler else { return terminal.setRenderHoldHandler(nil) }
            terminal.setRenderHoldHandler { [unowned terminal] held in handler(terminal, held) }
            // A program can take hold before the view that draws it exists.
            if terminal.isRenderHeld { handler(terminal, true) }
        }
    }

    private let events = EventBuffer()

    /// Installs the handler for what programs say besides screen content:
    /// bells, notifications, progress, program status, command steps.
    ///
    /// The terminal raises these from inside a write, under the terminal
    /// lock, on the read queue. They are buffered there and handed over once
    /// the lock is released, in batches, still on the read queue -- so a
    /// handler that hops to the main thread never holds up the program's
    /// output. Events raised before a handler is set are kept for it -- a
    /// session starts before the view that listens to it exists.
    public func setEventHandler(_ handler: (@Sendable ([TerminalEvent]) -> Void)?) {
        events.setHandler(handler)
    }

    /// Whether any output arrived since the last call. Polled, not pushed:
    /// "a background pane printed something" is worth knowing within a
    /// second, not worth a main-thread hop for every read.
    public func takeOutputActivity() -> Bool {
        events.takeOutput()
    }

    /// A count that moves whenever output arrives, for a reader that only
    /// wants to look again once something was printed -- without taking
    /// the activity flag `takeOutputActivity` hands the tab bar.
    public var outputGeneration: Int { events.generation }

    /// Replaces the exit handler, or installs one after the fact.
    ///
    /// Settable for the same reason as the output handler: a pane container
    /// needs to know when a program ends so it can collapse the pane, and it
    /// only has the session once the session exists. If the program has
    /// already exited, the handler is called immediately rather than never --
    /// a short-lived command can be gone before anyone observes it.
    public func setExitHandler(_ handler: (@Sendable (PtyProcess.Exit) -> Void)?) {
        let alreadyExited = stateLock.withLock { _exit }
        handlerLock.withLock { _onExit = handler }
        if let alreadyExited, let handler { handler(alreadyExited) }
    }

    /// Starts `configuration` on a pty sized to `size`.
    ///
    /// - Parameters:
    ///   - history: written into the terminal before the program starts, so
    ///     it sits above the program's first output: a restored pane's
    ///     scrollback. Written before any handler is installed, so nothing in
    ///     it is answered to the new program or raised as an event.
    ///   - scrollbackLimit: bytes of history to keep, uncompressed.
    ///   - configure: runs on the terminal before the program starts, for
    ///     what a program may ask about on its first line: a shell that
    ///     queries the background colour must hear the theme's, not the
    ///     library's default. Before any handler, so it sends no report.
    ///   - onOutputApplied: invoked on one of the pty's queues once output has
    ///     been written into the terminal. Do minimal work here -- set a flag,
    ///     signal a display link -- because it runs on the I/O path.
    public init(
        _ configuration: PtyProcess.Configuration,
        size: PtySize,
        history: [UInt8]? = nil,
        scrollbackLimit: Int = TerminalSession.defaultScrollbackLimit,
        configure: ((Terminal) -> Void)? = nil,
        onOutputApplied: (@Sendable () -> Void)? = nil,
        onExit: (@Sendable (PtyProcess.Exit) -> Void)? = nil
    ) throws {
        // The tty carries the whole grid's pixels; the terminal wants a cell's.
        self.terminal = try Terminal(
            columns: size.columns, rows: size.rows,
            cellWidthPx: size.widthPx / max(1, size.columns),
            cellHeightPx: size.heightPx / max(1, size.rows))
        self._size = size
        self._onOutputApplied = onOutputApplied
        // Before the history, which is cut to whatever the limit is.
        terminal.setScrollbackLimit(bytes: scrollbackLimit)
        if let history { terminal.write(history) }
        configure?(terminal)
        compressor = ScrollbackCompressor(terminal: terminal, lock: terminalLock)

        // Replies the terminal generates -- cursor position reports, device
        // attributes, paste -- go straight back to the program. Without this
        // anything that probes the terminal at startup hangs or degrades.
        //
        // Set before the process starts: a shell can query on its first line.
        let ptyBox = PtyBox()
        terminal.setWritePTYHandler { bytes in
            ptyBox.write(bytes)
        }
        let events = self.events
        terminal.setEventHandler { events.record($0) }

        // The handlers below capture self before `process` is assigned, so
        // they must tolerate being called during init. They only touch the
        // terminal and the locks, both of which are already live.
        self.process = try PtyProcess(
            configuration,
            size: size,
            onOutput: { [weak self] bytes in
                guard let self else { return }
                self.terminalLock.lock()
                self.terminal.write(bytes)
                let requested = self.noteFocusReportingMode()
                self.terminalLock.unlock()
                self.compressor.wake()
                self.events.noteOutput()
                self.events.flush()
                if requested {
                    self.handlerLock.withLock { self._onFocusReportingRequested }?()
                }
                self.onOutputApplied?()
            },
            onExit: { [weak self] exit in
                self?.stateLock.withLock { self?._exit = exit }
                onExit?(exit)
                self?.handlerLock.withLock { self?._onExit }?(exit)
            }
        )
        ptyBox.attach(process.pty)
    }

    /// Collects terminal events raised during a write until the terminal lock
    /// is released. Its own object, because the terminal's handler is
    /// installed before the session finishes initializing.
    private final class EventBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: [TerminalEvent] = []
        private var handler: (@Sendable ([TerminalEvent]) -> Void)?
        private var hadOutput = false
        private var outputs = 0

        func setHandler(_ handler: (@Sendable ([TerminalEvent]) -> Void)?) {
            lock.withLock {
                self.handler = handler
                if handler == nil { pending.removeAll() }
            }
            // Whatever arrived before anyone was listening.
            flush()
        }

        func record(_ event: TerminalEvent) {
            lock.withLock {
                // Bounded: a program can emit events faster than anyone
                // could care about them, and the newest are the ones that
                // matter. Kept even with no handler yet, up to the bound.
                if pending.count >= 1024 { pending.removeFirst() }
                pending.append(event)
            }
        }

        func noteOutput() {
            lock.withLock {
                hadOutput = true
                outputs &+= 1
            }
        }

        var generation: Int { lock.withLock { outputs } }

        func takeOutput() -> Bool {
            lock.withLock {
                defer { hadOutput = false }
                return hadOutput
            }
        }

        func flush() {
            let (batch, handler) = lock.withLock { () -> ([TerminalEvent], (@Sendable ([TerminalEvent]) -> Void)?) in
                // With nobody listening yet, keep them for whoever arrives.
                guard let handler = self.handler else { return ([], nil) }
                defer { pending.removeAll(keepingCapacity: true) }
                return (pending, handler)
            }
            guard !batch.isEmpty, let handler else { return }
            handler(batch)
        }
    }

    /// Holds the pty for the write-pty callback, which is installed before
    /// the process exists.
    private final class PtyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var pty: Pty?

        func attach(_ pty: Pty) {
            lock.withLock { self.pty = pty }
        }

        func write(_ bytes: [UInt8]) {
            let pty = lock.withLock { self.pty }
            try? pty?.write(bytes)
        }
    }

    /// Copies the current selection's text, or nil when nothing is selected.
    public func selectedText() -> String? {
        withTerminal { try? $0.selectedText() }
    }

    /// Pastes text as the program expects it: wrapped in bracketed-paste
    /// markers when it asked for them, with bytes that are never safe removed.
    ///
    /// - Parameter allowUnsafe: without bracketed paste, text containing a
    ///   newline would be *run* by a shell rather than left on the command
    ///   line, which is the classic way a command gets hidden in something
    ///   that looks like one copied line. Callers confirm with the user
    ///   before passing true.
    /// - Returns: false when the text was rejected as unsafe.
    @discardableResult
    public func paste(_ text: String, allowUnsafe: Bool = false) throws -> Bool {
        // Read once, so the text is judged by the mode it is sent under.
        let bracketed = withTerminal { $0.isBracketedPasteEnabled }
        guard allowUnsafe || Paste.isSafe(text, bracketed: bracketed) else { return false }
        try send(Paste.encode(text, bracketed: bracketed))
        return true
    }

    /// Runs `body` with exclusive access to the terminal.
    ///
    /// Keep it short: the pty's reader blocks for the duration, so a slow body
    /// applies backpressure to the program's output.
    public func withTerminal<T>(_ body: (Terminal) throws -> T) rethrows -> T {
        terminalLock.lock()
        defer { terminalLock.unlock() }
        return try body(terminal)
    }

    /// Sends bytes to the program, as typing would.
    ///
    /// Input goes to the pty, never to the terminal: the program echoes what
    /// it wants echoed, and pre-painting keystrokes locally is what makes a
    /// terminal show text that a password prompt meant to hide.
    public func send(_ bytes: [UInt8]) throws {
        try process.pty.write(bytes)
    }

    public func send(_ string: String) throws {
        try process.pty.write(string)
    }

    /// The size last applied to both the tty and the terminal.
    public var size: PtySize {
        stateLock.withLock { _size }
    }

    /// How the child exited, or nil while it is still running.
    public var exit: PtyProcess.Exit? {
        stateLock.withLock { _exit }
    }

    /// Resizes the terminal and the tty together, in the order libghostty-vt
    /// expects of an embedder (`Termio.resize` in its source).
    ///
    /// Both happen under the terminal lock, which the pty reader takes to
    /// parse output: the tty's ioctl sends SIGWINCH at once, and the redraw
    /// it provokes must not be parsed against the old grid. The tty goes
    /// first because resizing the terminal is what sends a mode 2048 report,
    /// and a program reading that report and then asking the tty must hear
    /// the same size twice.
    public func resize(_ size: PtySize, cellWidthPx: Int, cellHeightPx: Int) throws {
        try withTerminal { terminal in
            try process.setSize(size)
            try terminal.resize(
                columns: size.columns,
                rows: size.rows,
                cellWidthPx: cellWidthPx,
                cellHeightPx: cellHeightPx
            )
        }
        stateLock.withLock { _size = size }
        // A reflow reads all of the history back.
        compressor.wake()
    }

    /// Asks the program to stop, then stops caring.
    public func terminate() {
        process.terminate()
    }
}
