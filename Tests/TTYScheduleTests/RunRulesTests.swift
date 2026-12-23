import Foundation
import Testing

@testable import TTYSchedule

struct RunRulesTests {
    let opened = date(2026, 12, 1, 9)

    func update(
        _ state: RunRules.PaneState, agent: Bool = false, running: Bool = false, ended: Bool = false,
        after seconds: TimeInterval = 5
    ) -> RunRules.Update? {
        RunRules.update(
            for: .init(state: state, agentShown: agent, commandRunning: running, commandEnded: ended, opened: opened),
            now: opened.addingTimeInterval(seconds))
    }

    @Test func anAgentsStateIsTheRunsState() {
        #expect(update(.working, agent: true) == .init(outcome: .working))
        #expect(update(.waiting, agent: true) == .init(outcome: .waiting))
        #expect(update(.done, agent: true) == .init(outcome: .done))
        #expect(update(.failed, agent: true) == .init(outcome: .failed))
        // The agent quit, and its command ended with it: the status says.
        #expect(update(.done, agent: true, ended: true) == .init(outcome: .done))
    }

    /// A command that was swallowed -- by a startup question, a slow rc
    /// file -- left a run working for ever, and every later time skipped
    /// while its tab stayed open.
    @Test func aRunWhoseAgentNeverShowsIsStoppedNotLeftWorking() {
        #expect(update(.idle) == nil, "still starting")
        #expect(update(.idle, after: RunRules.startAllowance) == .init(outcome: .stopped, problem: .agentDidNotStart))
        #expect(
            update(.done, ended: true) == .init(outcome: .stopped, problem: .agentDidNotStart),
            "the command came and went with no agent")
        #expect(update(.failed, ended: true) == .init(outcome: .stopped, problem: .agentDidNotStart))
        // A command still running is not swallowed, whatever it shows.
        #expect(update(.working, running: true, after: 600) == .init(outcome: .working))
    }

    @Test func anAgentThatStartedAndNeverTookATurnIsWaitingOnTheUser() {
        #expect(update(.idle, agent: true) == nil)
        #expect(update(.idle, agent: true, after: RunRules.startAllowance) == .init(outcome: .waiting))
    }

    @Test func aStoppedOrFailedRunNoLongerHoldsUpTheNextTime() {
        let stopped = JobRun(scheduled: opened, outcome: .stopped, problem: .agentDidNotStart)
        let failed = JobRun(scheduled: opened, outcome: .failed, problem: .signedOut)
        let history = JobLedger.History(checked: date(2026, 12, 2, 8, 59), runs: [stopped, failed])
        let decision = JobPlanner.decide(
            sampleJob(schedule: "0 9 * * *"), history: history, approved: true,
            now: date(2026, 12, 2, 9).addingTimeInterval(1), calendar: newYork)
        #expect(decision.decision?.action == .run(caughtUp: false))
    }

    /// A new run closes earlier runs' tabs that finished and that nobody
    /// typed into; one still going, or one the user typed into, stays.
    @Test func aNewRunClosesOnlyFinishedUntouchedTabs() {
        let ids = (0..<6).map { _ in UUID() }
        let open: [RunRules.OpenRun] = [
            .init(id: ids[0], outcome: .done, typed: false),
            .init(id: ids[1], outcome: .failed, typed: false),
            .init(id: ids[2], outcome: .stopped, typed: false),
            .init(id: ids[3], outcome: .working, typed: false),
            .init(id: ids[4], outcome: .waiting, typed: false),
            .init(id: ids[5], outcome: .done, typed: true),
        ]
        #expect(RunRules.runsToClose(open) == Array(ids[0..<3]))
    }
}

struct WorktreeTests {
    @Test func aWorktreeGoesOnlyWhenNothingInItWouldBeLost() {
        let base = "a1b2"
        #expect(RunWorktree.isRemovable(clean: true, head: base, base: base, onBranch: false))
        #expect(RunWorktree.isRemovable(clean: true, head: "c3d4", base: base, onBranch: true), "a branch holds it")
        #expect(
            !RunWorktree.isRemovable(clean: true, head: "c3d4", base: base, onBranch: false),
            "commits on a detached HEAD would be lost")
        #expect(!RunWorktree.isRemovable(clean: false, head: base, base: base, onBranch: false), "changes")
        #expect(!RunWorktree.isRemovable(clean: true, head: nil, base: base, onBranch: true), "unknown HEAD")
    }

    /// `git worktree remove` deletes ignored files without a word.
    @Test func anIgnoredFileIsSomethingToLoseUnlessItIsACache() throws {
        let tree = NSTemporaryDirectory() + "tree-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tree + "/target", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: tree) }
        func clean(_ entries: String...) -> Bool {
            RunWorktree.isClean(Data(entries.map { $0 + "\0" }.joined().utf8), in: tree)
        }
        #expect(clean())
        #expect(clean("!! node_modules/", "!! web/node_modules/", "!! .build/", "!! src/__pycache__/a.pyc"))
        #expect(!clean("!! .env"))
        #expect(!clean("!! node_modules/", "!! out/"))
        #expect(!clean("?? notes.txt"))
        #expect(!clean(" M node_modules/a"), "a tracked change is one wherever it is")
        #expect(!clean("!! target/"))
        try "".write(toFile: tree + "/target/CACHEDIR.TAG", atomically: true, encoding: .utf8)
        #expect(clean("!! target/"), "its tool marked it as one")
    }

    @Test func theExcludeFileGetsItsLineOnce() {
        #expect(RunWorktree.excluding(nil) == ".scry/\n")
        #expect(RunWorktree.excluding("# git ls-files\n*.o") == "# git ls-files\n*.o\n.scry/\n")
        #expect(RunWorktree.excluding("*.o\n.scry/\n") == nil)
        #expect(RunWorktree.excluding("/.scry/\n") == nil)
    }
}

struct BoundedCommandTests {
    @Test func itReturnsWhatTheProgramPrintedAndItsStatus() throws {
        let result = try #require(
            BoundedCommand.run(
                "/bin/sh", arguments: ["sh", "-c", "echo \"$GREETING\"; exit 3"], environment: ["GREETING": "hi"],
                timeout: 5))
        #expect(result.output == Data("hi\n".utf8))
        #expect(result.status == 3)
        #expect(!result.timedOut)
        #expect(BoundedCommand.run("/no/such/program", arguments: ["x"], environment: [:], timeout: 1) == nil)
    }

    /// A background grandchild holding the output open kept a plain read
    /// waiting past any watchdog; the deadline bounds it, and the group goes.
    @Test func aGrandchildHoldingTheOutputCannotHoldItPastItsDeadline() throws {
        let started = Date()
        let result = try #require(
            BoundedCommand.run(
                "/bin/sh", arguments: ["sh", "-c", "echo early; sleep 30 & wait"], environment: [:], timeout: 0.5))
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(result.timedOut)
        #expect(result.status == nil)
        #expect(result.output == Data("early\n".utf8))
    }
}

/// The preflight asks through the user's login shell, so a sign-in that
/// comes from the shell's startup files -- an API key exported there -- is
/// seen, as the run's own shell will see it.
struct LoginThroughTheShellTests {
    func home(claude script: String, rc: String? = nil) throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        let bin = home.appendingPathComponent(".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let claude = bin.appendingPathComponent("claude")
        try ("#!/bin/sh\n" + script).write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        if let rc { try rc.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8) }
        return home
    }

    let keyed = """
        if [ -n "$FAKE_API_KEY" ]; then echo '{"loggedIn": true}'; exit 0; fi
        echo '{"loggedIn": false}'; exit 1
        """

    @Test func aKeyFromTheShellsStartupFilesCountsAsSignedIn() throws {
        let home = try home(claude: keyed, rc: "export FAKE_API_KEY=x\necho noise from the rc file {\n")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(Agent.claude.checkLogin(home: home.path, shell: "/bin/zsh") == .signedIn)
    }

    @Test func withoutItTheCLIsAnswerStands() throws {
        let home = try home(claude: keyed)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(Agent.claude.checkLogin(home: home.path, shell: "/bin/zsh") == .signedOut)
    }

    @Test func aCLIThatHangsIsUnknownWithinItsTimeout() throws {
        let home = try home(claude: "sleep 30 &\nsleep 30\n")
        defer { try? FileManager.default.removeItem(at: home) }
        let started = Date()
        #expect(Agent.claude.checkLogin(timeout: 0.5, home: home.path, shell: "/bin/zsh") == .unknown)
        #expect(Date().timeIntervalSince(started) < 5)
    }
}
