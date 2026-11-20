import AppKit
import TTYAttention
import TTYPanes
import TTYVT
import Testing

@testable import TTYApp

@Test func anAgentOutranksTheCommandItRunsIn() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 10)
    attention.apply(.programStatus(.init(state: .working, app: "claude-code")), visible: true, now: 12)
    let (what, state, since) = TabActivity.describe(attention, program: "claude")
    #expect(what == "Claude")
    #expect(state == "working")
    #expect(since == 12, "timed from the turn, not the session")
}

@Test func aRunningCommandIsTimedFromItsStart() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "make test")), visible: true, now: 5)
    let (what, state, since) = TabActivity.describe(attention, program: "make")
    #expect(what == "make test")
    #expect(state == "running")
    #expect(since == 5)
}

@Test func aFinishedCommandSaysHowItEnded() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "cargo build")), visible: true, now: 0)
    attention.apply(.command(.finished(exitCode: 101)), visible: true, now: 3)
    #expect(TabActivity.describe(attention, program: nil).state == "exited 101")
    #expect(TabActivity.describe(attention, program: nil).what == "cargo build")

    attention.apply(.command(.outputStarted(command: "ls")), visible: true, now: 4)
    attention.apply(.command(.finished(exitCode: 0)), visible: true, now: 5)
    #expect(TabActivity.describe(attention, program: nil).state == "finished")
}

@Test func withoutShellIntegrationTheForegroundProgramSpeaks() {
    let attention = PaneAttention()
    #expect(TabActivity.describe(attention, program: "vim").what == "vim")
    #expect(TabActivity.describe(attention, program: "vim").state == "running")
    #expect(TabActivity.describe(attention, program: nil) == ("Shell", "idle", nil))
}

@Test func aProgramBlockedOnTheUserIsWaiting() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "deploy")), visible: true, now: 0)
    attention.apply(.programStatus(.init(state: .blocked, need: .question, id: "step")), visible: false, now: 1)
    #expect(TabActivity.describe(attention, program: nil).state == "waiting on you")
}

@Test func paneFramesFillAUnitSquareInTreeOrder() {
    let tree = SplitTree<Int>.split(
        .init(
            axis: .horizontal, first: .leaf(1),
            second: .split(.init(axis: .vertical, ratio: 0.25, first: .leaf(2), second: .leaf(3)))))
    let frames = TabActivity.unitFrames(of: tree)
    #expect(frames.map(\.0) == [1, 2, 3])
    #expect(frames[0].1 == CGRect(x: 0, y: 0, width: 0.5, height: 1))
    #expect(frames[1].1 == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.25))
    #expect(frames[2].1 == CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.75))
}

@MainActor
@Test func theCardGrowsForReasonsAndFindsPanesByPoint() throws {
    let card = TabActivityView()
    func pane(_ mood: PaneAttention.Mood, frame: CGRect, why: String?) -> TabActivity.Pane {
        .init(
            frame: frame, mood: mood, focused: false, what: "x", state: "idle", since: nil, progress: nil,
            place: "~", why: why)
    }
    let left = CGRect(x: 0, y: 0, width: 0.5, height: 1)
    let right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
    card.activity = .init(
        title: "t", mood: .idle, panes: [pane(.idle, frame: left, why: nil), pane(.idle, frame: right, why: nil)])
    let quiet = card.fittingHeight
    card.activity = .init(
        title: "t", mood: .failed,
        panes: [pane(.failed, frame: left, why: "make exited 2"), pane(.idle, frame: right, why: nil)])
    #expect(card.fittingHeight > quiet, "a reason is a line of its own")

    card.frame = CGRect(x: 0, y: 0, width: TabActivityView.width, height: card.fittingHeight)
    // Draw once so the card knows where it put everything.
    _ = card.bitmapImageRepForCachingDisplay(in: card.bounds).map { card.cacheDisplay(in: card.bounds, to: $0) }
    #expect(card.pane(at: CGPoint(x: 40, y: 80)) == 0, "the left tile")
    #expect(card.pane(at: CGPoint(x: TabActivityView.width - 40, y: 80)) == 1, "the right tile")
    #expect(card.pane(at: CGPoint(x: 2, y: 2)) == nil)
    #expect(card.colour(for: .idle) == nil, "a pane at rest has no colour")
}
