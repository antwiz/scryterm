import TTYVT

/// Tracks when each cell's content last changed, so effects can be a function
/// of *what happened to this cell* rather than of screen position.
///
/// Keyed on the render state's row id rather than viewport position, which is
/// the reason those ids exist: a row keeps its id as the screen scrolls, so a
/// freshly printed line keeps glowing while it moves up instead of the glow
/// staying pinned to a screen row.
struct RecencyTracker {
    /// A cheap content fingerprint per column. A hash rather than the text
    /// itself: comparing 64 bits per cell is the whole cost of the diff, and a
    /// collision means one missed glow, not a correctness problem.
    private struct Row {
        /// nil means this column has never been recorded, which is different
        /// from "recorded as empty" -- a column seen for the first time must
        /// not count as changed.
        var hashes: [UInt64?] = []
        /// When each column last changed. `-infinity` means "settled", either
        /// because it has never changed or because it was seen for the first
        /// time.
        var changedAt: [Double] = []

        mutating func grow(toInclude column: Int) {
            guard column >= hashes.count else { return }
            let additional = column + 1 - hashes.count
            hashes.append(contentsOf: repeatElement(nil, count: additional))
            changedAt.append(
                contentsOf:
                    repeatElement(-Double.greatestFiniteMagnitude, count: additional))
        }
    }

    private var rows: [RowKey: Row] = [:]
    /// The row being visited, taken out of `rows` until another is: a
    /// frame asks about a row's cells one after another, and looking the row
    /// up for each was most of what the diff cost.
    private var current: (key: RowKey, row: Row)?
    /// Rows touched during the current frame, used to evict what scrolled away.
    private var seen: Set<RowKey> = []

    /// The render state's row id, which follows a row's content.
    typealias RowKey = RenderState.RowID

    mutating func beginFrame() {
        putBack()
        seen.removeAll(keepingCapacity: true)
    }

    /// Records a cell's content and returns how long ago it last changed.
    ///
    /// A cell seen for the first time is reported as settled rather than new.
    /// Otherwise the initial paint of a screen would flash in its entirety, and
    /// a row scrolling back into view would flash again.
    mutating func age(
        key: RowKey,
        column: Int,
        hash: UInt64,
        now: Double
    ) -> Float {
        if current?.key != key {
            putBack()
            seen.insert(key)
            current = (key, rows.removeValue(forKey: key) ?? Row())
        }
        current!.row.grow(toInclude: column)

        if current!.row.hashes[column] != hash {
            // First sighting: remember the content, but do not call it a change.
            if current!.row.hashes[column] != nil { current!.row.changedAt[column] = now }
            current!.row.hashes[column] = hash
        }

        return Self.age(since: current!.row.changedAt[column], now: now)
    }

    /// A clean row can advance the fade without fingerprinting its cells again.
    func changeTimes(for key: RowKey) -> [Double]? {
        rows[key]?.changedAt
    }

    static func age(since changedAt: Double, now: Double) -> Float {
        guard changedAt > -Double.greatestFiniteMagnitude else {
            return .greatestFiniteMagnitude
        }
        return Float(max(0, now - changedAt))
    }

    /// Counts a row as visited without looking at its cells: the caller
    /// knows they have not changed.
    mutating func keep(_ key: RowKey) { seen.insert(key) }

    /// Forgets rows that were not visited this frame, which is how scrollback
    /// that left the viewport stops costing memory.
    mutating func endFrame() {
        putBack()
        guard rows.count > seen.count else { return }
        rows = rows.filter { seen.contains($0.key) }
    }

    private mutating func putBack() {
        guard let (key, row) = current else { return }
        current = nil
        rows[key] = row
    }

    /// Number of rows currently tracked.
    var trackedRows: Int { rows.count + (current == nil ? 0 : 1) }
}
