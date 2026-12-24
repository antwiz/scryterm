import TTYVT
import Testing

@testable import TTYAttention

private typealias Status = TerminalEvent.ProgramStatus

private func status(
    _ state: Status.State, id: String = "", app: String = "", message: String = "",
    need: Status.Need = .none, progress: Int? = nil
) -> TerminalEvent {
    .programStatus(
        .init(
            state: state, need: need, progress: progress, id: id, app: app,
            message: message))
}

// MARK: - Bells, notifications, visibility

@Test func aBellWhileLookingIsAlreadySeen() {
    var attention = PaneAttention()
    let raised1 = attention.apply(.bell, visible: true, now: 0)
    #expect(!raised1)
    #expect(attention.level == .none)
}

@Test func aBellInTheBackgroundIsAnAlert() {
    var attention = PaneAttention()
    let raised2 = attention.apply(.bell, visible: false, now: 10)
    #expect(raised2)
    #expect(attention.level == .alert)
    #expect(attention.lastAlert == 10)
    #expect(attention.summary == "Bell")
}

@Test func notificationsAreSummarisedWithTheirTitle() {
    var attention = PaneAttention()
    attention.apply(.notification(title: "Tests", body: "all green"), visible: false, now: 0)
    #expect(attention.summary == "Tests: all green")
    attention.markSeen()
    attention.apply(.notification(title: "", body: "done"), visible: false, now: 1)
    #expect(attention.summary == "done")
}

@Test func lookingClearsWhatWasWaitingToBeSeen() {
    var attention = PaneAttention()
    attention.apply(.bell, visible: false, now: 0)
    attention.apply(.notification(title: "", body: "hi"), visible: false, now: 0)
    attention.noteOutput(visible: false)
    attention.markSeen()
    #expect(attention.level == .none)
    #expect(attention.lastAlert == nil)
}

@Test func outputInTheBackgroundIsActivity() {
    var attention = PaneAttention()
    attention.noteOutput(visible: true)
    #expect(attention.level == .none)
    attention.noteOutput(visible: false)
    #expect(attention.level == .activity)
}

@Test func levelsAreOrdered() {
    #expect(PaneAttention.Level.alert > .finished)
    #expect(PaneAttention.Level.finished > .activity)
    #expect(PaneAttention.Level.activity > .none)
}

// MARK: - Commands

@Test func aFailedCommandInTheBackgroundIsAnAlert() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "make test")), visible: true, now: 0)
    #expect(attention.runningCommand == "make test")
    let raised3 = attention.apply(.command(.finished(exitCode: 2)), visible: false, now: 5)
    #expect(raised3)
    #expect(attention.level == .alert)
    #expect(attention.summary == "make test exited 2")
    #expect(attention.runningCommand == nil)
}

@Test func aSucceededCommandInTheBackgroundIsFinished() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "cargo build")), visible: true, now: 0)
    let raised4 = attention.apply(.command(.finished(exitCode: 0)), visible: false, now: 5)
    #expect(!raised4)
    #expect(attention.level == .finished)
    #expect(attention.summary == "cargo build finished")
}

@Test func aPromptRedrawIsNotACommandFinishing() {
    // A shell redraws its prompt on resize; without a command having started
    // there is nothing to report.
    var attention = PaneAttention()
    attention.apply(.command(.finished(exitCode: 1)), visible: false, now: 0)
    #expect(attention.level == .none)
}

// MARK: - Program status (OSC 7501)

@Test func aReportReplacesItsRecordCompletely() {
    var attention = PaneAttention()
    attention.apply(status(.working, app: "cargo", message: "compiling"), visible: true, now: 0)
    attention.apply(status(.working), visible: true, now: 1)
    #expect(attention.records[""]?.message == "")
    #expect(attention.records[""]?.app == "")
}

@Test func clearRemovesARecordAndEverythingBeneathIt() {
    var attention = PaneAttention()
    for id in ["build", "build/test", "build/lint", "deploy"] {
        attention.apply(status(.working, id: id), visible: true, now: 0)
    }
    attention.apply(status(.clear, id: "build"), visible: true, now: 1)
    #expect(Set(attention.records.keys) == ["deploy"])
    attention.apply(status(.clear), visible: true, now: 2)
    #expect(attention.records.isEmpty)
}

@Test func aRecordWithoutAnAppTakesItsNearestAncestors() {
    var attention = PaneAttention()
    attention.apply(status(.working, app: "deploy"), visible: true, now: 0)
    attention.apply(status(.working, id: "us-east/db"), visible: true, now: 0)
    #expect(attention.app(of: "us-east/db") == "deploy")
}

@Test func aNewPromptEndsWorkingAndBlockedButKeepsResults() {
    var attention = PaneAttention()
    attention.apply(status(.working, id: "a"), visible: false, now: 0)
    attention.apply(status(.blocked, id: "b"), visible: false, now: 0)
    attention.apply(status(.done, id: "c"), visible: false, now: 0)
    attention.apply(status(.error, id: "d"), visible: false, now: 0)
    attention.apply(.command(.promptStarted), visible: false, now: 1)
    #expect(Set(attention.records.keys) == ["c", "d"])
}

@Test func blockedNeedsYouEvenWhileYouAreLooking() {
    var attention = PaneAttention()
    attention.apply(
        status(.blocked, app: "terraform", message: "Apply?", need: .permission),
        visible: true, now: 0
    )
    #expect(attention.level == .alert)
    #expect(attention.isBlocked)
    #expect(attention.summary == "terraform needs permission: Apply?")
    attention.markSeen()
    #expect(attention.isBlocked, "looking does not answer the question")
}

@Test func aKnownAgentIsNamedNotItsMachineName() {
    var attention = PaneAttention()
    attention.apply(status(.blocked, app: "claude-code", message: "Run it?", need: .permission), visible: false, now: 0)
    #expect(attention.summary == "Claude needs permission: Run it?")
}

@Test func doneAndErrorStayUntilSeen() {
    var attention = PaneAttention()
    let raised5 = attention.apply(
        status(.error, app: "deploy", message: "eu-west timed out"),
        visible: false, now: 3)
    #expect(raised5)
    #expect(attention.level == .alert)
    #expect(attention.summary == "deploy failed: eu-west timed out")
    attention.markSeen()
    #expect(attention.records.isEmpty)

    attention.apply(status(.done, app: "deploy"), visible: false, now: 4)
    #expect(attention.level == .finished)
}

@Test func recordsAreCappedOldestFirst() {
    var attention = PaneAttention()
    for index in 0..<300 {
        attention.apply(status(.working, id: "job\(index)"), visible: true, now: 0)
    }
    #expect(attention.records.count == PaneAttention.recordLimit)
    #expect(attention.records["job0"] == nil)
    #expect(attention.records["job299"] != nil)
}

// MARK: - Progress

@Test func progressComesFromReportsOrTheProgressSequence() {
    var attention = PaneAttention()
    attention.apply(.progress(.value(42)), visible: true, now: 0)
    #expect(attention.progress == .fraction(0.42))
    attention.apply(status(.working, progress: 80), visible: true, now: 0)
    #expect(attention.progress == .fraction(0.8), "a program's own report wins")
    attention.apply(status(.clear), visible: true, now: 0)
    attention.apply(.progress(.indeterminate), visible: true, now: 0)
    #expect(attention.progress == .indeterminate)
    attention.apply(.progress(.removed), visible: true, now: 0)
    #expect(attention.progress == nil)
}

// MARK: - Untrusted text

@Test func textIsStrippedOfControlAndDirectionCharacters() {
    // A right-to-left override can make a notification read as something
    // else entirely; zero-width characters hide text.
    #expect(Untrusted.text("safe\u{202E}txet.exe\u{200B}\u{07}", limit: 100) == "safetxet.exe")
    #expect(Untrusted.text("  two\n\tlines  ", limit: 100) == "two lines")
}

@Test func textIsCappedOnACharacterBoundary() {
    let long = String(repeating: "é", count: 200)
    let capped = Untrusted.text(long, limit: 128)
    #expect(capped.utf8.count <= 128)
    #expect(capped.hasSuffix("…"))
}

@Test func notificationTextIsCleanedOnTheWayIn() {
    var attention = PaneAttention()
    attention.apply(
        .notification(title: "\u{202E}evil", body: String(repeating: "x", count: 5000)),
        visible: false, now: 0)
    #expect(attention.notification?.title == "evil")
    #expect((attention.notification?.body.utf8.count ?? 0) <= 1024)
}

// MARK: - Rate limiting

@Test func aBellStormRaisesOnlyAFewAlerts() {
    // A program spinning on BEL must not bounce the dock forever.
    var attention = PaneAttention()
    let raised = (0..<20).filter { attention.apply(.bell, visible: false, now: Double($0) * 0.01) }
    #expect(raised.count == 5)
    let raised6 = attention.apply(.bell, visible: false, now: 3)
    #expect(raised6, "the budget refills")
}

@Test func anIdenticalNotificationIsCollapsed() {
    var attention = PaneAttention()
    let note = TerminalEvent.notification(title: "", body: "same")
    let raised7 = attention.apply(note, visible: false, now: 0)
    #expect(raised7)
    let raised8 = attention.apply(note, visible: false, now: 2)
    #expect(!raised8)
    let raised9 = attention.apply(note, visible: false, now: 6)
    #expect(raised9)
}

// MARK: - Mood

@Test func theMoodFollowsACommandEvenWhileWatched() {
    var attention = PaneAttention()
    #expect(attention.mood == .idle)
    attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 0)
    #expect(attention.mood == .working)
    attention.apply(.command(.finished(exitCode: 2)), visible: true, now: 1)
    #expect(attention.level == .none, "seen, so not an alert")
    #expect(attention.mood == .failed, "but a sprite still reacts")
    attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 2)
    attention.apply(.command(.finished(exitCode: 0)), visible: true, now: 3)
    #expect(attention.mood == .done)
}

@Test func waitingOnYouOutranksEverything() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    attention.apply(status(.blocked, need: .permission), visible: true, now: 1)
    #expect(attention.mood == .waiting)
    attention.apply(status(.working), visible: true, now: 2)
    #expect(attention.mood == .working)
}

@Test func theLastCommandAndWhenTheRunningOneStartedAreKept() {
    // For things that report on every command, seen or not: a sprite asked
    // what just happened, or how long this has taken.
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 10)
    #expect(attention.commandStarted == 10)
    attention.apply(.command(.finished(exitCode: 2)), visible: true, now: 15)
    #expect(attention.commandStarted == nil)
    #expect(
        attention.lastCommand == "make" && attention.lastExitCode == 2,
        "seen, so no alert, but still known")
    attention.apply(.command(.outputStarted(command: "ls")), visible: true, now: 20)
    #expect(attention.lastCommand == nil, "until the next one starts")
}

// MARK: - Agents

@Test func agentTitlesAreReadByEachAgentsConvention() {
    // Verified against each agent's source: Claude Code's half-moons and
    // its resting mark, Codex's braille spinner and its blocked banner.
    #expect(AgentTitle.read("◐ Fix the parser")! == (.working, "claude-code"))
    #expect(AgentTitle.read("◑ Fix the parser")! == (.working, "claude-code"))
    #expect(AgentTitle.read("✳ Claude Code")! == (.resting, "claude-code"))
    #expect(AgentTitle.read("⠋ scry")! == (.working, nil))
    #expect(AgentTitle.read("[ ! ] Action Required | scry")! == (.waiting, "codex"))
    #expect(AgentTitle.read("[ . ] Action Required")! == (.waiting, "codex"))
    #expect(AgentTitle.read("~/Projects/scry") == nil)
    #expect(AgentTitle.read("") == nil)
}

@Test func anAgentIsIdleUntilItsTurnStartsThoughItIsACommand() {
    // Claude runs as one long command; shell integration alone would
    // call the whole session "working".
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    #expect(attention.mood == .working)
    attention.noteTitle("✳ Claude Code", visible: true, now: 1)
    #expect(attention.mood == .idle)
    #expect(attention.agent?.name == "Claude")
}

@Test func aClaudeTurnRunsThenReplies() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    attention.noteTitle("✳ Claude Code", visible: true, now: 1)
    attention.noteTitle("◐ Fix the parser", visible: true, now: 2)
    #expect(attention.mood == .working)
    attention.noteTitle("◑ Fix the parser", visible: true, now: 3)
    #expect(attention.agent?.since == 2, "the spinner turning is one turn")
    attention.noteTitle("✳ Fix the parser", visible: false, now: 9)
    #expect(attention.mood == .done)
    #expect(attention.level == .finished, "a reply nobody saw is news")
    #expect(attention.summary == "Claude replied")
    attention.markSeen()
    #expect(attention.level == .none)
    #expect(attention.mood == .done, "seen, but still the user's move")
    attention.noteTitle("◐ Fix the parser", visible: true, now: 12)
    #expect(attention.mood == .working)
}

@Test func aNotificationMidTurnIsTheAgentAskingForYou() {
    // Claude notifies when it shows a permission dialog, and its title
    // stops spinning just the same as when it replies.
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    attention.noteTitle("◐ Add a file", visible: true, now: 1)
    let raised = attention.apply(
        .notification(title: "Claude Code", body: "Claude needs your permission to use Bash"),
        visible: false, now: 2)
    #expect(raised)
    attention.noteTitle("✳ Add a file", visible: false, now: 3)
    #expect(attention.mood == .waiting, "a stopped spinner does not undo the wait")
    #expect(attention.level == .alert)
    #expect(attention.summary == "Claude is waiting for you: Claude needs your permission to use Bash")
    attention.noteInput(now: 4)
    #expect(attention.mood == .idle, "typing answers a wait only a notification told of")
    attention.noteTitle("◐ Add a file", visible: true, now: 5)
    #expect(attention.mood == .working)
}

@Test func aBellAfterTheReplyIsOnlyAReminder() {
    var attention = PaneAttention()
    attention.noteTitle("◐ Task", visible: true, now: 0)
    attention.noteTitle("✳ Task", visible: true, now: 1)
    attention.apply(.bell, visible: true, now: 70)
    #expect(attention.mood == .done)
}

@Test func codexWaitsUnderItsBannerAndRepliesWithItsProjectName() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "/opt/bin/codex --full-auto")), visible: true, now: 0)
    attention.noteTitle("scry", visible: true, now: 1)
    #expect(attention.agent == nil, "no mark yet: nothing to say it is an agent")
    attention.noteTitle("⠙ scry", visible: true, now: 2)
    #expect(attention.mood == .working)
    #expect(attention.agent?.name == "Codex", "named after the command")
    attention.noteTitle("[ ! ] Action Required", visible: true, now: 3)
    #expect(attention.mood == .waiting)
    attention.noteTitle("⠹ scry", visible: true, now: 4)
    attention.noteTitle("scry", visible: true, now: 5)
    #expect(attention.mood == .done)
    attention.noteTitle("scry", visible: true, now: 6)
    #expect(attention.mood == .done, "the same title is the same reply")
    attention.noteTitle("~/Projects", visible: true, now: 7)
    #expect(attention.agent == nil, "a title of its own: the agent has gone")
}

@Test func anAgentEndsWithItsCommand() {
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    attention.noteTitle("◐ Task", visible: true, now: 1)
    attention.apply(.command(.finished(exitCode: 0)), visible: true, now: 2)
    #expect(attention.agent == nil)
    #expect(attention.mood == .done)
    attention.noteTitle("◐ Task", visible: true, now: 3)
    attention.apply(.command(.promptStarted), visible: true, now: 4)
    #expect(attention.agent == nil)
}

@Test func anAgentsOwnReportsOutrankItsTitle() {
    // Hooks report exactly; a title is a convention.
    var attention = PaneAttention()
    attention.apply(.command(.outputStarted(command: "claude")), visible: true, now: 0)
    attention.apply(status(.working, app: "claude-code"), visible: true, now: 1)
    #expect(attention.mood == .working)
    attention.noteTitle("✳ Task", visible: true, now: 2)
    #expect(attention.mood == .working, "the title is not read once it reports")
    attention.apply(status(.blocked, app: "claude-code", need: .permission), visible: true, now: 3)
    #expect(attention.mood == .waiting)
    attention.apply(status(.done, app: "claude-code"), visible: true, now: 4)
    #expect(attention.mood == .done, "though a seen done record is dropped, the turn stays done")
    attention.apply(status(.working, id: "subagent", app: "claude-code"), visible: true, now: 5)
    #expect(attention.agent?.phase == .replied, "a part of the work is not the turn")
    attention.apply(status(.clear), visible: true, now: 6)
    #expect(attention.agent == nil)
}

@Test func anAgentFailingInTheBackgroundIsAnAlert() {
    var attention = PaneAttention()
    let raised = attention.apply(status(.error, app: "codex", message: "rate limited"), visible: false, now: 1)
    #expect(raised)
    #expect(attention.mood == .failed)
    #expect(attention.level == .alert)
}

@Test func subagentsAreListedWhileTheyRunAndGoWhenCleared() {
    var attention = PaneAttention()
    attention.apply(.programStatus(.init(state: .working, app: "claude-code")), visible: true, now: 1)
    attention.apply(
        .programStatus(.init(state: .working, id: "agents/a1", app: "claude-code", title: "Explore")), visible: true,
        now: 2)
    attention.apply(.programStatus(.init(state: .working, id: "agents/b2")), visible: true, now: 3)
    #expect(attention.subtasks.map(\.name) == ["Explore", "b2"], "oldest first; an untitled one by its id")
    #expect(attention.subtasks.last?.app == "claude-code", "an app comes from the record above")

    // A report repeating the state keeps the start, so elapsed runs from it.
    attention.apply(
        .programStatus(.init(state: .working, id: "agents/a1", app: "claude-code", title: "Explore")), visible: true,
        now: 9)
    #expect(attention.subtasks.first { $0.id == "agents/a1" }?.since == 2)

    attention.apply(.programStatus(.init(state: .clear, id: "agents/a1")), visible: true, now: 10)
    #expect(attention.subtasks.map(\.id) == ["agents/b2"])
    attention.apply(.programStatus(.init(state: .done, id: "agents/b2")), visible: false, now: 11)
    #expect(attention.subtasks.isEmpty, "a finished one is not under way")

    attention.apply(.programStatus(.init(state: .working, id: "agents/c3")), visible: true, now: 12)
    attention.apply(.command(.promptStarted), visible: true, now: 13)
    #expect(attention.subtasks.isEmpty, "a new prompt ends the work")
}

/// OSC 9;4 is a program's to clear, and one that was interrupted never does.
@Test func progressEndsWithTheProgramThatReportedIt() {
    func reporting() -> PaneAttention {
        var attention = PaneAttention()
        attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 0)
        attention.apply(.progress(.value(40)), visible: true, now: 1)
        return attention
    }
    var finished = reporting()
    #expect(finished.progress == .fraction(0.4))
    finished.apply(.command(.finished(exitCode: 130)), visible: true, now: 2)
    #expect(finished.progress == nil)

    var prompted = reporting()
    prompted.apply(.command(.promptStarted), visible: true, now: 2)
    #expect(prompted.progress == nil)
}

@Test func anUnseenFailureDoesNotHideWhatThePaneDidNext() {
    var attention = PaneAttention()
    func run(_ command: String) { attention.apply(.command(.outputStarted(command: command)), visible: false, now: 0) }
    func end(_ code: Int32?) { attention.apply(.command(.finished(exitCode: code)), visible: false, now: 1) }
    #expect(attention.latestMood == .idle)
    run("make")
    end(2)
    #expect(attention.latestMood == .failed)
    run("sleep 30")
    #expect(attention.mood == .failed, "nobody has seen it yet")
    #expect(attention.latestMood == .working)
    end(0)
    #expect(attention.latestMood == .done)
    run("true")
    end(nil)
    #expect(attention.latestMood == .done, "a shell that gives no status")
}
