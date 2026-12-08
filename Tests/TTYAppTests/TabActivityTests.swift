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

@MainActor
@Test func theCardGrowsForReasonsAndSubagentsAndFindsPanesByPoint() throws {
    let card = TabActivityView()
    func pane(_ mood: PaneAttention.Mood, why: String?, subtasks: Int = 0) -> TabActivity.Pane {
        .init(
            mood: mood, focused: false, what: "x", state: "idle", since: nil, progress: nil, place: "~", why: why,
            subtasks: (0..<subtasks).map { .init(name: "Explore \($0)", waiting: false, since: 0) })
    }
    card.activity = .init(title: "t", mood: .idle, place: "~", panes: [pane(.idle, why: nil), pane(.idle, why: nil)])
    let quiet = card.fittingHeight
    card.activity = .init(
        title: "t", mood: .failed, place: "~", panes: [pane(.failed, why: "make exited 2"), pane(.idle, why: nil)])
    let failed = card.fittingHeight
    #expect(failed > quiet, "a reason is a line of its own")
    card.activity = .init(
        title: "t", mood: .failed, place: "~",
        panes: [pane(.failed, why: "make exited 2", subtasks: 2), pane(.idle, why: nil)])
    #expect(card.fittingHeight > failed, "and so is each subagent")

    card.frame = CGRect(x: 0, y: 0, width: TabActivityView.width, height: card.fittingHeight)
    // Draw once so the card knows where it put everything.
    _ = card.bitmapImageRepForCachingDisplay(in: card.bounds).map { card.cacheDisplay(in: card.bounds, to: $0) }
    #expect(card.pane(at: CGPoint(x: 40, y: 64)) == 0, "the first pane's line")
    #expect(card.pane(at: CGPoint(x: 40, y: card.fittingHeight - 20)) == 1, "the second's, at the bottom")
    #expect(card.pane(at: CGPoint(x: 2, y: 2)) == nil)
    #expect(card.colour(for: .idle) == nil, "a pane at rest has no colour")
}
