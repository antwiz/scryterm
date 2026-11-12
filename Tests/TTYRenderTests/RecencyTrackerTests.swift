import GhosttyVt
import Testing

@testable import TTYRender

private func key(_ low: UInt64, _ high: UInt64 = 0) -> RecencyTracker.RowKey {
    var id = GhosttyRenderStateRowId()
    id.bits = (low, high)
    return RecencyTracker.RowKey(id)
}

private let settled = Float.greatestFiniteMagnitude

@Test func aCellSeenForTheFirstTimeIsSettledNotNew() {
    var tracker = RecencyTracker()
    tracker.beginFrame()
    // Otherwise the first paint of a screen would flash in its entirety.
    #expect(tracker.age(key: key(1), column: 0, hash: 100, now: 0) == settled)
    #expect(tracker.age(key: key(1), column: 7, hash: 200, now: 0) == settled)
    tracker.endFrame()
}

@Test func onlyTheColumnThatChangedIsMarkedRecent() {
    // The bug this guards: recording a row's first sighting without tracking
    // which column it was for. Every other column then compares against a
    // placeholder on the next frame and the whole screen glows.
    var tracker = RecencyTracker()

    tracker.beginFrame()
    for column in 0..<10 {
        _ = tracker.age(key: key(1), column: column, hash: UInt64(column), now: 0)
    }
    tracker.endFrame()

    tracker.beginFrame()
    var ages: [Float] = []
    for column in 0..<10 {
        // Column 4 changes; everything else is identical.
        let hash = column == 4 ? 999 : UInt64(column)
        ages.append(tracker.age(key: key(1), column: column, hash: hash, now: 1))
    }
    tracker.endFrame()

    #expect(ages[4] == 0, "the changed column should read as just changed")
    for column in [0, 1, 2, 3, 5, 6, 7, 8, 9] {
        #expect(ages[column] == settled, "column \\(column) should be untouched")
    }
}

@Test func ageGrowsWithTimeSinceTheChange() {
    var tracker = RecencyTracker()

    tracker.beginFrame()
    _ = tracker.age(key: key(1), column: 0, hash: 1, now: 0)
    tracker.endFrame()

    tracker.beginFrame()
    #expect(tracker.age(key: key(1), column: 0, hash: 2, now: 10) == 0)
    tracker.endFrame()

    tracker.beginFrame()
    // Unchanged content, later clock: the cell is older, not re-changed.
    #expect(tracker.age(key: key(1), column: 0, hash: 2, now: 10.5) == 0.5)
    tracker.endFrame()

    tracker.beginFrame()
    #expect(tracker.age(key: key(1), column: 0, hash: 2, now: 11) == 1.0)
    tracker.endFrame()
}

@Test func recencyFollowsContentAcrossScrolling() {
    // Keyed on the render state's row id rather than viewport position, which
    // is why those ids exist: a freshly printed line keeps glowing as it
    // scrolls up, instead of the glow staying pinned to a screen row.
    var tracker = RecencyTracker()

    tracker.beginFrame()
    _ = tracker.age(key: key(42), column: 0, hash: 1, now: 0)
    tracker.endFrame()

    tracker.beginFrame()
    #expect(tracker.age(key: key(42), column: 0, hash: 2, now: 5) == 0)
    tracker.endFrame()

    // Same row id, now one line higher on screen. Its age continues.
    tracker.beginFrame()
    #expect(tracker.age(key: key(42), column: 0, hash: 2, now: 5.25) == 0.25)
    tracker.endFrame()
}

@Test func separateRowsDoNotShareState() {
    var tracker = RecencyTracker()
    tracker.beginFrame()
    _ = tracker.age(key: key(1), column: 0, hash: 1, now: 0)
    _ = tracker.age(key: key(2), column: 0, hash: 1, now: 0)
    tracker.endFrame()

    tracker.beginFrame()
    #expect(tracker.age(key: key(1), column: 0, hash: 99, now: 1) == 0)
    #expect(tracker.age(key: key(2), column: 0, hash: 1, now: 1) == settled)
    tracker.endFrame()
}

@Test func rowsThatScrollAwayAreForgotten() {
    // Scrollback that left the viewport must stop costing memory, or a long
    // session accumulates a row per line ever printed.
    var tracker = RecencyTracker()

    tracker.beginFrame()
    for row in 0..<50 {
        _ = tracker.age(key: key(UInt64(row)), column: 0, hash: 1, now: 0)
    }
    tracker.endFrame()
    #expect(tracker.trackedRows == 50)

    tracker.beginFrame()
    for row in 40..<50 {
        _ = tracker.age(key: key(UInt64(row)), column: 0, hash: 1, now: 1)
    }
    tracker.endFrame()
    #expect(tracker.trackedRows == 10)
}

@Test func widenedRowsTreatNewColumnsAsSettled() {
    // Resizing wider exposes columns this row has never had. They are new to
    // the tracker but not new content, so they must not glow.
    var tracker = RecencyTracker()

    tracker.beginFrame()
    for column in 0..<5 {
        _ = tracker.age(key: key(1), column: column, hash: UInt64(column), now: 0)
    }
    tracker.endFrame()

    tracker.beginFrame()
    for column in 5..<10 {
        #expect(tracker.age(key: key(1), column: column, hash: UInt64(column), now: 1) == settled)
    }
    tracker.endFrame()
}

@Test func zeroedRowIdsAreRejected() {
    // A zeroed id means "no row"; using it as a key would merge unrelated rows.
    #expect(!key(0, 0).isValid)
    #expect(key(1, 0).isValid)
    #expect(key(0, 1).isValid)
}
