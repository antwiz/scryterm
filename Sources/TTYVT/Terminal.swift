import GhosttyVt

/// A live terminal: the VT parser plus all screen, scrollback, cursor, style,
/// and mode state.
///
/// This owns no I/O. Bytes arrive via ``write(_:)`` from whatever is driving
/// the terminal -- a local pty, a remote stream, a replay -- and a renderer
/// reads the result through a ``RenderState``.
///
/// Not thread-safe. A renderer on another thread must hold the same lock the
/// writer holds for the duration of `RenderState.beginUpdate(from:)`.
public final class Terminal {
    /// The underlying C handle. Escape hatch for APIs the wrapper does not
    /// cover yet; prefer adding a method here over reaching for this.
    public let handle: GhosttyTerminal

    public private(set) var columns: Int
    public private(set) var rows: Int

    public init(columns: Int, rows: Int) throws {
        precondition(columns > 0 && rows > 0, "terminal must have a non-empty grid")
        precondition(
            columns <= Int(UInt16.max) && rows <= Int(UInt16.max),
            "grid dimensions are u16 in the C API"
        )

        var handle: GhosttyTerminal?
        try check(ghostty_terminal_new(nil, &handle, UInt16(columns), UInt16(rows)))
        guard let handle else { throw VTError.outOfMemory }

        self.handle = handle
        self.columns = columns
        self.rows = rows
        // One userdata pointer serves every callback the library makes, so
        // every handler lives in one box, set once for the terminal's life.
        _ = ghostty_terminal_set(
            handle, GHOSTTY_TERMINAL_OPT_USERDATA, callbacks.toOpaque()
        )
    }

    private let callbacks = Unmanaged.passRetained(Callbacks())

    private final class Callbacks {
        var write: (([UInt8]) -> Void)?
        var event: ((TerminalEvent) -> Void)?

        static func from(_ userdata: UnsafeMutableRawPointer?) -> Callbacks? {
            userdata.map { Unmanaged<Callbacks>.fromOpaque($0).takeUnretainedValue() }
        }
    }

    deinit {
        ghostty_terminal_free(handle)
        callbacks.release()
    }

    /// Installs the callback that receives bytes the terminal needs to send
    /// back to the program.
    ///
    /// This is not optional polish. Programs *ask* terminals questions --
    /// cursor position, device attributes, supported features, the current
    /// palette -- and block waiting for the answer. Without this callback the
    /// replies are generated and dropped, and anything that probes the
    /// terminal at startup either hangs or falls back to its dumbest mode.
    /// Pasting also streams through here.
    public func setWritePTYHandler(_ handler: (([UInt8]) -> Void)?) {
        callbacks.takeUnretainedValue().write = handler
        guard handler != nil else {
            _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_WRITE_PTY, nil)
            return
        }
        let callback: GhosttyTerminalWritePtyFn = { _, userdata, data, length in
            guard let data, length > 0 else { return }
            Callbacks.from(userdata)?.write?(
                Array(UnsafeBufferPointer(start: data, count: length))
            )
        }
        set(GHOSTTY_TERMINAL_OPT_WRITE_PTY, unsafeBitCast(callback, to: UnsafeRawPointer.self))
    }

    /// Installs the handler for everything a program says that is not screen
    /// content: bells, notifications, progress, program status, and the steps
    /// of shell commands.
    ///
    /// Called synchronously from inside ``write(_:)``, so whoever holds the
    /// terminal's lock holds it for the handler too: record the event and
    /// return. Passing nil unregisters every one of these callbacks, so a
    /// terminal nobody listens to pays nothing for them.
    public func setEventHandler(_ handler: ((TerminalEvent) -> Void)?) {
        callbacks.takeUnretainedValue().event = handler
        let options = [
            GHOSTTY_TERMINAL_OPT_BELL, GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION,
            GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT, GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS,
            GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, GHOSTTY_TERMINAL_OPT_PWD_CHANGED,
        ]
        guard handler != nil else {
            for option in options { _ = ghostty_terminal_set(handle, option, nil) }
            return
        }

        let bell: GhosttyTerminalBellFn = { _, userdata in
            Callbacks.from(userdata)?.event?(.bell)
        }
        let notification: GhosttyTerminalDesktopNotificationFn = { _, userdata, value in
            guard let value else { return }
            Callbacks.from(userdata)?.event?(.notification(
                title: String(copying: value.pointee.title),
                body: String(copying: value.pointee.body)
            ))
        }
        let progress: GhosttyTerminalProgressReportFn = { _, userdata, value in
            guard let value else { return }
            Callbacks.from(userdata)?.event?(.progress(.init(value.pointee)))
        }
        let status: GhosttyTerminalProgramStatusFn = { _, userdata, value in
            guard let value, let report = TerminalEvent.ProgramStatus(value.pointee) else {
                return
            }
            Callbacks.from(userdata)?.event?(.programStatus(report))
        }
        let prompt: GhosttyTerminalSemanticPromptFn = { _, userdata, value in
            guard let value, let step = TerminalEvent.CommandStep(value.pointee) else {
                return
            }
            Callbacks.from(userdata)?.event?(.command(step))
        }
        let pwd: GhosttyTerminalPwdChangedFn = { _, userdata in
            Callbacks.from(userdata)?.event?(.workingDirectoryChanged)
        }

        set(GHOSTTY_TERMINAL_OPT_BELL, unsafeBitCast(bell, to: UnsafeRawPointer.self))
        set(GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION,
            unsafeBitCast(notification, to: UnsafeRawPointer.self))
        set(GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT,
            unsafeBitCast(progress, to: UnsafeRawPointer.self))
        set(GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS,
            unsafeBitCast(status, to: UnsafeRawPointer.self))
        set(GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT,
            unsafeBitCast(prompt, to: UnsafeRawPointer.self))
        set(GHOSTTY_TERMINAL_OPT_PWD_CHANGED, unsafeBitCast(pwd, to: UnsafeRawPointer.self))
    }

    private func set(_ option: GhosttyTerminalOption, _ value: UnsafeRawPointer) {
        _ = ghostty_terminal_set(handle, option, value)
    }

    /// Feeds VT-encoded bytes through the parser.
    ///
    /// This cannot fail. Malformed input is logged inside the library and
    /// otherwise ignored, because terminal input is untrusted by definition
    /// and the priority is keeping state consistent.
    public func write(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
        ghostty_terminal_vt_write(
            handle,
            base.assumingMemoryBound(to: UInt8.self),
            bytes.count
        )
    }

    public func write(_ bytes: [UInt8]) {
        bytes.withUnsafeBytes { write($0) }
    }

    /// Convenience for tests and scripted input. Real input paths should use
    /// the byte overloads -- a pty read can split a UTF-8 sequence or an
    /// escape sequence across chunks, and the parser is built to handle that.
    public func write(_ string: String) {
        var copy = string
        copy.withUTF8 { write(UnsafeRawBufferPointer($0)) }
    }

    /// Resizes the grid, reflowing content.
    ///
    /// Cell pixel dimensions feed the in-band size reports (and `TIOCGWINSZ`
    /// consumers) that programs use for pixel-accurate drawing; pass the
    /// renderer's real cell metrics, not zeros.
    public func resize(
        columns: Int,
        rows: Int,
        cellWidthPx: Int,
        cellHeightPx: Int
    ) throws {
        precondition(columns > 0 && rows > 0, "terminal must have a non-empty grid")
        try check(ghostty_terminal_resize(
            handle,
            UInt16(columns),
            UInt16(rows),
            UInt32(cellWidthPx),
            UInt32(cellHeightPx)
        ))
        self.columns = columns
        self.rows = rows
    }

    /// The title a program set with OSC 0 or OSC 2, or nil if none.
    ///
    /// This is what a shell's prompt integration puts the running command or
    /// working directory into, so it is the right label for a tab. The string
    /// is borrowed and only valid until the next mutating call, so it is
    /// copied out immediately.
    public var title: String? {
        var value = GhosttyString()
        guard ghostty_terminal_get(
            handle, GHOSTTY_TERMINAL_DATA_TITLE, &value
        ) == GHOSTTY_SUCCESS, let pointer = value.ptr, value.len > 0
        else { return nil }
        return String(
            decoding: UnsafeRawBufferPointer(start: pointer, count: value.len),
            as: UTF8.self
        )
    }

    /// The cursor's column and row in the active area, from the top-left.
    public var cursorPosition: (column: Int, row: Int) {
        var x: UInt16 = 0
        var y: UInt16 = 0
        _ = ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x)
        _ = ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return (Int(x), Int(y))
    }

    /// The working directory a program reported with OSC 7, or nil.
    public var workingDirectory: String? {
        var value = GhosttyString()
        guard ghostty_terminal_get(
            handle, GHOSTTY_TERMINAL_DATA_PWD, &value
        ) == GHOSTTY_SUCCESS, let pointer = value.ptr, value.len > 0
        else { return nil }
        return String(
            decoding: UnsafeRawBufferPointer(start: pointer, count: value.len),
            as: UTF8.self
        )
    }

    /// Whether a program has asked to receive mouse events.
    ///
    /// When true, clicks and scrolling belong to the program -- that is how
    /// vim's mouse mode and tmux's pane selection work -- and the terminal
    /// must not interpret them as scrollback or selection.
    public var isMouseTrackingEnabled: Bool {
        var value = false
        guard ghostty_terminal_get(
            handle, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &value
        ) == GHOSTTY_SUCCESS else { return false }
        return value
    }

    /// Whether the alternate screen is active.
    ///
    /// The alternate screen has no scrollback, so a scroll gesture there is
    /// conventionally translated into arrow keys for pagers that do not ask
    /// for mouse events.
    public var isAlternateScreen: Bool {
        var value = GhosttyTerminalScreen(rawValue: 0)
        guard ghostty_terminal_get(
            handle, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &value
        ) == GHOSTTY_SUCCESS else { return false }
        return value == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// Replaces the terminal's default colours and its 256-colour palette.
    ///
    /// The palette is what a program addresses when it asks for "red", so
    /// setting it here is what lets a theme change what red means without
    /// overriding anything a program explicitly chose.
    public func setDefaultColors(
        background: GhosttyColorRgb,
        foreground: GhosttyColorRgb,
        cursor: GhosttyColorRgb?,
        palette ansi: [GhosttyColorRgb]
    ) {
        var background = background
        _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &background)
        var foreground = foreground
        _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &foreground)
        if var cursor {
            _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor)
        }

        guard !ansi.isEmpty else { return }
        // The palette is set as a whole 256 entries; a theme names the first
        // sixteen and the rest keep the standard cube and greyscale ramp.
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        ghostty_color_palette_default(&palette)
        for (index, color) in ansi.prefix(16).enumerated() { palette[index] = color }
        palette.withUnsafeMutableBufferPointer { buffer in
            _ = ghostty_terminal_set(
                handle, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, buffer.baseAddress
            )
        }
    }

    /// Full reset (RIS).
    public func reset() { ghostty_terminal_reset(handle) }

    /// Where to move the viewport.
    public enum Scroll: Sendable {
        /// The top of the scrollback.
        case top
        /// The bottom, i.e. the active area.
        case bottom
        /// Relative, in rows. Negative scrolls back into scrollback.
        case delta(Int)
        /// An absolute row offset from the top of the scrollable area, in the
        /// same row space as `GHOSTTY_TERMINAL_DATA_SCROLLBAR`'s offset, so a
        /// scrollbar position round-trips through here.
        case row(Int)

        fileprivate var cValue: GhosttyTerminalScrollViewport {
            var behavior = GhosttyTerminalScrollViewport()
            switch self {
            case .top:
                behavior.tag = GHOSTTY_SCROLL_VIEWPORT_TOP
            case .bottom:
                behavior.tag = GHOSTTY_SCROLL_VIEWPORT_BOTTOM
            case .delta(let rows):
                behavior.tag = GHOSTTY_SCROLL_VIEWPORT_DELTA
                behavior.value.delta = rows
            case .row(let offset):
                behavior.tag = GHOSTTY_SCROLL_VIEWPORT_ROW
                behavior.value.row = offset
            }
            return behavior
        }
    }

    /// Moves the viewport. A no-op on the alternate screen, which has no
    /// scrollback to move through.
    public func scrollViewport(_ scroll: Scroll) {
        ghostty_terminal_scroll_viewport(handle, scroll.cValue)
    }
}
