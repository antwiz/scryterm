import TTYVT
import Testing

@testable import TTYAttention

/// A pane's attention and journal, moved together as the view moves them.
private struct Pane {
    var attention = PaneAttention()
    var journal = PaneJournal()

    mutating func title(_ title: String, at now: Double) {
        attention.noteTitle(title, visible: false, now: now)
        journal.observe(attention, now: now)
    }

    mutating func command(_ line: String, from start: Double, to end: Double, exit: Int32) {
        attention.apply(.command(.outputStarted(command: line)), visible: false, now: start)
        journal.observe(attention, now: start)
        attention.apply(.command(.finished(exitCode: exit)), visible: false, now: end)
        journal.observe(attention, now: end)
    }
}

struct PaneJournalTests {
    @Test func aTurnRunsFromItsSpinnerToItsReply() {
        var pane = Pane()
        pane.title("✳ Claude Code", at: 0)
        pane.title("◐ Fix the login redirect", at: 10)
        pane.title("◑ Fix the login redirect", at: 11)
        pane.journal.noteWrites(["Sources/Login.swift", "Tests/LoginTests.swift"], now: 20)
        pane.journal.noteWrites(["Sources/Login.swift"], now: 30)
        pane.title("✳ Fix the login redirect", at: 250)
        let turn = pane.journal.lastTurn
        #expect(turn?.task == "Fix the login redirect")
        #expect(turn?.agent == "Claude")
        #expect(turn?.outcome == .replied)
        #expect(turn?.files == ["Sources/Login.swift", "Tests/LoginTests.swift"])
        #expect(turn?.summary(now: 300) == "Fix the login redirect · 4m · 2 files · replied")
        #expect(pane.journal.currentTurn == nil)
    }

    @Test func aPermissionPromptIsAPauseNotAnEnd() {
        var pane = Pane()
        pane.title("◐ Migrate", at: 0)
        pane.attention.apply(.bell, visible: false, now: 5)
        pane.journal.observe(pane.attention, now: 5)
        #expect(pane.attention.agent?.phase == .waiting)
        pane.attention.noteInput(now: 8)
        pane.journal.observe(pane.attention, now: 8)
        pane.title("◑ Migrate", at: 9)
        pane.title("✳ Migrate", at: 20)
        #expect(pane.journal.turns.count == 1)
        #expect(pane.journal.lastTurn?.waits == 1)
        #expect(pane.journal.lastTurn?.summary(now: 20).contains("asked once") == true)
    }

    @Test func anAgentThatLeavesMidTurnIsStopped() {
        var pane = Pane()
        pane.title("◐ Refactor", at: 0)
        pane.attention.apply(.command(.promptStarted), visible: false, now: 30)
        pane.journal.observe(pane.attention, now: 30)
        #expect(pane.journal.lastTurn?.outcome == .stopped)
        #expect(pane.journal.lastTurn?.ended == 30)
    }

    @Test func finishedCommandsAreKeptWithTheirStatus() {
        var pane = Pane()
        pane.command("npm test", from: 0, to: 4, exit: 1)
        pane.command("ls", from: 5, to: 5.1, exit: 0)
        #expect(pane.journal.commands.map(\.line) == ["npm test", "ls"])
        #expect(pane.journal.commands.first?.failed == true)
    }

    @Test func aRecapCoversOnlyWhatHappenedWhileAway() {
        var pane = Pane()
        pane.title("◐ First", at: 0)
        pane.title("✳ First", at: 10)
        pane.journal.markSeen(now: 20)
        pane.title("◐ Second", at: 30)
        pane.journal.noteWrites(["a.swift"], now: 40)
        pane.title("✳ Second", at: 100)
        pane.command("make", from: 110, to: 120, exit: 2)
        let recap = pane.journal.recap(now: 200)
        #expect(recap?.turns.map(\.task) == ["Second"])
        #expect(recap?.files == ["a.swift"])
        #expect(recap?.commands.map(\.line) == ["make"])
        #expect(recap.map { Int($0.away) } == 180)
    }

    @Test func noRecapForAGlanceAwayOrAQuietPane() {
        var pane = Pane()
        #expect(pane.journal.recap(now: 100) == nil, "never looked: nothing to come back to")
        pane.journal.markSeen(now: 0)
        pane.journal.noteWrites(["a.swift"], now: 5)
        #expect(pane.journal.recap(now: 10) == nil, "ten seconds is a glance")
        var quiet = Pane()
        quiet.journal.markSeen(now: 0)
        #expect(quiet.journal.recap(now: 600) == nil)
    }

    @Test func aTurnStillRunningIsInTheRecap() {
        var pane = Pane()
        pane.journal.markSeen(now: 0)
        pane.title("◐ Long job", at: 5)
        let recap = pane.journal.recap(now: 400)
        #expect(recap?.turns.first?.outcome == nil)
        #expect(recap?.turns.first?.summary(now: 400) == "Long job · 6m · still working")
    }

    @Test func durationsReadBriefly() {
        #expect(PaneJournal.duration(45) == "45s")
        #expect(PaneJournal.duration(252) == "4m")
        #expect(PaneJournal.duration(3900) == "1h 5m")
        #expect(PaneJournal.duration(7200) == "2h")
    }

    @Test func aTitleIsATaskOnlyWhenItSaysOne() {
        #expect(AgentTitle.task("◐ Fix it") == "Fix it")
        #expect(AgentTitle.task("✳ Claude Code") == nil)
        #expect(AgentTitle.task("[ ! ] Action Required") == nil)
        #expect(AgentTitle.task("zsh") == nil)
    }
}
