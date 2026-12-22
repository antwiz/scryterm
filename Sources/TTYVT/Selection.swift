internal import GhosttyVt

/// A span of selected cells. It holds references into the grid rather than
/// coordinates, so it stays anchored to its text as the screen scrolls; it is
/// only good for the terminal that made it.
public struct Selection {
    let raw: GhosttySelection
}

extension Terminal {
    /// A reference to a cell in the viewport. Refs, rather than coordinates,
    /// are what the selection calls speak.
    func gridRef(column: Int, row: Int) throws -> GhosttyGridRef {
        var point = GhosttyPoint()
        point.tag = GHOSTTY_POINT_TAG_VIEWPORT
        point.value.coordinate = GhosttyPointCoordinate(
            x: UInt16(clamping: column), y: UInt32(clamping: row)
        )

        var ref = GhosttyGridRef()
        try check(ghostty_terminal_grid_ref(handle, point, &ref))
        return ref
    }

    /// The current selection, if any.
    public var selection: Selection? {
        get {
            var value = GhosttySelection()
            guard hasValue(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_SELECTION, &value)) else {
                return nil
            }
            return Selection(raw: value)
        }
        set {
            if var value = newValue?.raw {
                expect(ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, &value))
            } else {
                expect(ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_SELECTION, nil))
            }
        }
    }

    public var hasSelection: Bool { selection != nil }

    public func clearSelection() { selection = nil }

    /// Selects the word at a viewport cell, as a double click does.
    public func selectWord(column: Int, row: Int) throws -> Selection? {
        var result = GhosttySelection()
        var options = GhosttyTerminalSelectWordOptions.zeroed
        options.ref = try gridRef(column: column, row: row)
        guard try checkOptional(ghostty_terminal_select_word(handle, &options, &result)) else { return nil }
        return Selection(raw: result)
    }

    /// Selects the line at a viewport cell, as a triple click does.
    public func selectLine(column: Int, row: Int) throws -> Selection? {
        var result = GhosttySelection()
        var options = GhosttyTerminalSelectLineOptions.zeroed
        options.ref = try gridRef(column: column, row: row)
        guard try checkOptional(ghostty_terminal_select_line(handle, &options, &result)) else { return nil }
        return Selection(raw: result)
    }

    /// Selects everything, scrollback included.
    public func selectAll() throws -> Selection? {
        var result = GhosttySelection()
        guard try checkOptional(ghostty_terminal_select_all(handle, &result)) else { return nil }
        return Selection(raw: result)
    }

    /// The text covered by `selection`, or by the current selection.
    ///
    /// - Parameter trim: drop trailing whitespace from each line, which is
    ///   what a person copying a terminal almost always wants -- a grid pads
    ///   every row to full width and pasting that padding is noise.
    public func selectedText(
        _ selection: Selection? = nil,
        trim: Bool = true
    ) throws -> String? {
        guard let target = selection ?? self.selection else { return nil }
        let bytes = try Self.format(
            handle, as: GHOSTTY_FORMATTER_FORMAT_PLAIN, unwrap: false, trim: trim, selection: target.raw)
        return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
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

    /// Whether text is safe to paste without confirmation into a program
    /// that did, or did not, ask for bracketed paste.
    ///
    /// Inside the markers a newline is text the program was told is pasted,
    /// so it runs nothing. The end marker is still unsafe: it would close
    /// the paste early and leave the rest to be read as typing.
    public static func isSafe(_ text: String, bracketed: Bool) -> Bool {
        guard bracketed else { return isSafe(text) }
        // The library's check is the strict one, so it is asked about the
        // same text without the line breaks it would object to.
        let bytes = text.utf8.map { $0 == 0x0A || $0 == 0x0D ? 0x20 : $0 }
        return isSafe(String(decoding: bytes, as: UTF8.self))
    }

    /// Encodes text for the pty, wrapping it in bracketed-paste markers when
    /// the program asked for them and stripping bytes that are never safe.
    public static func encode(_ text: String, bracketed: Bool) throws -> [UInt8] {
        // Encoded in place: unsafe bytes become spaces in `source` itself,
        // even on a call that only asks for the size, and encoding the
        // result again gives the same output -- so one copy serves both.
        var source = Array(text.utf8).map { CChar(bitPattern: $0) }
        var failure = GHOSTTY_SUCCESS
        let encoded = source.withUnsafeMutableBufferPointer { input in
            // Bracketed markers make the result longer than the input; the
            // first try is sized for them and the library says if it is not.
            encodeGrowing(capacity: input.count + 16) { out, written in
                let result = ghostty_paste_encode(
                    input.baseAddress, input.count, bracketed, out.baseAddress, out.count, &written)
                failure = result
                return result
            }
        }
        guard let encoded else { throw VTError(failure) }
        return encoded
    }
}
