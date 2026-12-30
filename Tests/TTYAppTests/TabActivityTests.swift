import AppKit
import TTYAttention
import TTYPanes
import TTYTheme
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

@MainActor
@Test func anExpandedTabListsPlacePanesAndWhatTheyWant() {
    let activity = TabActivity(
        title: "Migrate", mood: .waiting, place: "~/atlas · main",
        panes: [
            .init(
                mood: .waiting, focused: true, what: "Claude", state: "waiting on you", since: 90,
                why: "Run the migration?",
                subtasks: [.init(name: "Explore", waiting: false, since: 95)]),
            .init(mood: .idle, focused: false, what: "Shell", state: "idle"),
        ])
    let lines = activity.details(now: 100)
    #expect(lines.map(\.kind) == [.place, .pane, .reason, .subagent, .pane])
    #expect(lines.map(\.text) == ["~/atlas · main", "Claude", "Run the migration?", "Explore", "Shell"])
    #expect(lines[1].trailing == "waiting on you · 10s")
    #expect(lines[4].trailing == "idle", "no time for a pane that never started anything")
}

@MainActor
@Test func anExpandedTabShowsEachAgentsTrailUnderIt() {
    let bars = [ActivityTrail.Bar(working: 6), .init(working: 2, waiting: 3)]
    let activity = TabActivity(
        title: "Migrate", mood: .working, place: nil,
        panes: [
            .init(mood: .working, focused: true, what: "Claude", state: "working", trail: bars, agent: 1),
            .init(mood: .idle, focused: false, what: "Shell", state: "idle"),
        ])
    let lines = activity.details(now: 100)
    #expect(lines.map(\.kind) == [.pane, .trail, .pane], "a shell keeps none")
    #expect(lines[1].bars == bars)
    #expect(activity.details(now: 100, trails: false).map(\.kind) == [.pane, .pane])

    var theme = ResolvedTheme.defaults
    #expect(activity.details(now: 100, marks: .init(theme))[0].mark?.emblem == 1, "the creature its tab shows")
    theme.agentEmblems = false
    #expect(activity.details(now: 100, marks: .init(theme))[0].mark?.emblem == nil)
}
