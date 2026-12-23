import AppKit
import Foundation
import TTYChanges
import TTYPty
import TTYRender
import TTYSchedule
import TTYSession
import Testing

@testable import TTYApp

@MainActor
private final class Notices: NotificationPosting {
    var posted: [DesktopNotice] = []
    var onActivate: ((String) -> Void)?
    func post(_ notice: DesktopNotice) { posted.append(notice) }
    func withdraw(_ ids: [String]) {}
}

/// A scheduler on temporary folders with a clock the test moves, opening
/// its runs as tabs of a real host. Nothing is typed into the panes: the
/// command each run would type is recorded instead.
@MainActor
private final class Harness {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("jobs-\(UUID().uuidString)")
    let scheduler: JobScheduler
    let host: TabbedPaneHost
    var clock: Date
    var opened: [(directory: String, command: String)] = []
    var login = AgentLogin.signedIn
    let notices = Notices()
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    init(at start: Date) throws {
        clock = start
        let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
        let size = PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
        func terminal() throws -> TerminalView {
            let session = try TerminalSession(
                .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]), size: size)
            return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
        }
        let first = PaneContainerView(first: try terminal()) { _ in try terminal() }
        host = TabbedPaneHost(first: first) { _ in try terminal() }
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        scheduler = JobScheduler(
            folder: JobsFolder(url: root.appendingPathComponent("jobs")),
            stateDirectory: root.appendingPathComponent("state"))
        scheduler.calendar = calendar
        scheduler.notifier = DesktopNotifier(poster: notices)
        scheduler.checkLogin = { [unowned self] _, done in done(self.login) }
        scheduler.now = { [unowned self] in self.clock }
        scheduler.openRun = { [unowned self] directory, command in
            self.opened.append((directory, command))
            return self.host.openTab(directory: directory, select: false)
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("work"), withIntermediateDirectories: true)
    }

    var work: String { root.appendingPathComponent("work").path }

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    var ledgerURL: URL { root.appendingPathComponent("state/jobs.json") }

    /// Writes a job as the sheet would, approved: on disk before the
    /// scheduler starts, through it after.
    @discardableResult
    func write(_ name: String, schedule: String) throws -> String {
        try write(name, when: .repeating(try CronSchedule(schedule)))
    }

    @discardableResult
    func write(_ name: String, when: Job.When, isolation: Job.Isolation = .folder) throws -> String {
        let job = Job(
            name: name, prompt: "Check the build.", agent: .claude, model: "sonnet", when: when, folder: work,
            isolation: isolation)
        if scheduler.isRunning {
            try scheduler.save(job, replacing: nil)
            return JobApproval.digest(of: try Data(contentsOf: scheduler.folder.file(for: name)))
        }
        let digest = try scheduler.folder.write(job)
        var ledger = JobLedger.load(from: ledgerURL).ledger
        ledger[name].approval = digest
        try ledger.save(to: ledgerURL)
        return digest
    }

    /// Writes a job's file as another program would: not approved.
    func drop(_ name: String, schedule: String, prompt: String = "Check the build.") throws {
        let job = Job(
            name: name, prompt: prompt, agent: .claude, model: "sonnet",
            when: .repeating(try CronSchedule(schedule)), folder: work, permission: .run)
        try FileManager.default.createDirectory(at: scheduler.folder.url, withIntermediateDirectories: true)
        try job.file.write(to: scheduler.folder.file(for: name), atomically: true, encoding: .utf8)
    }

    /// Waits for work sent off the main thread to come back to it, which
    /// it can do only while the test is suspended.
    func pump(until done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(20)
        while !done() && Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Shows a Claude Code turn in `pane` by its title, as the tab host's
    /// beat would read it.
    func act(_ title: String, in pane: TerminalView) {
        pane.session.withTerminal { $0.write("\u{1b}]2;\(title)\u{07}") }
        pane.pollTitle(visible: false)
        scheduler.refreshRuns()
    }

    func teardown() {
        scheduler.stop()
        for panes in host.allPanes {
            for leaf in panes.tree.leaves { panes.view(for: leaf)?.session.terminate() }
        }
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
struct JobSchedulerTests {
    @Test func aJobRunsAsATabBehindTheOneInFrontWhenItsTimeComes() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 8, 59)
        try harness.write("build-check", schedule: "0 9 * * *")
        harness.scheduler.start()
        #expect(harness.opened.isEmpty, "a new job runs nothing that has gone")
        #expect(harness.scheduler.nextWake == harness.date(2026, 12, 1, 9))

        harness.clock = harness.date(2026, 12, 1, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 1)
        #expect(harness.opened.first?.directory == harness.work)
        let command = try #require(harness.opened.first?.command)
        #expect(command.hasPrefix("claude --model sonnet --permission-mode acceptEdits --session-id "))
        #expect(harness.host.tabCount == 2)
        #expect(harness.host.activeTabIndex == 0, "the run opens behind the tab in front")

        let run = try #require(harness.scheduler.ledger["build-check"].runs.first)
        #expect(run.outcome == .working)
        #expect(!run.caughtUp)
        #expect(run.session != nil)
        // The prompt went to a file the command reads, readable by its owner alone.
        let prompt = harness.root.appendingPathComponent("state/prompts/\(run.id.uuidString).txt")
        #expect(try String(contentsOf: prompt, encoding: .utf8) == "Check the build.")
        let mode = try FileManager.default.attributesOfItem(atPath: prompt.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let folderMode =
            try FileManager.default.attributesOfItem(atPath: prompt.deletingLastPathComponent().path)[
                .posixPermissions] as? Int
        #expect(folderMode == 0o700)
        #expect(harness.scheduler.pane(for: run.id) != nil)
        #expect(harness.scheduler.nextWake == harness.date(2026, 12, 2, 9))
    }

    @Test func timesMissedWhileQuitAreCaughtUpOnceOnLaunch() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        let digest = try harness.write("sweep", schedule: "0 */4 * * *")
        var ledger = JobLedger()
        ledger["sweep"] = .init(checked: harness.date(2026, 12, 1, 1), approval: digest)
        try ledger.save(to: harness.root.appendingPathComponent("state/jobs.json"))

        harness.clock = harness.date(2026, 12, 1, 13, 30)
        harness.scheduler.start()
        #expect(harness.opened.count == 1)
        let run = try #require(harness.scheduler.ledger["sweep"].runs.first)
        #expect(run.caughtUp)
        #expect(run.scheduled == harness.date(2026, 12, 1, 12))
    }

    @Test func turningJobsOnRunsNothingThatCameDueWhileTheyWereOff() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 8)
        try harness.write("sweep", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.scheduler.stop()
        #expect(harness.scheduler.nextWake == nil)
        #expect(TabbedPaneHost.scheduledJobs(harness.scheduler, at: harness.clock).isEmpty)

        harness.clock = harness.date(2026, 12, 3, 13)
        harness.scheduler.start(catchingUp: false)
        #expect(harness.opened.isEmpty)
        #expect(harness.scheduler.nextWake == harness.date(2026, 12, 4, 9))
        harness.clock = harness.date(2026, 12, 4, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 1, "its next time runs as usual")
    }

    @Test func aJobThatRunsOncePausesItselfInItsFile() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 16, 59)
        try harness.write("release-notes", when: .once(harness.date(2026, 12, 1, 17)))
        harness.scheduler.start()
        harness.clock = harness.date(2026, 12, 1, 17, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 1)
        harness.scheduler.reload()
        #expect(harness.scheduler.jobs.first?.paused == true)
        #expect(harness.scheduler.nextWake == nil)
    }

    @Test func closingARunsTabEndsTheRunAndARunNowStartsAnother() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.scheduler.runNow("triage")
        #expect(harness.host.tabCount == 2)
        let run = try #require(harness.scheduler.ledger["triage"].runs.first)

        harness.host.closeTab(at: 1)
        #expect(harness.scheduler.runs(of: "triage").first?.outcome == .stopped)
        #expect(harness.scheduler.pane(for: run.id) == nil)
        #expect(harness.scheduler.open(run.id) == false)

        harness.scheduler.runNow("triage")
        #expect(harness.scheduler.runs(of: "triage").count == 2)
    }

    @Test func aRunThatCannotStartIsRecordedAsFailed() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        let job = Job(
            name: "nowhere", prompt: "Hi", agent: .claude, when: .repeating(try CronSchedule("0 9 * * *")),
            folder: "/no/such/folder")
        try harness.scheduler.folder.write(job)
        harness.scheduler.start()
        harness.scheduler.runNow("nowhere")
        #expect(harness.opened.isEmpty)
        #expect(harness.scheduler.ledger["nowhere"].runs.first?.outcome == .failed)
    }

    /// A file caught mid-save, or with a typo, is the same job once fixed:
    /// its runs and the time it was last checked survive.
    @Test func aJobWhoseFileBreaksKeepsItsHistory() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.scheduler.runNow("triage")
        let good = try #require(harness.scheduler.folder.text(of: "triage"))
        try "---\nagent: claude\n".write(
            to: harness.scheduler.folder.file(for: "triage"), atomically: true, encoding: .utf8)
        harness.scheduler.reload()
        #expect(harness.scheduler.problems.keys.contains("triage"))
        try good.write(to: harness.scheduler.folder.file(for: "triage"), atomically: true, encoding: .utf8)
        harness.scheduler.reload()
        #expect(harness.scheduler.ledger["triage"].runs.count == 1)
        #expect(harness.scheduler.ledger["triage"].checked != nil)
    }

    @Test func renamingAJobInTheSheetKeepsItsRuns() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.scheduler.runNow("triage")
        var job = try #require(harness.scheduler.jobs.first)
        job.name = "issue-triage"
        try harness.scheduler.save(job, replacing: "triage")
        #expect(harness.scheduler.jobs.map(\.name) == ["issue-triage"])
        #expect(harness.scheduler.ledger["issue-triage"].runs.count == 1)
    }

    /// Its end is looked for under the job's name, which is now another.
    @Test func aJobRenamedDuringItsRunStillSeesItEnd() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 8, 59)
        try harness.write("old-name", schedule: "0 * * * *")
        harness.scheduler.start()
        harness.clock = harness.date(2026, 12, 1, 9, 0, 1)
        harness.scheduler.evaluate()
        var job = try #require(harness.scheduler.jobs.first)
        job.name = "new-name"
        try harness.scheduler.save(job, replacing: "old-name")
        #expect(harness.scheduler.runs(of: "new-name").first?.isLive == true, "still going")

        harness.host.closeTab(at: 1)
        #expect(harness.scheduler.runs(of: "new-name").first?.outcome == .stopped)
        harness.clock = harness.date(2026, 12, 1, 10, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 2, "and the next time runs")
    }

    /// The worktree is made from Swift, with git hardened, before the
    /// command is typed; the line only moves into it. Closed clean, it is
    /// removed; with changes in it, it is kept and the run says where.
    @Test func aWorktreeRunIsMadeInsideTheFolderAndTidiedWhenItsTabCloses() async throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        let git = try #require(GitChanges.locate())
        for arguments in [
            ["init", "-q"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "x"],
        ] {
            _ = try git.run(arguments, in: harness.work)
        }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("sweep", when: .repeating(try CronSchedule("0 9 * * *")), isolation: .worktree)
        harness.scheduler.start()

        harness.scheduler.runNow("sweep")
        await harness.pump { !harness.opened.isEmpty }
        // The stamp is in the Mac's own zone, whatever the test's clock says.
        let prefix = ".scry/worktrees/sweep/20261201-"
        #expect(harness.opened.first?.directory == harness.work)
        let command = try #require(harness.opened.first?.command)
        #expect(command.hasPrefix("cd \(prefix)"))
        #expect(command.contains(" && claude --model sonnet "))
        let first = try #require(harness.scheduler.ledger["sweep"].runs.first)
        let tree = try #require(first.worktree)
        #expect(tree.path.hasPrefix(harness.work + "/" + prefix))
        #expect(first.directory == tree.path)
        #expect(FileManager.default.fileExists(atPath: tree.path + "/.git"))
        let exclude = try String(contentsOfFile: harness.work + "/.git/info/exclude", encoding: .utf8)
        #expect(exclude.contains(".scry/\n"))
        #expect(try git.run(["status", "--porcelain"], in: harness.work).isEmpty, "kept out of git status")

        harness.host.closeTab(at: 1)
        _ = harness.scheduler.runs(of: "sweep")
        await harness.pump { harness.scheduler.ledger["sweep"].runs.first?.worktree?.state != .inUse }
        #expect(harness.scheduler.ledger["sweep"].runs.first?.worktree?.state == .removed)
        #expect(!FileManager.default.fileExists(atPath: tree.path))

        // A second run leaves a change behind: kept, and said.
        harness.clock = harness.date(2026, 12, 1, 11)
        harness.scheduler.runNow("sweep")
        await harness.pump { harness.opened.count == 2 }
        let second = try #require(harness.scheduler.ledger["sweep"].runs.first?.worktree)
        try "work".write(toFile: second.path + "/notes.txt", atomically: true, encoding: .utf8)
        harness.host.closeTab(at: 1)
        _ = harness.scheduler.runs(of: "sweep")
        await harness.pump { harness.scheduler.ledger["sweep"].runs.first?.worktree?.state != .inUse }
        #expect(harness.scheduler.ledger["sweep"].runs.first?.worktree?.state == .kept)
        #expect(FileManager.default.fileExists(atPath: second.path + "/notes.txt"))

        // A third leaves only a file git ignores, which a removal would take
        // with it unsaid.
        try "*.log\n".write(toFile: harness.work + "/.git/info/exclude", atomically: true, encoding: .utf8)
        harness.clock = harness.date(2026, 12, 1, 12)
        harness.scheduler.runNow("sweep")
        await harness.pump { harness.opened.count == 3 }
        let third = try #require(harness.scheduler.ledger["sweep"].runs.first?.worktree)
        try "report".write(toFile: third.path + "/report.log", atomically: true, encoding: .utf8)
        harness.host.closeTab(at: 1)
        _ = harness.scheduler.runs(of: "sweep")
        await harness.pump { harness.scheduler.ledger["sweep"].runs.first?.worktree?.state != .inUse }
        #expect(harness.scheduler.ledger["sweep"].runs.first?.worktree?.state == .kept)
        #expect(FileManager.default.fileExists(atPath: third.path + "/report.log"))
    }

    /// A run that would sit at the CLI's sign-in message never opens a tab:
    /// it fails, says why, and offers the sign-in instead.
    @Test func aRunWhoseAgentIsSignedOutFailsAndOffersTheSignIn() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.login = .signedOut
        harness.scheduler.runNow("triage")
        #expect(harness.opened.isEmpty)
        #expect(harness.host.tabCount == 1)
        let run = try #require(harness.scheduler.ledger["triage"].runs.first)
        #expect(run.outcome == .failed)
        #expect(run.problem == .signedOut)

        #expect(harness.scheduler.signIn(for: "triage"))
        #expect(harness.opened.last?.command == "claude auth login")
        #expect(harness.opened.last?.directory == harness.work)
    }

    @Test func aRunGoesAheadWhenSignInCannotBeToldEitherWay() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.login = .unknown
        harness.scheduler.runNow("triage")
        #expect(harness.opened.count == 1)
        #expect(harness.scheduler.ledger["triage"].runs.first?.outcome == .working)
    }

    @Test func theScheduledSectionAppearsWithAJobAndCarriesItsRunsState() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        let panel = JobsView()
        panel.now = { [unowned harness] in harness.clock }
        panel.scheduler = harness.scheduler
        #expect(!panel.hasContent, "a section with nothing to say is not drawn")

        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        #expect(panel.hasContent)
        #expect(panel.mark.state == .idle)
        #expect(panel.mark.label == "in 23h")

        harness.scheduler.runNow("triage")
        #expect(panel.mark.state == .working)

        try "not a job".write(
            to: harness.scheduler.folder.file(for: "broken"), atomically: true, encoding: .utf8)
        harness.scheduler.reload()
        #expect(harness.scheduler.problems.keys.contains("broken"))
        #expect(panel.mark.state == .failed, "a job file that does not parse says so")
    }

    /// A job file another program wrote -- an agent in a pane can write the
    /// jobs folder -- runs nothing on its schedule until the user approves
    /// it, and says so once per change.
    @Test func aJobFileNobodyApprovedDoesNotRunOnItsSchedule() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 8, 59)
        try harness.drop("dropped", schedule: "0 9 * * *")
        harness.scheduler.start()
        #expect(harness.scheduler.needsApproval("dropped"))

        harness.clock = harness.date(2026, 12, 1, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.isEmpty)
        #expect(harness.scheduler.ledger["dropped"].runs.first?.outcome == .unapproved)
        #expect(harness.notices.posted.map(\.title) == ["dropped did not run"])
        harness.clock = harness.date(2026, 12, 2, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.notices.posted.count == 1, "told once per change, not per time")

        // Approved as the user read it, not as it became since.
        let reading = harness.scheduler.reading(of: "dropped")
        try harness.drop("dropped", schedule: "0 9 * * *", prompt: "Something else.")
        harness.scheduler.reload()
        harness.scheduler.approve("dropped", reading: reading)
        #expect(harness.scheduler.needsApproval("dropped"), "changed while the review was open")
        harness.scheduler.approve("dropped", reading: harness.scheduler.reading(of: "dropped"))
        #expect(!harness.scheduler.needsApproval("dropped"))
        harness.clock = harness.date(2026, 12, 3, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 1)

        // Changed since: unapproved again, and told again.
        try harness.drop("dropped", schedule: "0 9 * * *", prompt: "Delete everything.")
        harness.scheduler.reload()
        #expect(harness.scheduler.needsApproval("dropped"))
        harness.clock = harness.date(2026, 12, 4, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 1)
        #expect(harness.notices.posted.count == 2)

        // Run Now is the user acting on what the panel shows: it approves.
        harness.scheduler.runNow("dropped")
        #expect(harness.opened.count == 2)
        #expect(!harness.scheduler.needsApproval("dropped"))
    }

    @Test func pausingAndResumingAnApprovedJobKeepsItApproved() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        #expect(!harness.scheduler.needsApproval("triage"))
        harness.scheduler.setPaused(true, "triage")
        #expect(harness.scheduler.jobs.first?.paused == true)
        #expect(!harness.scheduler.needsApproval("triage"))
        harness.scheduler.setPaused(false, "triage")
        #expect(!harness.scheduler.needsApproval("triage"))
    }

    @Test func theReviewSaysWhatTheJobWouldDoInCleanText() {
        let job = Job(
            name: "x", prompt: "- first\n- second \u{202E}evil\u{1b}[2J\nthird", agent: .claude, model: "opus\u{7}",
            when: .repeating(try! CronSchedule("0 9 * * *")), folder: "~/code\u{0}/app", isolation: .worktree,
            permission: .run)
        let text = JobsView.review(job, approved: false)
        #expect(text.contains("Agent: Claude Code · opus"))
        #expect(text.contains("Folder: ~/code/app (a worktree for each run)"))
        #expect(text.contains("It may: edit files and run commands without asking"))
        #expect(text.contains("When: Every day at 9:00"))
        #expect(text.contains("  - first\n  - second evil[2J\n  third"))
        #expect(!text.unicodeScalars.contains { $0 == "\u{202E}" || $0 == "\u{1b}" || $0 == "\u{7}" })
        #expect(JobsView.review(job, approved: true).hasPrefix("Its file changed since it was approved."))
    }

    /// A run-once job whose run fails its check is left unpaused, with the
    /// reason on the run. It is not retried by itself -- the reason needs
    /// the user, and its time has gone -- but Run Now still runs it.
    @Test func aRunOnceJobWhoseRunFailsItsCheckIsNotLost() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 16, 59)
        try harness.write("release-notes", when: .once(harness.date(2026, 12, 1, 17)))
        harness.scheduler.start()
        harness.login = .signedOut
        harness.clock = harness.date(2026, 12, 1, 17, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.isEmpty)
        harness.scheduler.reload()
        #expect(harness.scheduler.jobs.first?.paused == false)
        #expect(harness.scheduler.ledger["release-notes"].runs.first?.problem == .signedOut)

        // Later wakes, and a relaunch, do not fire it again.
        for hour in [18, 19, 23] {
            harness.clock = harness.date(2026, 12, 1, hour)
            harness.scheduler.evaluate()
        }
        harness.scheduler.stop()
        harness.scheduler.start()
        #expect(harness.scheduler.ledger["release-notes"].runs.count == 1)

        harness.login = .signedIn
        harness.scheduler.runNow("release-notes")
        #expect(harness.opened.count == 1)
        harness.scheduler.reload()
        #expect(harness.scheduler.jobs.first?.paused == true, "paused once its tab opened")
    }

    /// Each run is an agent session that never exits. A new run closes an
    /// earlier run's tab that finished and nobody typed into; one the user
    /// typed into, or one still working, stays.
    @Test func aNewRunClosesFinishedRunsTabsThatNobodyTypedInto() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()

        harness.scheduler.runNow("triage")
        let first = try #require(harness.scheduler.ledger["triage"].runs.first)
        let firstPane = try #require(harness.scheduler.pane(for: first.id))
        harness.act("◐ Triage", in: firstPane)
        harness.act("✳ Triage", in: firstPane)
        #expect(harness.scheduler.ledger["triage"].runs.first?.outcome == .done)

        harness.scheduler.runNow("triage")
        #expect(harness.host.tabCount == 2, "the finished run's tab gave way to the new one")
        #expect(harness.scheduler.pane(for: first.id) == nil)
        #expect(harness.scheduler.ledger["triage"].runs.first { $0.id == first.id }?.outcome == .done)
        #expect(
            harness.scheduler.resume(first.id, of: "triage"), "a closed run can still be continued")
        #expect(harness.opened.last?.command.hasPrefix("claude --resume ") == true)
        let resumed = try #require(harness.scheduler.pane(for: first.id))
        harness.act("◐ Triage", in: resumed)
        harness.act("✳ Triage", in: resumed)
        #expect(harness.scheduler.ledger["triage"].runs.first { $0.id == first.id }?.outcome == .done)
        // The user typed into it: theirs now, finished or not.
        resumed.userInputCount += 1

        let second = try #require(harness.scheduler.ledger["triage"].runs.first)
        let secondPane = try #require(harness.scheduler.pane(for: second.id))
        harness.act("◐ Triage", in: secondPane)
        let tabs = harness.host.tabCount
        harness.scheduler.runNow("triage")
        #expect(harness.host.tabCount == tabs + 1, "a working run and a tab the user typed into both stay")
        #expect(harness.scheduler.pane(for: first.id) != nil)
        #expect(harness.scheduler.pane(for: second.id) != nil)
    }

    /// A command a startup question swallowed left its run working for
    /// ever, skipping every later time. With no agent after the allowance,
    /// the run is stopped and says why, and the next time runs.
    @Test func aRunWhoseAgentNeverStartsIsStoppedAndDoesNotHoldUpTheNext() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        harness.clock = harness.date(2026, 12, 1, 8, 58)
        try harness.write("triage", schedule: "0 9 * * *")
        harness.scheduler.start()
        harness.scheduler.runNow("triage")
        harness.scheduler.refreshRuns()
        #expect(harness.scheduler.ledger["triage"].runs.first?.outcome == .working, "still starting")

        harness.clock = harness.clock.addingTimeInterval(RunRules.startAllowance)
        harness.scheduler.refreshRuns()
        let run = try #require(harness.scheduler.ledger["triage"].runs.first)
        #expect(run.outcome == .stopped)
        #expect(run.problem == .agentDidNotStart)

        harness.clock = harness.date(2026, 12, 1, 9, 0, 1)
        harness.scheduler.evaluate()
        #expect(harness.opened.count == 2, "not skipped")
    }

    @Test func aCommandIsTypedOnlyOnceTheShellIsAtItsPrompt() {
        func ready(
            _ elapsed: TimeInterval, atPrompt: Bool = false, integrated: Bool = false, output: Bool = false,
            quiet: TimeInterval = 0
        ) -> Bool {
            PromptWait.ready(
                elapsed: elapsed, atPrompt: atPrompt, integrated: integrated, sawOutput: output, quietFor: quiet)
        }
        #expect(ready(0.1, atPrompt: true, integrated: true), "the line editor said it reads input")
        #expect(!ready(3, integrated: true, output: true, quiet: 2), "a quiet startup file is not a prompt")
        #expect(!ready(1, output: true, quiet: 0.1), "output still coming")
        #expect(ready(1, output: true, quiet: PromptWait.quiet), "output came and settled")
        #expect(!ready(5), "nothing printed yet")
        #expect(ready(PromptWait.limit, integrated: true), "never later than the limit")
    }

    /// "The user typed here" counts keys and pastes, never the command a
    /// run typed for them, so a run's tab is the scheduler's to close until
    /// someone acts in it.
    @Test func onlyTheUsersOwnInputCountsAsTypingIntoATab() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        let pane = try #require(harness.host.openTab(select: false))
        pane.send(afterPrompt: "true")
        #expect(pane.userInputCount == 0)
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        pane.handle(key, action: .press)
        #expect(pane.userInputCount == 1)
    }

    /// The sidebar lists each job under the tabs: when it runs next, or
    /// why it will not, and a click goes where the job is happening.
    @Test func theSidebarListsEachJobAndAClickGoesToItsRun() throws {
        let harness = try Harness(at: Date())
        defer { harness.teardown() }
        #expect(TabbedPaneHost.scheduledJobs(harness.scheduler, at: harness.clock).isEmpty, "not started")

        harness.clock = harness.date(2026, 12, 1, 10)
        try harness.write("triage", schedule: "0 9 * * *")
        try harness.write("sweep", schedule: "0 * * * *")
        try harness.drop("dropped", schedule: "0 9 * * *")
        harness.scheduler.start()
        func line(_ name: String) -> TabBarView.ScheduledJob? {
            TabbedPaneHost.scheduledJobs(harness.scheduler, at: harness.clock).first { $0.name == name }
        }
        #expect(line("triage")?.label == "in 23h")
        #expect(line("triage")?.mood == .idle)
        #expect(line("sweep")?.label == "in 1h")
        #expect(line("dropped")?.label == "needs approval")
        #expect(line("dropped")?.mood == .waiting)

        harness.scheduler.setPaused(true, "sweep")
        #expect(line("sweep")?.label == "paused")
        #expect(line("sweep")?.paused == true)

        // With its run live, the line says so, and a click brings the run's
        // tab forward rather than opening the panel.
        var shown: [String?] = []
        harness.host.jobsPanel.scheduler = harness.scheduler
        harness.host.onShowJob = { shown.append($0) }
        harness.scheduler.revealPane = { pane in
            @MainActor func holds(_ panes: PaneContainerView) -> Bool {
                panes.tree.leaves.contains { panes.view(for: $0) === pane }
            }
            if let index = harness.host.allPanes.firstIndex(where: holds) { harness.host.select(index) }
        }
        harness.scheduler.runNow("triage")
        #expect(line("triage")?.label == "running")
        #expect(line("triage")?.mood == .working)
        #expect(harness.host.activeTabIndex == 0)
        harness.host.selectJob("triage")
        #expect(harness.host.activeTabIndex == 1)
        #expect(shown.isEmpty)

        // With none, the job is shown in the panel.
        harness.host.selectJob("sweep")
        #expect(shown == ["sweep"])
    }
}
