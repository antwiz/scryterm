import Testing

@testable import TTYAttention

/// A pane's attention and trail, moved together as the view moves them.
private struct Pane {
    var attention = PaneAttention()
    var trail = ActivityTrail()

    mutating func title(_ title: String, at now: Double) {
        attention.noteTitle(title, visible: false, now: now)
        trail.observe(attention, now: now)
    }

    mutating func bell(at now: Double) {
        attention.apply(.bell, visible: false, now: now)
        trail.observe(attention, now: now)
    }
}

struct ActivityTrailTests {
    /// The start of a minute well past the first window.
    private let start = 6000.0

    @Test func aPaneWhoseAgentDidNothingHasNoTrail() {
        var pane = Pane()
        #expect(ActivityTrail.bars([pane.trail], now: start).isEmpty)
        pane.title("✳ Claude Code", at: start)
        #expect(ActivityTrail.bars([pane.trail], now: start + 300).isEmpty)
        #expect(ActivityTrail.bars([], now: start).isEmpty)
    }

    @Test func aBarIsHowMuchOfItsMinuteTheAgentWorked() {
        var pane = Pane()
        pane.title("◐ Refactor", at: start + 30)
        pane.title("✳ Refactor", at: start + 120)
        let bars = ActivityTrail.bars([pane.trail], now: start + 185)
        #expect(bars.count == ActivityTrail.minutes)
        #expect(bars.suffix(4).map(\.working) == [3, 6, 0, 0], "half a minute, a whole one, none, and now")
        #expect(bars.suffix(4).map(\.ending) == [nil, nil, .replied, nil])
        #expect(bars.dropLast(4).allSatisfy { $0.isEmpty })
    }

    @Test func theMinuteNowGrowsAsItPasses() {
        var pane = Pane()
        pane.title("◐ Refactor", at: start)
        let heights = [10.0, 30, 59].map { ActivityTrail.bars([pane.trail], now: start + $0).last?.working }
        #expect(heights == [1, 3, 6])
    }

    @Test func waitingForTheUserIsCountedApart() {
        var pane = Pane()
        pane.title("◐ Migrate", at: start)
        pane.bell(at: start + 20)
        #expect(pane.attention.agent?.phase == .waiting)
        let bar = ActivityTrail.bars([pane.trail], now: start + 60 + 59)[ActivityTrail.minutes - 2]
        #expect(bar == .init(working: 2, waiting: 4))
    }

    @Test func aShortTurnOrWaitIsStillThereToSee() {
        var pane = Pane()
        pane.title("◐ Migrate", at: start)
        pane.bell(at: start + 57)
        let bars = ActivityTrail.bars([pane.trail], now: start + 60)
        #expect(bars[ActivityTrail.minutes - 2] == .init(working: 5, waiting: 1), "never more than a full bar")
    }

    @Test func twoPanesShowTheOneThatNeedsTheUser() {
        var working = Pane()
        var waiting = Pane()
        working.title("◐ Refactor", at: start)
        waiting.title("◐ Migrate", at: start)
        waiting.bell(at: start + 30)
        let bars = ActivityTrail.bars([working.trail, waiting.trail], now: start + 119)
        #expect(bars.suffix(2) == [.init(working: 3, waiting: 3), .init(waiting: 6)])
    }

    @Test func whatIsOlderThanTheWindowIsForgottenButNotHowItBegan() {
        var pane = Pane()
        pane.title("◐ Long", at: start)
        #expect(
            ActivityTrail.bars([pane.trail], now: start + 3600).dropLast().allSatisfy { $0.working == 6 },
            "a turn older than the window is still running")
        for turn in 0..<200 {
            pane.title("✳ Long", at: start + 3600 + Double(turn) * 60)
            pane.title("◐ Long", at: start + 3630 + Double(turn) * 60)
        }
        #expect(
            Mirror(reflecting: pane.trail).children.allSatisfy { child in
                Mirror(reflecting: child.value).displayStyle != .collection
                    || Mirror(reflecting: child.value).children.count <= 2 * ActivityTrail.minutes + 2
            }, "it keeps only what it can show")
    }
}
