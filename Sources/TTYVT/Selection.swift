import GhosttyVt

extension Terminal {
    /// A reference to a cell in the active screen.
    ///
    /// Grid refs, rather than coordinates, are what the selection APIs speak:
    /// a ref survives scrolling, so a selection stays anchored to its text as
    /// the screen moves under it.
    public func gridRef(column: Int, row: Int) throws -> GhosttyGridRef {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_VIEWPORT
        point.value.coordinate = GhosttyPointCoordinate(
            x: UInt16(clamping: max(0, column)), y: UInt32(max(0, row))
        )

        var ref = GhosttyGridRef()
        ref.size = MemoryLayout<GhosttyGridRef>.size
        try check(ghostty_terminal_grid_ref(handle, point, &ref))
        return ref
    }

    /// The current selection, if any.
    public var selection: GhosttySelection? {
        get {
            var value = GhosttySelection()
            value.size = MemoryLayout<GhosttySelection>.size
            let result = ghostty_terminal_get(
                handle, GHOSTTY_TERMINAL_DATA_SELECTION, &value
            )
            guard (try? checkOptional(result)) == true else { return nil }
            return value
        }
        set {
            if var value = newValue {
                _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, &value)
            } else {
                _ = ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, nil)
            }
        }
    }

    public var hasSelection: Bool { selection != nil }

    public func clearSelection() { selection = nil }

    /// Selects the word under `ref`, as a double click does.
    public func selectWord(at ref: GhosttyGridRef) throws -> GhosttySelection? {
        var result = GhosttySelection()
        result.size = MemoryLayout<GhosttySelection>.size
        var options = GhosttyTerminalSelectWordOptions()
        options.size = MemoryLayout<GhosttyTerminalSelectWordOptions>.size
        options.ref = ref
        let status = ghostty_terminal_select_word(handle, &options, &result)
        guard try checkOptional(status) else { return nil }
        return result
    }

    /// Selects the line under `ref`, as a triple click does.
    public func selectLine(at ref: GhosttyGridRef) throws -> GhosttySelection? {
        var result = GhosttySelection()
        result.size = MemoryLayout<GhosttySelection>.size
        var options = GhosttyTerminalSelectLineOptions()
        options.size = MemoryLayout<GhosttyTerminalSelectLineOptions>.size
        options.ref = ref
        let status = ghostty_terminal_select_line(handle, &options, &result)
        guard try checkOptional(status) else { return nil }
        return result
    }

    /// Selects everything, scrollback included.
    public func selectAll() throws -> GhosttySelection? {
        var result = GhosttySelection()
        result.size = MemoryLayout<GhosttySelection>.size
        let status = ghostty_terminal_select_all(handle, &result)
        guard try checkOptional(status) else { return nil }
        return result
    }

    /// The text covered by `selection`, or by the current selection.
    ///
    /// - Parameter trim: drop trailing whitespace from each line, which is
    ///   what a person copying a terminal almost always wants -- a grid pads
    ///   every row to full width and pasting that padding is noise.
    public func selectedText(
        _ selection: GhosttySelection? = nil,
        trim: Bool = true
    ) throws -> String? {
        guard var target = selection ?? self.selection else { return nil }

        var options = GhosttyTerminalSelectionFormatOptions()
        options.size = MemoryLayout<GhosttyTerminalSelectionFormatOptions>.size
        options.emit = GHOSTTY_FORMATTER_FORMAT_PLAIN
        options.trim = trim

        var buffer: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = withUnsafePointer(to: &target) { pointer -> GhosttyResult in
            options.selection = pointer
            return ghostty_terminal_selection_format_alloc(
                handle, nil, options, &buffer, &length
            )
        }
        guard try checkOptional(status), let buffer else { return nil }
        defer { ghostty_free(nil, buffer, length) }

        guard length > 0 else { return nil }
        return String(
            decoding: UnsafeRawBufferPointer(start: buffer, count: length), as: UTF8.self
        )
    }

    /// Whether a DEC mode is currently set.
    public func isModeEnabled(_ mode: GhosttyMode) -> Bool {
        var value = GhosttyTerminalModeConfig()
        value.mode = mode
        guard
            ghostty_terminal_get(
                handle, GHOSTTY_TERMINAL_DATA_MODE, &value
            ) == GHOSTTY_SUCCESS
        else { return false }
        return value.value
    }

    /// Whether the program wrapped pastes in bracketed-paste markers, so it
    /// can tell pasted text from typed text.
    ///
    /// The mode constants are C macros over an inline constructor, and macros
    /// do not reach Swift -- hence the literal. 2004 is DECSET bracketed paste.
    public var isBracketedPasteEnabled: Bool {
        isModeEnabled(ghostty_mode_new(2004, false))
    }
}

/// Encodes text for pasting into a terminal.
public enum Paste {
    /// Whether text is safe to paste without confirmation.
    ///
    /// Unsafe means it contains a newline, so a shell would *run* it rather
    /// than leave it on the command line -- the classic trick of hiding a
    /// command in something that looks like one line of copied text.
    public static func isSafe(_ text: String) -> Bool {
        var copy = text
        return copy.withUTF8 { buffer in
            guard let base = buffer.baseAddress else { return true }
            return base.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                ghostty_paste_is_safe($0, buffer.count)
            }
        }
    }

    /// Encodes text for the pty, wrapping it in bracketed-paste markers when
    /// the program asked for them and stripping bytes that are never safe.
    public static func encode(_ text: String, bracketed: Bool) throws -> [UInt8] {
        var source = Array(text.utf8).map { CChar(bitPattern: $0) }
        // Bracketed markers plus any escaping mean the result can exceed the
        // input, so ask for the required size rather than guessing.
        var required = 0
        _ = source.withUnsafeMutableBufferPointer { input in
            ghostty_paste_encode(
                input.baseAddress, input.count, bracketed, nil, 0, &required
            )
        }

        var output = [CChar](repeating: 0, count: max(required, source.count * 2 + 16))
        var written = 0
        let status = source.withUnsafeMutableBufferPointer { input in
            output.withUnsafeMutableBufferPointer { out in
                ghostty_paste_encode(
                    input.baseAddress, input.count, bracketed,
                    out.baseAddress, out.count, &written
                )
            }
        }
        try check(status)
        return output[0..<written].map { UInt8(bitPattern: $0) }
    }
}
