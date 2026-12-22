internal import GhosttyVt

extension Terminal {
    /// The primary screen and its scrollback as VT sequences: text with its
    /// colours and attributes, which written into a fresh terminal draws it
    /// again. For keeping a pane's history across a restart.
    ///
    /// Soft-wrapped lines come out whole, so they wrap again at whatever width
    /// the new terminal has. Modes, the palette, the cursor and the title are
    /// left out: they belonged to programs that will not be running.
    ///
    /// The formatter reads only the active screen, so while a full-screen
    /// program has the alternate one the terminal is copied through a
    /// snapshot, the copy is sent back to the primary screen, and that is
    /// read instead -- the shell's history, not the editor that covers it.
    public func primaryScreenHistory() throws -> [UInt8] {
        guard isAlternateScreen else { return try Self.format(handle) }

        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        try check(ghostty_snapshot_encode_alloc(handle, nil, &bytes, &length))
        defer { ghostty_free(nil, bytes, length) }

        var decoder: GhosttySnapshotDecoder?
        try check(ghostty_snapshot_decoder_new_buf(nil, &decoder, bytes, length))
        defer { ghostty_snapshot_decoder_free(decoder) }
        var copy: GhosttyTerminal?
        try check(ghostty_snapshot_decoder_decode(decoder, &copy))
        guard let copy else { throw VTError.outOfMemory }
        defer { ghostty_terminal_free(copy) }

        // Leave the alternate screen, every way a program may have entered it.
        let leave = Array("\u{1b}[?1049l\u{1b}[?1047l\u{1b}[?47l".utf8)
        leave.withUnsafeBufferPointer { ghostty_terminal_vt_write(copy, $0.baseAddress, $0.count) }
        return try Self.format(copy)
    }

    /// The last `rows` rows of the primary screen and its scrollback, as
    /// ``primaryScreenHistory()`` gives the whole of it; nil while a
    /// full-screen program covers them. For saving a pane while it is in
    /// use: reading holds the terminal's lock and uncompresses what it
    /// reads, so it takes the end and leaves the rest alone.
    public func recentHistory(rows: Int) throws -> [UInt8]? {
        guard !isAlternateScreen else { return nil }
        let total = totalRows
        guard total > rows else { return try Self.format(handle) }
        let start = try screenRef(GhosttyPointCoordinate(x: 0, y: UInt32(clamping: total - rows)))
        let end = try screenRef(
            GhosttyPointCoordinate(x: UInt16(clamping: columns - 1), y: UInt32(clamping: total - 1)))
        return try Self.format(handle, selection: GhosttySelection(start: start, end: end, rectangle: false))
    }

    /// What the terminal shows, as plain text: the active screen and its
    /// scrollback, soft-wrapped lines whole, trailing blanks trimmed. What a
    /// program reading a pane wants -- the words, not the colours.
    public func text() throws -> String {
        String(decoding: try Self.format(handle, as: GHOSTTY_FORMATTER_FORMAT_PLAIN), as: UTF8.self)
    }

    /// Runs the library's formatter over a terminal's active screen, or one
    /// selection of it.
    ///
    /// A new formatter restores the palette, the style and the cursor's
    /// hyperlink by default. Nothing here wants those -- they belonged to
    /// programs that will not be running -- so the extras are always cleared.
    static func format(
        _ terminal: GhosttyTerminal, as emit: GhosttyFormatterFormat = GHOSTTY_FORMATTER_FORMAT_VT,
        unwrap: Bool = true, trim: Bool = true, selection: GhosttySelection? = nil
    ) throws -> [UInt8] {
        var formatter: GhosttyFormatter?
        try check(ghostty_formatter_terminal_new(nil, &formatter, terminal))
        guard let formatter else { throw VTError.outOfMemory }
        defer { ghostty_formatter_free(formatter) }

        var emit = emit
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EMIT, &emit))
        var unwrap = unwrap
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_UNWRAP, &unwrap))
        var trim = trim
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_TRIM, &trim))
        var extras: GhosttyFormatterExtras = 0
        try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_EXTRAS, &extras))
        if var selection {
            try check(ghostty_formatter_set(formatter, GHOSTTY_FORMATTER_OPT_SELECTION, &selection))
        }

        var bytes: UnsafeMutablePointer<UInt8>?
        var length = 0
        try check(ghostty_formatter_format_alloc(formatter, nil, &bytes, &length))
        defer { ghostty_free(nil, bytes, length) }
        guard let bytes else { return [] }
        return Array(UnsafeBufferPointer(start: bytes, count: length))
    }
}
