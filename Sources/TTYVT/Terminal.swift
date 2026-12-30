internal import GhosttyVt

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
    /// The underlying C handle. Internal: every call into libghostty-vt is
    /// made in this module, so a pin bump breaks one target. An API the
    /// wrapper does not cover gets a method here.
    let handle: GhosttyTerminal

    public private(set) var columns: Int
    public private(set) var rows: Int

    /// - Parameters:
    ///   - cellWidthPx: one cell's width in device pixels, for the size
    ///     reports programs ask for. Zero when unknown, which keeps the
    ///     terminal from answering them until ``resize`` says.
    public init(columns: Int, rows: Int, cellWidthPx: Int = 0, cellHeightPx: Int = 0) throws {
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
        set(GHOSTTY_TERMINAL_OPT_USERDATA, callbacks.toOpaque())
        // Programs ask whether the terminal is light or dark (CSI ? 996 n)
        // to pick their own theme. The answer follows the background set in
        // `setDefaultColors`.
        let scheme: GhosttyTerminalColorSchemeFn = { _, userdata, out in
            guard let box = Callbacks.from(userdata), let out else { return false }
            out.pointee = box.scheme
            return true
        }
        setCallback(GHOSTTY_TERMINAL_OPT_COLOR_SCHEME, scheme)
        // Programs ask for the size in-band too: XTWINOPS (CSI 14/16/18 t),
        // and mode 2048, which reports at once when a program enables it.
        // libghostty-vt sends the report a resize triggers itself; these two
        // it asks of us, and the answer is the geometry `resize` recorded.
        // Without it a program that asks waits for a reply that never comes.
        callbacks.takeUnretainedValue().geometry = Self.geometry(
            columns: columns, rows: rows, cellWidthPx: cellWidthPx, cellHeightPx: cellHeightPx)
        let size: GhosttyTerminalSizeFn = { _, userdata, out in
            guard let geometry = Callbacks.from(userdata)?.geometry, let out else { return false }
            out.pointee = geometry
            return true
        }
        setCallback(GHOSTTY_TERMINAL_OPT_SIZE, size)
    }

    /// What a size report says, or nil while the cell size is unknown: a
    /// program told its cells are zero pixels wide would divide by it.
    private static func geometry(
        columns: Int, rows: Int, cellWidthPx: Int, cellHeightPx: Int
    ) -> GhosttySizeReportSize? {
        guard cellWidthPx > 0, cellHeightPx > 0 else { return nil }
        return GhosttySizeReportSize(
            rows: UInt16(clamping: rows), columns: UInt16(clamping: columns),
            cell_width: UInt32(clamping: cellWidthPx), cell_height: UInt32(clamping: cellHeightPx))
    }

    let callbacks = Unmanaged.passRetained(Callbacks())

    final class Callbacks {
        var write: (([UInt8]) -> Void)?
        var event: ((TerminalEvent) -> Void)?
        var hold: ((Bool) -> Void)?
        var scheme = GHOSTTY_COLOR_SCHEME_DARK
        var geometry: GhosttySizeReportSize?
        /// The commands kept for `recentCommands`, while `keepCommands` is on.
        var commands: CommandLog?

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
        guard handler != nil else { return set(GHOSTTY_TERMINAL_OPT_WRITE_PTY, nil) }
        let callback: GhosttyTerminalWritePtyFn = { _, userdata, data, length in
            guard let data, length > 0 else { return }
            Callbacks.from(userdata)?.write?(
                Array(UnsafeBufferPointer(start: data, count: length))
            )
        }
        setCallback(GHOSTTY_TERMINAL_OPT_WRITE_PTY, callback)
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
            GHOSTTY_TERMINAL_OPT_PWD_CHANGED,
        ]
        installPromptCallback()
        guard handler != nil else {
            for option in options { set(option, nil) }
            return
        }

        let bell: GhosttyTerminalBellFn = { _, userdata in
            Callbacks.from(userdata)?.event?(.bell)
        }
        let notification: GhosttyTerminalDesktopNotificationFn = { _, userdata, value in
            guard let value else { return }
            Callbacks.from(userdata)?.event?(
                .notification(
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
        let pwd: GhosttyTerminalPwdChangedFn = { _, userdata in
            Callbacks.from(userdata)?.event?(.workingDirectoryChanged)
        }

        setCallback(GHOSTTY_TERMINAL_OPT_BELL, bell)
        setCallback(GHOSTTY_TERMINAL_OPT_DESKTOP_NOTIFICATION, notification)
        setCallback(GHOSTTY_TERMINAL_OPT_PROGRESS_REPORT, progress)
        setCallback(GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS, status)
        setCallback(GHOSTTY_TERMINAL_OPT_PWD_CHANGED, pwd)
    }

    /// Installs the semantic-prompt callback (OSC 133) while anything wants
    /// it -- the event handler, or the kept commands -- and removes it once
    /// nothing does.
    func installPromptCallback() {
        let box = callbacks.takeUnretainedValue()
        guard box.event != nil || box.commands != nil else {
            return set(GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, nil)
        }
        let prompt: GhosttyTerminalSemanticPromptFn = { terminal, userdata, value in
            guard let value, let box = Callbacks.from(userdata),
                let step = TerminalEvent.CommandStep(value.pointee)
            else { return }
            if let terminal { box.commands?.note(step, in: terminal) }
            box.event?(.command(step))
        }
        setCallback(GHOSTTY_TERMINAL_OPT_SEMANTIC_PROMPT, prompt)
    }

    /// Installs the handler for render holds: a program asking for the screen
    /// to stay as it is while it redraws (synchronized output, mode 2026),
    /// and letting go.
    ///
    /// Called synchronously from inside ``write(_:)``, or ``resize``, which
    /// always ends a hold. When one begins the terminal holds exactly the
    /// frame the program wants left on screen -- nothing after it has been
    /// parsed, even from the same write -- so that is the moment to capture
    /// it. Checking the mode before each frame instead leaves up whatever was
    /// drawn last, and misses every frame of a program that lets go and takes
    /// hold again between two of ours.
    public func setRenderHoldHandler(_ handler: ((_ held: Bool) -> Void)?) {
        callbacks.takeUnretainedValue().hold = handler
        guard handler != nil else { return set(GHOSTTY_TERMINAL_OPT_RENDER_HOLD, nil) }
        let callback: GhosttyTerminalRenderHoldFn = { _, userdata, held in
            Callbacks.from(userdata)?.hold?(held)
        }
        setCallback(GHOSTTY_TERMINAL_OPT_RENDER_HOLD, callback)
    }

    /// Ends a hold the program has not: the terminal has no clock, so a
    /// program that crashed holding the screen would freeze it for good.
    /// Does not call the hold handler.
    public func endRenderHold() { set(.synchronizedOutput, false) }

    /// Sets an option, or restores its default for nil. Every option the
    /// wrapper sets is one the pinned library knows, with a value of the
    /// type it takes, so a refusal is a programming error (`expect`).
    func set(_ option: GhosttyTerminalOption, _ value: UnsafeRawPointer?) {
        expect(ghostty_terminal_set(handle, option, value))
    }

    /// Installs a C callback. The library takes a function pointer through
    /// the same `const void *` as every other option's value.
    private func setCallback<Function>(_ option: GhosttyTerminalOption, _ function: Function) {
        precondition(MemoryLayout<Function>.size == MemoryLayout<UnsafeRawPointer>.size, "not a C function pointer")
        set(option, unsafeBitCast(function, to: UnsafeRawPointer.self))
    }

    /// Feeds VT-encoded bytes through the parser.
    ///
    /// This cannot fail. Malformed input is logged inside the library and
    /// otherwise ignored, because terminal input is untrusted by definition
    /// and the priority is keeping state consistent.
    public func write(_ bytes: UnsafeRawBufferPointer) {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
        ghostty_terminal_vt_write(handle, base.assumingMemoryBound(to: UInt8.self), bytes.count)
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
    /// renderer's real cell metrics, not zeros. A program that enabled mode
    /// 2048 is sent its report from inside this call, through the write
    /// handler, so the tty must already have the new size.
    public func resize(
        columns: Int,
        rows: Int,
        cellWidthPx: Int,
        cellHeightPx: Int
    ) throws {
        precondition(columns > 0 && rows > 0, "terminal must have a non-empty grid")
        precondition(
            columns <= Int(UInt16.max) && rows <= Int(UInt16.max), "grid dimensions are u16 in the C API")
        try check(
            ghostty_terminal_resize(
                handle, UInt16(columns), UInt16(rows), UInt32(clamping: cellWidthPx),
                UInt32(clamping: cellHeightPx)))
        self.columns = columns
        self.rows = rows
        callbacks.takeUnretainedValue().geometry = Self.geometry(
            columns: columns, rows: rows, cellWidthPx: cellWidthPx, cellHeightPx: cellHeightPx)
    }

    /// The title a program set with OSC 0 or OSC 2, or nil if none.
    ///
    /// This is what a shell's prompt integration puts the running command or
    /// working directory into, so it is the right label for a tab. The string
    /// is borrowed and only valid until the next mutating call, so it is
    /// copied out immediately.
    public var title: String? { string(GHOSTTY_TERMINAL_DATA_TITLE) }

    /// The cursor's column and row in the active area, from the top-left.
    public var cursorPosition: (column: Int, row: Int) {
        var x: UInt16 = 0
        var y: UInt16 = 0
        expect(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x))
        expect(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y))
        return (Int(x), Int(y))
    }

    /// The working directory a program reported with OSC 7, or nil.
    public var workingDirectory: String? { string(GHOSTTY_TERMINAL_DATA_PWD) }

    /// A borrowed string the terminal holds, copied out at once; nil when it
    /// is empty, which is how the library says none was set.
    private func string(_ data: GhosttyTerminalData) -> String? {
        var value = GhosttyString()
        guard hasValue(ghostty_terminal_get(handle, data, &value)) else { return nil }
        let string = String(copying: value)
        return string.isEmpty ? nil : string
    }

    /// Whether a program has asked to receive mouse events.
    ///
    /// When true, clicks and scrolling belong to the program -- that is how
    /// vim's mouse mode and tmux's pane selection work -- and the terminal
    /// must not interpret them as scrollback or selection.
    public var isMouseTrackingEnabled: Bool {
        var value = false
        expect(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &value))
        return value
    }

    /// Whether the alternate screen is active.
    ///
    /// The alternate screen has no scrollback, so a scroll gesture there is
    /// conventionally translated into arrow keys for pagers that do not ask
    /// for mouse events.
    public var isAlternateScreen: Bool {
        var value = GhosttyTerminalScreen(rawValue: 0)
        expect(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &value))
        return value == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
    }

    /// Replaces the terminal's default colours and its 256-colour palette.
    ///
    /// The palette is what a program addresses when it asks for "red", so
    /// setting it here is what lets a theme change what red means without
    /// overriding anything a program explicitly chose.
    ///
    /// - Parameter generate: derive entries 16-255 -- the colour cube and
    ///   the grey ramp -- from the first sixteen and the default colours,
    ///   rather than keeping xterm's. xterm's clash with nearly every theme
    ///   and run the wrong way on a light one, and TUIs that use the cube
    ///   (or a 256-colour fallback for truecolor) look out of place.
    public func setDefaultColors(
        background: RGB,
        foreground: RGB,
        cursor: RGB?,
        palette ansi: [RGB],
        generate: Bool = true
    ) {
        var background = background.c
        set(GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &background)
        var foreground = foreground.c
        set(GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &foreground)
        if var cursor = cursor?.c { set(GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor) }
        setColorScheme(
            ghostty_color_perceived_luminance(&background) > 0.5
                ? GHOSTTY_COLOR_SCHEME_LIGHT : GHOSTTY_COLOR_SCHEME_DARK
        )

        guard !ansi.isEmpty || generate else { return }
        // The palette is set as a whole 256 entries; a theme names the first
        // sixteen.
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(), count: 256)
        ghostty_color_palette_default(&palette)
        for (index, color) in ansi.prefix(16).enumerated() { palette[index] = color.c }
        if generate {
            // Not harmonious: a light theme's cube still runs dark to light,
            // because programs pick index 16 for black and 231 for white.
            ghostty_color_palette_generate(palette, nil, &background, &foreground, false, &palette)
        }
        palette.withUnsafeBufferPointer { set(GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, $0.baseAddress) }
    }

    /// Whether the terminal reports itself light or dark.
    public var isLight: Bool {
        callbacks.takeUnretainedValue().scheme == GHOSTTY_COLOR_SCHEME_LIGHT
    }

    /// Records the scheme, and tells a program that asked to be told
    /// (mode 2031) when it changes -- a theme switch should restyle a
    /// running TUI, not only the next one.
    private func setColorScheme(_ scheme: GhosttyColorScheme) {
        let box = callbacks.takeUnretainedValue()
        guard box.scheme != scheme else { return }
        box.scheme = scheme
        guard isEnabled(.colorSchemeReports), let write = box.write else { return }
        guard
            let report = encodeGrowing(
                capacity: 16,
                { out, written in
                    ghostty_color_scheme_report_encode(scheme, out.baseAddress, out.count, &written)
                })
        else { return }
        write(report)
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
        /// By prompts the shell marked (OSC 133;A), from the top of the
        /// viewport. Negative goes back. Nothing moves when none is marked.
        case prompt(Int)

        fileprivate var cValue: GhosttyTerminalScrollViewport {
            var behavior = GhosttyTerminalScrollViewport()
            switch self {
            case .top:
                behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP
            case .bottom:
                behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM
            case .delta(let rows):
                behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA
                behavior.value.delta = rows
            case .row(let offset):
                behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_ROW
                behavior.value.row = offset
            case .prompt(let count):
                behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA_PROMPT
                behavior.value.delta_prompt = count
            }
            return behavior
        }
    }

    /// Moves the viewport. A no-op on the alternate screen, which has no
    /// scrollback to move through.
    public func scrollViewport(_ scroll: Scroll) {
        expect(ghostty_terminal_scroll_viewport(handle, scroll.cValue))
    }
}
