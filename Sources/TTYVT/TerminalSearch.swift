internal import GhosttyVt

/// A search of a terminal's screens and scrollback for a string.
///
/// libghostty-vt does the searching and keeps results right as the terminal
/// scrolls, reflows and switches screens. It only learns of changes when fed,
/// so whoever owns the search feeds it while it is in use -- each frame, say.
/// Like the terminal, it is not thread-safe: every call here happens under
/// the session's terminal lock, as `Terminal` itself does.
public final class TerminalSearch {
    private let handle: GhosttySearch
    private let terminal: Terminal

    /// One stretch of a match on one viewport row, for drawing.
    public struct Highlight: Equatable, Sendable {
        public let row: Int
        public let columns: ClosedRange<Int>
        /// Part of the match Find Next last moved to.
        public let isSelected: Bool
    }

    public init(_ terminal: Terminal) throws {
        var handle: GhosttySearch?
        try check(ghostty_search_new(nil, &handle, terminal.handle))
        guard let handle else { throw VTError.outOfMemory }
        self.handle = handle
        self.terminal = terminal
    }

    deinit { ghostty_search_free(handle) }

    /// What to find. Matching is exact except for ASCII letters, which ignore
    /// case. Nil or empty stops searching.
    public var needle: String? {
        didSet {
            guard needle != oldValue else { return }
            if let needle, !needle.isEmpty {
                // The bytes are copied, so they need only outlive the call.
                var bytes = Array(needle.utf8)
                bytes.withUnsafeMutableBufferPointer { buffer in
                    var string = GhosttyString(ptr: buffer.baseAddress, len: buffer.count)
                    expect(ghostty_search_set(handle, GHOSTTY_SEARCH_OPT_NEEDLE, &string))
                }
            } else {
                expect(ghostty_search_set(handle, GHOSTTY_SEARCH_OPT_NEEDLE, nil))
            }
        }
    }

    /// Catches up with the terminal, a bounded amount at a time: true once it
    /// has looked at everything as of now. A long scrollback takes several
    /// calls, which keeps any one frame from stalling on it.
    @discardableResult
    public func advance(ticks: Int = 64) -> Bool {
        expect(ghostty_search_feed(handle))
        var status = GHOSTTY_SEARCH_STATUS_RUNNING
        for _ in 0..<ticks {
            // A tick can run out of memory; the search then stops here.
            guard ghostty_search_tick(handle, &status) == GHOSTTY_SUCCESS,
                status == GHOSTTY_SEARCH_STATUS_RUNNING
            else { break }
        }
        return status == GHOSTTY_SEARCH_STATUS_COMPLETE
    }

    /// Moves to the next match up the screen and into history, scrolling it
    /// into view; past the oldest it wraps to the newest. False when there
    /// is no match to move to.
    @discardableResult
    public func selectNext() -> Bool { hasValue(ghostty_search_select_next(handle)) }

    /// Moves back down toward the newest match, wrapping past it. False when
    /// there is no match to move to.
    @discardableResult
    public func selectPrevious() -> Bool { hasValue(ghostty_search_select_prev(handle)) }

    public var matchCount: Int {
        var count = 0
        expect(ghostty_search_get(handle, GHOSTTY_SEARCH_DATA_TOTAL_MATCHES, &count))
        return count
    }

    /// Which match is selected, counting from the newest as 0.
    public var selectedIndex: Int? {
        var index = 0
        return hasValue(ghostty_search_get(handle, GHOSTTY_SEARCH_DATA_SELECTED_INDEX, &index)) ? index : nil
    }

    /// The matches on screen, a range per row they touch.
    public func visibleHighlights(rows: Int, columns: Int) -> [Highlight] {
        var selected = GhosttySelection()
        let hasSelected = hasValue(ghostty_search_get(handle, GHOSTTY_SEARCH_DATA_SELECTED_MATCH, &selected))
        let selectedSpan = hasSelected ? span(of: selected, rows: rows, columns: columns) : nil

        return viewportMatches().flatMap { match -> [Highlight] in
            guard let span = span(of: match, rows: rows, columns: columns) else { return [] }
            let isSelected = span == selectedSpan
            return (span.start.row...span.end.row).map { row in
                // A match that wraps covers the rest of its first row, all of
                // any rows between, and the start of its last.
                let first = row == span.start.row ? span.start.column : 0
                let last = row == span.end.row ? span.end.column : columns - 1
                return Highlight(row: row, columns: first...max(first, last), isSelected: isSelected)
            }
        }
    }

    // MARK: - Viewport coordinates

    private struct Position: Equatable, Comparable {
        let row: Int
        let column: Int
        static func < (a: Position, b: Position) -> Bool { (a.row, a.column) < (b.row, b.column) }
    }

    private struct Span: Equatable {
        let start: Position
        let end: Position

        func clipped(to rows: Int) -> Span? {
            guard start.row < rows, end.row >= 0 else { return nil }
            return self
        }
    }

    /// Matches near the viewport. The library finds them a page at a time,
    /// so a few may lie just off screen; `span` clips those.
    private func viewportMatches() -> [GhosttySelection] {
        // Asked with no room first: the answer is the count, as
        // `GHOSTTY_OUT_OF_SPACE`, or success when there are none.
        var buffer = GhosttySelectionBuffer(ptr: nil, cap: 0, len: 0)
        let sizing = ghostty_search_get(handle, GHOSTTY_SEARCH_DATA_VIEWPORT_MATCHES, &buffer)
        guard sizing == GHOSTTY_OUT_OF_SPACE, buffer.len > 0 else {
            expect(sizing)
            return []
        }
        var matches = [GhosttySelection](repeating: GhosttySelection(), count: buffer.len)
        let result = matches.withUnsafeMutableBufferPointer { pointer -> GhosttyResult in
            var filled = GhosttySelectionBuffer(ptr: pointer.baseAddress, cap: pointer.count, len: 0)
            let result = ghostty_search_get(handle, GHOSTTY_SEARCH_DATA_VIEWPORT_MATCHES, &filled)
            buffer.len = filled.len
            return result
        }
        expect(result)
        guard result == GHOSTTY_SUCCESS else { return [] }
        return Array(matches.prefix(buffer.len))
    }

    /// A match in viewport cells, in reading order, clipped to the screen; nil
    /// when none of it is visible.
    private func span(of match: GhosttySelection, rows: Int, columns: Int) -> Span? {
        var start = match.start
        var end = match.end
        let a = position(of: &start)
        let b = position(of: &end)
        let first = Position(row: 0, column: 0)
        let last = Position(row: rows - 1, column: columns - 1)
        // An endpoint that does not convert is off screen; which edge it is
        // past follows from the other end, which did.
        switch (a, b) {
        case (let a?, let b?): return Span(start: min(a, b), end: max(a, b)).clipped(to: rows)
        case (let a?, nil): return Span(start: a, end: last).clipped(to: rows)
        case (nil, let b?): return Span(start: first, end: b).clipped(to: rows)
        case (nil, nil): return nil
        }
    }

    private func position(of ref: inout GhosttyGridRef) -> Position? {
        var point = GhosttyPointCoordinate()
        // No value when the ref is outside the viewport.
        guard hasValue(ghostty_terminal_point_from_grid_ref(terminal.handle, &ref, GHOSTTY_POINT_TAG_VIEWPORT, &point))
        else { return nil }
        return Position(row: Int(point.y), column: Int(point.x))
    }
}
