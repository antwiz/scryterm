import GhosttyVt

/// A coherent snapshot of the visible screen, shaped for a renderer.
///
/// The point of this type is that it needs the ``Terminal`` only during
/// ``update(from:)`` (or ``beginUpdate(from:)``). Everything a frame needs is
/// then readable from memory the render state owns, so a render thread does
/// not contend with whatever is feeding the terminal bytes.
///
/// Read the frame like this:
///
/// ```swift
/// try state.update(from: terminal)
/// guard state.dirty != .clean else { return }
/// let colors = try state.colors()
/// try state.forEachRow(dirtyOnly: true) { row in
///     try row.forEachCell { cell in /* build vertices */ }
/// }
/// try state.markClean()
/// ```
///
/// Not thread-safe on its own; one render state belongs to one renderer.
public final class RenderState {
    /// The underlying C handle.
    public let handle: GhosttyRenderState

    /// A reused row iterator. The C API rebinds an existing iterator handle to
    /// the state on each query rather than allocating one per frame, so this
    /// is allocated once for the render state's lifetime.
    private let rowIterator: GhosttyRenderStateRowIterator
    /// Likewise reused across every row of every frame.
    private let rowCells: GhosttyRenderStateRowCells

    public init() throws {
        var handle: GhosttyRenderState?
        try check(ghostty_render_state_new(nil, &handle))
        guard let handle else { throw VTError.outOfMemory }
        self.handle = handle

        var iterator: GhosttyRenderStateRowIterator?
        var cells: GhosttyRenderStateRowCells?
        do {
            try check(ghostty_render_state_row_iterator_new(nil, &iterator))
            try check(ghostty_render_state_row_cells_new(nil, &cells))
        } catch {
            if let iterator { ghostty_render_state_row_iterator_free(iterator) }
            if let cells { ghostty_render_state_row_cells_free(cells) }
            ghostty_render_state_free(handle)
            throw error
        }
        guard let iterator, let cells else {
            ghostty_render_state_free(handle)
            throw VTError.outOfMemory
        }
        self.rowIterator = iterator
        self.rowCells = cells
    }

    deinit {
        ghostty_render_state_row_cells_free(rowCells)
        ghostty_render_state_row_iterator_free(rowIterator)
        ghostty_render_state_free(handle)
    }

    // MARK: - Updating

    /// Captures the terminal's current viewport. Requires exclusive access to
    /// `terminal` for the whole call.
    public func update(from terminal: Terminal) throws {
        try check(ghostty_render_state_update(handle, terminal.handle))
    }

    /// The half of an update that needs the terminal.
    ///
    /// Pair with ``endUpdate()``: lock, begin, unlock, end. The writer is free
    /// again while the deferred work finishes.
    public func beginUpdate(from terminal: Terminal) throws {
        try check(ghostty_render_state_begin_update(handle, terminal.handle))
    }

    /// Finishes an update started by ``beginUpdate(from:)``, touching only
    /// memory this render state owns.
    public func endUpdate() throws {
        try check(ghostty_render_state_end_update(handle))
    }

    /// Clears the global *and* per-row dirty flags. Call once a frame has been
    /// fully drawn.
    ///
    /// An update never clears dirty state -- it only sets it -- and clearing
    /// one layer does not clear the other, which is why this exists as a
    /// single call rather than two setters.
    public func markClean() throws {
        try check(ghostty_render_state_clean(handle))
    }

    // MARK: - Frame-level reads

    /// How much of the frame needs redrawing.
    public enum Dirty: Sendable, Equatable {
        /// Nothing changed; the last frame is still correct.
        case clean
        /// Some rows changed; consult the per-row flags.
        case partial
        /// Redraw everything.
        case full
    }

    public var dirty: Dirty {
        var value = GhosttyRenderStateDirty(rawValue: 0)
        guard
            ghostty_render_state_get(handle, GHOSTTY_RENDER_STATE_DATA_DIRTY, &value)
                == GHOSTTY_SUCCESS
        else { return .full }
        switch value {
        case GHOSTTY_RENDER_STATE_DIRTY_FALSE: return .clean
        case GHOSTTY_RENDER_STATE_DIRTY_PARTIAL: return .partial
        default: return .full
        }
    }

    public var columns: Int {
        var value: UInt16 = 0
        _ = ghostty_render_state_get(handle, GHOSTTY_RENDER_STATE_DATA_COLS, &value)
        return Int(value)
    }

    public var rows: Int {
        var value: UInt16 = 0
        _ = ghostty_render_state_get(handle, GHOSTTY_RENDER_STATE_DATA_ROWS, &value)
        return Int(value)
    }

    /// Background, foreground, cursor color and the active 256-color palette.
    ///
    /// Returned by value: the palette alone is 768 bytes, so read this once
    /// per frame rather than per cell.
    public func colors() throws -> GhosttyRenderStateColors {
        var value = GhosttyRenderStateColors.zeroed
        try check(ghostty_render_state_get(handle, GHOSTTY_RENDER_STATE_DATA_COLORS, &value))
        return value
    }

    /// Cursor position, visibility, blink and visual style.
    public func cursor() throws -> GhosttyRenderStateCursor {
        var value = GhosttyRenderStateCursor.zeroed
        try check(ghostty_render_state_get(handle, GHOSTTY_RENDER_STATE_DATA_CURSOR, &value))
        return value
    }

    // MARK: - Overscan

    /// Extra rows captured above and below the viewport.
    public struct Overscan: Sendable, Equatable {
        public var above: Int
        public var below: Int

        public init(above: Int, below: Int) {
            self.above = above
            self.below = below
        }

        public static let none = Overscan(above: 0, below: 0)
    }

    /// Asks every subsequent update to capture extra rows outside the
    /// viewport, so the grid can be drawn shifted by a fraction of a row --
    /// which is what smooth scrolling needs.
    public func setOverscanRequest(_ overscan: Overscan) throws {
        var value = GhosttyRenderStateOverscan(
            above: UInt16(overscan.above),
            below: UInt16(overscan.below)
        )
        try check(
            ghostty_render_state_set(
                handle, GHOSTTY_RENDER_STATE_OPTION_OVERSCAN, &value
            ))
    }

    /// How many extra rows the last update *actually* captured, which is less
    /// than requested at the ends of the scrollback. Never shift the grid
    /// toward a side that captured nothing.
    public func overscan() throws -> Overscan {
        var value = GhosttyRenderStateOverscan()
        try check(
            ghostty_render_state_get(
                handle, GHOSTTY_RENDER_STATE_DATA_OVERSCAN, &value
            ))
        return Overscan(above: Int(value.above), below: Int(value.below))
    }

    // MARK: - Row and cell traversal

    /// Visits the captured rows top to bottom.
    ///
    /// - Parameter dirtyOnly: when true, skips rows that do not need
    ///   redrawing. This honors the global dirty state: nothing is visited
    ///   when the frame is clean, and every row is visited when it is fully
    ///   dirty, regardless of per-row flags.
    ///
    /// The ``Row`` handed to the closure is only valid for that call, and all
    /// row and cell data is invalidated by the next update.
    public func forEachRow(
        dirtyOnly: Bool = false,
        _ body: (Row) throws -> Void
    ) throws {
        var iterator: GhosttyRenderStateRowIterator? = rowIterator
        try check(
            ghostty_render_state_get(
                handle, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iterator
            ))

        let row = Row(iterator: rowIterator, cells: rowCells)
        if dirtyOnly {
            var y: UInt16 = 0
            while ghostty_render_state_row_iterator_next_dirty(rowIterator, &y) {
                try body(row)
            }
        } else {
            while ghostty_render_state_row_iterator_next(rowIterator) {
                try body(row)
            }
        }
    }
}

// MARK: - Row

extension RenderState {
    /// A cursor onto one captured row. Valid only for the duration of the
    /// `forEachRow` closure call that produced it.
    public struct Row {
        fileprivate let iterator: GhosttyRenderStateRowIterator
        fileprivate let cells: GhosttyRenderStateRowCells

        /// Position relative to the top of the viewport. Viewport rows are
        /// `0..<rows`; overscan rows above are negative and those below start
        /// at `rows`. This is the value to place the row by.
        public var viewportY: Int {
            var value: Int32 = 0
            _ = ghostty_render_state_row_get(
                iterator, GHOSTTY_RENDER_STATE_ROW_DATA_VIEWPORT_Y, &value
            )
            return Int(value)
        }

        /// Identity that follows the row's content as the screen scrolls.
        /// Compare both words for equality; a zeroed id means "no row".
        public var id: GhosttyRenderStateRowId {
            var value = GhosttyRenderStateRowId()
            _ = ghostty_render_state_row_get(
                iterator, GHOSTTY_RENDER_STATE_ROW_DATA_ID, &value
            )
            return value
        }

        public var isDirty: Bool {
            var value = false
            _ = ghostty_render_state_row_get(
                iterator, GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &value
            )
            return value
        }

        /// The row-local selected column range, inclusive, or `nil` when this
        /// row does not intersect the selection.
        ///
        /// Cheaper than asking each cell whether it is selected -- one call
        /// per row instead of one per column.
        public var selection: ClosedRange<Int>? {
            var value = GhosttyRenderStateRowSelection.zeroed
            let result = ghostty_render_state_row_get(
                iterator, GHOSTTY_RENDER_STATE_ROW_DATA_SELECTION, &value
            )
            guard (try? checkOptional(result)) == true else { return nil }
            guard value.start_x <= value.end_x else { return nil }
            return Int(value.start_x)...Int(value.end_x)
        }

        /// Visits the row's cells left to right, including empty ones.
        public func forEachCell(_ body: (Cell) throws -> Void) throws {
            var handle: GhosttyRenderStateRowCells? = cells
            try check(
                ghostty_render_state_row_get(
                    iterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &handle
                ))

            var column = 0
            let cell = Cell(cells: cells)
            while ghostty_render_state_row_cells_next(cells) {
                cell.column = column
                try body(cell)
                column += 1
            }
        }
    }
}

// MARK: - Cell

extension RenderState {
    /// A cursor onto one cell. Valid only for the duration of the
    /// `forEachCell` closure call that produced it.
    ///
    /// A class rather than a struct so the traversal can stamp ``column`` onto
    /// one instance instead of allocating per cell.
    public final class Cell {
        fileprivate let cells: GhosttyRenderStateRowCells
        /// Column index within the row, counted by the traversal.
        public fileprivate(set) var column: Int = 0

        fileprivate init(cells: GhosttyRenderStateRowCells) {
            self.cells = cells
        }

        /// Number of codepoints in this cell's grapheme cluster, including the
        /// base codepoint. Zero means the cell has no text.
        public var graphemeCount: Int {
            var value: UInt32 = 0
            _ = ghostty_render_state_row_cells_get(
                cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &value
            )
            return Int(value)
        }

        /// Whether the cell carries any explicit styling. Checking this first
        /// avoids materializing a full ``style`` for the common unstyled cell.
        public var hasStyling: Bool {
            var value = false
            _ = ghostty_render_state_row_cells_get(
                cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &value
            )
            return value
        }

        /// The cell's style, or the default style when it has none.
        public func style() throws -> GhosttyStyle {
            var value = GhosttyStyle.zeroed
            try check(
                ghostty_render_state_row_cells_get(
                    cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &value
                ))
            return value
        }

        /// The resolved background color, with palette indices already looked
        /// up, or `nil` when the cell has none -- in which case the renderer
        /// uses its own default background.
        public var backgroundColor: GhosttyColorRgb? {
            resolvedColor(GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR)
        }

        /// The resolved foreground color, or `nil` when the cell has none.
        /// Bold-color handling is the renderer's business, not applied here.
        public var foregroundColor: GhosttyColorRgb? {
            resolvedColor(GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR)
        }

        private func resolvedColor(
            _ key: GhosttyRenderStateRowCellsData
        ) -> GhosttyColorRgb? {
            var value = GhosttyColorRgb()
            guard ghostty_render_state_row_cells_get(cells, key, &value) == GHOSTTY_SUCCESS
            else { return nil }
            return value
        }

        /// What the cell *means*, as opposed to how a program coloured it.
        ///
        /// Comes from OSC 133 shell integration. Without it every cell reads
        /// as ``output``, which is why a theme that styles `output` will look
        /// wrong on a shell that has no integration installed.
        public enum SemanticRole: Sendable, Equatable {
            case output
            case input
            case prompt
        }

        /// The cell's semantic role, and whether it carries a hyperlink.
        ///
        /// Both live on the raw cell rather than the render state's own
        /// fields, so this materializes it -- worth doing only for renderers
        /// that actually style by role.
        public func semantics() -> (role: SemanticRole, hyperlink: Bool) {
            // GhosttyCell is a packed uint64, not a handle: the raw cell is a
            // value written into this storage, so an optional would never be
            // populated and every cell would read as plain output.
            var raw: GhosttyCell = 0
            guard
                ghostty_render_state_row_cells_get(
                    cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw
                ) == GHOSTTY_SUCCESS
            else { return (.output, false) }

            var semantic = GhosttyCellSemanticContent(rawValue: 0)
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_SEMANTIC_CONTENT, &semantic)

            var hyperlink = false
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_HAS_HYPERLINK, &hyperlink)

            let role: SemanticRole =
                switch semantic {
                case GHOSTTY_CELL_SEMANTIC_INPUT: .input
                case GHOSTTY_CELL_SEMANTIC_PROMPT: .prompt
                default: .output
                }
            return (role, hyperlink)
        }

        /// Whether this cell holds a double-width character, whose tail is
        /// the next cell. Lives on the raw cell, so read it only where the
        /// answer matters -- the renderer asks once, for the cursor's cell.
        public var isWide: Bool {
            var raw: GhosttyCell = 0
            guard
                ghostty_render_state_row_cells_get(
                    cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw
                ) == GHOSTTY_SUCCESS
            else { return false }
            var wide = GHOSTTY_CELL_WIDE_NARROW
            _ = ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &wide)
            return wide == GHOSTTY_CELL_WIDE_WIDE
        }

        /// Whether this cell falls inside the current selection. Prefer
        /// ``Row/selection`` when drawing in spans.
        public var isSelected: Bool {
            var value = false
            _ = ghostty_render_state_row_cells_get(
                cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_SELECTED, &value
            )
            return value
        }

        /// Encodes the cell's grapheme cluster as UTF-8 into `buffer` and
        /// returns the byte count, or 0 for an empty cell.
        ///
        /// Takes a caller-owned buffer so a renderer can reuse one scratch
        /// allocation for the whole frame. Throws `.outOfSpace(required:)`
        /// when the buffer is too small, without writing anything.
        public func graphemeUTF8(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
            var value = GhosttyBuffer()
            value.ptr = buffer.baseAddress?.assumingMemoryBound(to: UInt8.self)
            value.cap = buffer.count
            let result = ghostty_render_state_row_cells_get(
                cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &value
            )
            guard result == GHOSTTY_SUCCESS else {
                throw VTError(result, required: value.len)
            }
            return value.len
        }
    }
}
