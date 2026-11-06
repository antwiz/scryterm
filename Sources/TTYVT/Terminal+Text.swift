import GhosttyVt

extension Terminal {
    /// The link a program attached to the cell at a viewport position with
    /// OSC 8, or nil.
    ///
    /// The URI is whatever the program sent. It is untrusted text, so what
    /// opens it decides which schemes it will follow.
    public func hyperlink(column: Int, row: Int) -> String? {
        guard var ref = try? gridRef(column: column, row: row) else { return nil }
        // Asked twice: once for the length, then into a buffer that fits.
        // A cell with no link answers success with a length of zero.
        var length = 0
        _ = ghostty_grid_ref_hyperlink_uri(&ref, nil, 0, &length)
        guard length > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: length)
        guard ghostty_grid_ref_hyperlink_uri(&ref, &bytes, bytes.count, &length) == GHOSTTY_SUCCESS else {
            return nil
        }
        return String(decoding: bytes.prefix(length), as: UTF8.self)
    }

    /// What one cell of a row holds, for reading a row as text.
    public enum CellText: Equatable, Sendable {
        /// A grapheme cluster.
        case text(String)
        /// Nothing written there.
        case blank
        /// The second half of the wide character in the cell before it.
        case wideTail
    }

    /// One viewport row, a value per column.
    ///
    /// Columns rather than a string, so a caller that finds something in the
    /// text can say which cells it covers -- a wide character is one
    /// character and two columns.
    public func rowText(row: Int, columns: Int) -> [CellText] {
        var codepoints = [UInt32](repeating: 0, count: 16)
        return (0..<columns).map { column in
            guard var ref = try? gridRef(column: column, row: row) else { return .blank }
            var cell = GhosttyCell()
            if ghostty_grid_ref_cell(&ref, &cell) == GHOSTTY_SUCCESS {
                var wide = GHOSTTY_CELL_WIDE_NARROW
                _ = ghostty_cell_get(cell, GHOSTTY_CELL_DATA_WIDE, &wide)
                if wide == GHOSTTY_CELL_WIDE_SPACER_TAIL { return .wideTail }
            }
            var count = 0
            var result = ghostty_grid_ref_graphemes(&ref, &codepoints, codepoints.count, &count)
            if result == GHOSTTY_OUT_OF_SPACE {
                codepoints = [UInt32](repeating: 0, count: count)
                result = ghostty_grid_ref_graphemes(&ref, &codepoints, codepoints.count, &count)
            }
            guard result == GHOSTTY_SUCCESS, count > 0 else { return .blank }
            var text = ""
            for value in codepoints.prefix(count) {
                if let scalar = Unicode.Scalar(value) { text.unicodeScalars.append(scalar) }
            }
            return .text(text)
        }
    }
}
