import AppKit
import TTYAttention
import TTYChanges
import TTYSchedule

extension TerminalView {
    /// Posted with the pane as its object whenever a pane's attention
    /// changes, in any window: what a scheduled run's state is read from.
    public static let attentionDidChange = Notification.Name("scry.pane.attentionDidChange")
}

/// Runs scheduled jobs: reads the jobs folder, decides what is due, and
/// starts each run as a tab of its own that the user can open, answer or
/// pick up again later.
///
/// One timer, armed for the earliest next run, never a poll: a schedule
/// that fires twice a day wakes the app twice a day. It is a wall-clock
/// Dispatch timer, re-armed on wake, a clock change and a time-zone change,
/// since the clock timers run on stops during sleep and a local "9:00"
/// moves with the zone. Times missed while asleep or quit are caught up
/// once, on launch or wake (`JobPlanner`).
@MainActor
public final class JobScheduler {
    /// Posted when jobs, problems or runs change, for every window's panel.
    public static let didChange = Notification.Name("scry.jobs.didChange")

    public let folder: JobsFolder
    private let ledgerURL: URL
    /// Prompt files, beside the ledger.
    private let stateDirectory: URL

    public private(set) var jobs: [Job] = []
    /// Why each job file that does not parse failed, by name.
    public private(set) var problems: [String: String] = [:]
    /// Why the run history could not be read, when it could not.
    public private(set) var ledgerProblem: String?
    /// The folder the run history is in, with any unreadable copy of it.
    public var historyFolder: URL { stateDirectory }
    public private(set) var ledger = JobLedger()
    /// When the timer is armed for, for the panel and for tests.
    public private(set) var nextWake: Date?
    /// The digest of the bytes each job in `jobs` was read from: what an
    /// approval from the panel approves, so it is always of what the panel
    /// showed, never of a file changed since.
    private var digests: [String: String] = [:]

    var calendar: Calendar = .autoupdatingCurrent
    var now: () -> Date = Date.init

    /// Opens a run's tab in `directory`, behind the one in front, and types
    /// `command` into its shell. Set by the app, which picks the window.
    public var openRun: ((_ directory: String, _ command: String) -> TerminalView?)?
    /// Brings a run's pane to the front, in whichever window holds it.
    public var revealPane: ((TerminalView) -> Void)?
    /// Tells the user a run could not start while they may not be looking.
    public var notifier: DesktopNotifier?
    /// Asks an agent's CLI whether it is signed in, and answers on the main
    /// actor. Off the main thread by default: the CLI takes a moment.
    var checkLogin: (Agent, @escaping @MainActor @Sendable (AgentLogin) -> Void) -> Void = { agent, done in
        DispatchQueue.global(qos: .userInitiated).async {
            let login = agent.checkLogin()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(login) } }
        }
    }
    /// The git that makes and removes runs' worktrees, with the
    /// repository's own programs turned off.
    var git: GitChanges? = GitChanges.locate()

    private struct Live {
        /// Follows the job when it is renamed.
        var job: String
        weak var pane: TerminalView?
        /// When its tab opened, for how long its agent has had to show.
        let opened: Date
        /// The pane's input count when it opened: anything more is the
        /// user's typing, and the tab is theirs.
        let inputBaseline: Int
        /// An agent has shown itself in the pane since it opened.
        var agentShown = false
    }
    /// The panes of runs started this launch, by run.
    private var live: [UUID: Live] = [:]
    private var timer: DispatchSourceTimer?
    private var watcher: JobsWatcher?
    private var observers: [NSObjectProtocol] = []
    private var started = false
    /// Whether it has been started: windows show jobs only then.
    public var isRunning: Bool { started }

    public init(folder: JobsFolder, stateDirectory: URL) {
        self.folder = folder
        self.stateDirectory = stateDirectory
        ledgerURL = stateDirectory.appendingPathComponent("jobs.json")
    }

    /// The standard places: `<config>/jobs` for the files, Application
    /// Support for what happened.
    public static func standard(configDirectory: URL) -> JobScheduler {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scry", isDirectory: true)
        return JobScheduler(
            folder: JobsFolder(url: configDirectory.appendingPathComponent("jobs", isDirectory: true)),
            stateDirectory: support)
    }

    // MARK: - Lifecycle

    /// - Parameter catchingUp: false when the user has just turned jobs on:
    ///   like resuming a paused job, that runs nothing that came due while
    ///   they were off.
    public func start(catchingUp: Bool = true) {
        guard !started else { return }
        started = true
        (ledger, ledgerProblem) = JobLedger.load(from: ledgerURL, now: now())
        // Runs live at the last quit went with it.
        ledger.closeLiveRuns(at: now())
        if !catchingUp { for name in Array(ledger.jobs.keys) { ledger[name].checked = nil } }
        reload()
        // Their tabs went too, so their worktrees are done with.
        for (name, history) in ledger.jobs {
            for run in history.runs where run.worktree?.state == .inUse { tidyWorktree(of: run.id, in: name) }
        }

        let watcher = JobsWatcher(folder: folder.url) { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        watcher.start()
        self.watcher = watcher

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.evaluate() }
            })
        let center = NotificationCenter.default
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.evaluate() }
                })
        }
        observers.append(
            center.addObserver(forName: TerminalView.attentionDidChange, object: nil, queue: .main) {
                [weak self] _ in
                // Any pane's change: reading the few live runs' panes is
                // cheaper than working out which pane it was.
                MainActor.assumeIsolated {
                    guard let self, !self.live.isEmpty else { return }
                    self.refreshRuns()
                }
            })
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        nextWake = nil
        watcher?.stop()
        watcher = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        started = false
    }

    /// Reads the folder again: a job added, edited, paused or removed, by
    /// the sheet or by hand.
    func reload() {
        // A file from before `once:` is rewritten to it once, so its moment
        // stops moving; an approval of the old bytes is of the new.
        for (name, digests) in folder.migrateOldRunOnceFiles(now: now()) where ledger[name].approves(digests.old) {
            ledger[name].approval = digests.new
        }
        let contents = folder.load()
        jobs = contents.jobs
        problems = contents.problems
        digests = contents.digests
        // A file that does not parse right now -- caught mid-save, a typo --
        // keeps its history: when it is fixed it is the same job, with the
        // same times to catch up.
        ledger.keep(only: Set(jobs.map(\.name)).union(problems.keys))
        evaluate()
    }

    // MARK: - Deciding

    /// Acts on whatever is due now, saves, and arms the timer for the next.
    func evaluate() {
        let date = now()
        for job in jobs {
            let (decision, checked) = JobPlanner.decide(
                job, history: ledger[job.name], approved: !needsApproval(job.name), now: date, calendar: calendar)
            ledger[job.name].checked = checked
            guard let decision else { continue }
            switch decision.action {
            case .run(let caughtUp):
                start(job, scheduled: decision.scheduled, caughtUp: caughtUp)
            case .miss:
                ledger.record(JobRun(scheduled: decision.scheduled, outcome: .missed), for: job.name)
            case .skip:
                ledger.record(JobRun(scheduled: decision.scheduled, outcome: .skipped), for: job.name)
            case .unapproved:
                ledger.record(JobRun(scheduled: decision.scheduled, outcome: .unapproved), for: job.name)
                tellNeedsApproval(job.name)
            }
        }
        refreshRuns(save: false)
        save()
        arm()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func arm() {
        timer?.cancel()
        timer = nil
        nextWake = JobPlanner.nextWake(jobs, ledger: ledger, now: now(), calendar: calendar)
        guard let nextWake else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // A second past the minute, so the time has certainly come; the
        // leeway lets the system batch the wake with others.
        let deadline = DispatchWallTime(
            timespec: timespec(
                tv_sec: Int(nextWake.timeIntervalSince1970) + 1, tv_nsec: 0))
        timer.schedule(wallDeadline: deadline, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.evaluate() } }
        timer.resume()
        self.timer = timer
    }

    // MARK: - Approval

    /// Whether a job's file is not the one the user approved: it runs
    /// nothing on its schedule until they do.
    public func needsApproval(_ name: String) -> Bool { !ledger[name].approves(digests[name]) }

    /// Which reading of a job's file the panel is showing: approve with it,
    /// so a file that changed while the user was reading is not approved.
    public func reading(of name: String) -> String? { digests[name] }

    /// Approves the job's file as it was last read -- what the panel shows
    /// -- and only if that is still the `reading` the user looked at.
    public func approve(_ name: String, reading: String? = nil) {
        guard let digest = digests[name], reading == nil || reading == digest else { return }
        ledger[name].approval = digest
        ledger[name].noticed = nil
        save()
        arm()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// Says once per change of the file that a job did not run for want of
    /// approval: a run that silently never happens is worse than a notice.
    private func tellNeedsApproval(_ name: String) {
        guard let digest = digests[name], ledger[name].noticed != digest else { return }
        ledger[name].noticed = digest
        let why =
            ledger[name].approval == nil
            ? "Its file has not been approved yet." : "Its file changed since it was approved."
        notifier?.announce(
            id: "scry.job.\(name).unapproved", title: "\(name) did not run",
            subtitle: "\(why) Review it in the Scheduled section.")
    }

    /// Sets one key of a job's file, carrying its approval over when the
    /// bytes it changed were the approved ones: pausing a job is not a
    /// change anyone needs to approve.
    private func set(_ key: String, to value: String, of name: String) {
        guard let digests = try? folder.set(key, to: value, of: name) else { return }
        if ledger[name].approves(digests.old) { ledger[name].approval = digests.new }
        if self.digests[name] == digests.old { self.digests[name] = digests.new }
    }

    // MARK: - Runs

    /// Starts a run of `name` now, whatever its schedule says. Asked for by
    /// the user, so it approves the file as the panel shows it; given the
    /// `reading` the user reviewed, nothing runs if the file has changed.
    public func runNow(_ name: String, reading: String? = nil) {
        guard let job = jobs.first(where: { $0.name == name }), reading == nil || reading == digests[name] else {
            return
        }
        if needsApproval(name) { approve(name) }
        start(job, scheduled: now(), caughtUp: false)
        save()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func start(_ job: Job, scheduled: Date, caughtUp: Bool) {
        let id = UUID()
        let session = job.agent.namesItsSession ? UUID() : nil
        let directory = job.expandedFolder()
        let tree =
            job.isolation == .worktree
            ? RunWorktree.relativePath(job: job.name, stamp: Self.stamp.string(from: now())) : nil
        var run = JobRun(
            id: id, scheduled: scheduled, started: now(), outcome: .working, caughtUp: caughtUp, session: session,
            directory: tree.map { directory + "/" + $0 } ?? directory)
        let promptFile: URL
        do {
            promptFile = try writePrompt(job.prompt, for: id)
        } catch {
            run.outcome = .failed
            run.ended = now()
            run.problem = .couldNotStart
            ledger.record(run, for: job.name)
            return
        }
        // Recorded now, as live, so a time that comes due while the check
        // runs is skipped rather than started beside it.
        ledger.record(run, for: job.name)
        let command = job.agent.startCommand(for: job, promptFile: promptFile.path, session: session, worktree: tree)
        // Asked first: a run that starts signed out sits at the CLI's sign-in
        // message in a tab that looks as if it were waiting on the user.
        checkLogin(job.agent) { [weak self] login in
            guard let self else { return }
            if login == .signedOut { return self.fail(id, of: job, because: .signedOut) }
            guard FileManager.default.fileExists(atPath: directory) else {
                return self.fail(id, of: job, because: .couldNotStart)
            }
            guard let tree else { return self.open(id, of: job, in: directory, command: command) }
            // Made before the command is typed, so the folder is there for
            // the `cd` and git runs with the repository's programs off.
            self.makeWorktree(in: directory, at: tree, commit: nil) { base in
                guard let base else { return self.fail(id, of: job, because: .noWorktree) }
                self.ledger.update(id, in: self.ledger.job(of: id) ?? job.name) {
                    $0.worktree = RunWorktree(path: directory + "/" + tree, base: base)
                }
                self.open(id, of: job, in: directory, command: command)
            }
        }
    }

    /// Opens a started run's tab, and tidies the job's earlier runs.
    private func open(_ id: UUID, of job: Job, in directory: String, command: String) {
        guard let pane = openRun?(directory, command) else { return fail(id, of: job, because: .couldNotStart) }
        // Renamed while its sign-in was checked or its worktree made.
        let name = ledger.job(of: id) ?? job.name
        live[id] = Live(job: name, pane: pane, opened: now(), inputBaseline: pane.userInputCount)
        // Paused only now its tab is open: a run that failed its check
        // leaves the job as it was, for the user to run again once the
        // reason is fixed. It is not retried by itself -- the reason, a
        // sign-in or a folder, needs the user, and its time has gone by.
        if !job.repeats {
            set("paused", to: "true", of: name)
            if let index = jobs.firstIndex(where: { $0.name == name }) { jobs[index].paused = true }
        }
        // Looked at again once its agent has had time to show itself, in
        // case nothing in the pane changes to prompt a look.
        DispatchQueue.main.asyncAfter(deadline: .now() + RunRules.startAllowance + 1) { [weak self] in
            MainActor.assumeIsolated { self?.refreshRuns() }
        }
        closeFinishedRuns(of: name, except: id)
        save()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func fail(_ id: UUID, of job: Job, because problem: JobRun.Problem) {
        ledger.update(id, in: ledger.job(of: id) ?? job.name) {
            $0.outcome = .failed
            $0.ended = now()
            $0.problem = problem
        }
        save()
        NotificationCenter.default.post(name: Self.didChange, object: self)
        guard problem == .signedOut else { return }
        let fix = job.agent.signInCommand.map { " Sign in with \($0), or from the run's menu." } ?? ""
        notifier?.announce(
            id: "scry.job.\(job.name).signed-out", title: "\(job.name) did not run",
            subtitle: "\(job.agent.displayName) is not signed in.\(fix)")
    }

    /// Closes the tabs of the job's earlier runs that are finished and
    /// that nobody typed into (`RunRules.runsToClose`). Each is an agent
    /// session that never exits, so a frequent job would otherwise pile up
    /// tabs and processes. Closed as a pane is closed by the user, with
    /// its processes, but with no question: nothing in it is the user's.
    private func closeFinishedRuns(of name: String, except current: UUID) {
        refreshRuns(save: false)
        let open: [RunRules.OpenRun] = live.compactMap { id, entry in
            guard id != current, entry.job == name, let pane = entry.pane, Self.isOpen(pane),
                let run = ledger[name].runs.first(where: { $0.id == id })
            else { return nil }
            return RunRules.OpenRun(id: id, outcome: run.outcome, typed: pane.userInputCount != entry.inputBaseline)
        }
        for id in RunRules.runsToClose(open) {
            guard let pane = live[id]?.pane else { continue }
            var view = pane.superview
            while let current = view, !(current is PaneContainerView) { view = current.superview }
            (view as? PaneContainerView)?.close(pane)
        }
        refreshRuns(save: false)
    }

    /// Opens a tab in the job's folder running the agent's sign-in, for the
    /// user to finish there: Scry never handles the credentials itself.
    @discardableResult
    public func signIn(for name: String) -> Bool {
        guard let job = jobs.first(where: { $0.name == name }), let command = job.agent.signInCommand else {
            return false
        }
        let directory = job.expandedFolder()
        let folder = FileManager.default.fileExists(atPath: directory) ? directory : NSHomeDirectory()
        guard let pane = openRun?(folder, command) else { return false }
        revealPane?(pane)
        return true
    }

    /// The live pane of a run started this launch, if it is still open.
    public func pane(for run: UUID) -> TerminalView? {
        guard let pane = live[run]?.pane, Self.isOpen(pane) else { return nil }
        return pane
    }

    /// Brings a run's pane to the front; false when it has closed.
    @discardableResult
    public func open(_ run: UUID) -> Bool {
        guard let pane = pane(for: run) else { return false }
        revealPane?(pane)
        return true
    }

    /// Picks a finished run up again in a new tab where it ran, through
    /// the agent's own resume; false when the agent cannot be pointed at it.
    /// A worktree removed when its tab closed is made again first, at the
    /// commit it was left at: the agent finds its session by the folder.
    @discardableResult
    public func resume(_ runID: UUID, of name: String) -> Bool {
        guard let job = jobs.first(where: { $0.name == name }),
            let run = ledger[name].runs.first(where: { $0.id == runID }),
            let command = job.agent.resumeCommand(session: run.session)
        else { return false }
        let directory = run.directory ?? job.expandedFolder()
        if let tree = run.worktree, !FileManager.default.fileExists(atPath: tree.path),
            let folder = Self.jobFolder(of: tree.path)
        {
            makeWorktree(in: folder, at: tree.path, commit: tree.head ?? tree.base) { [weak self] made in
                guard made != nil else { return }
                self?.reopen(runID, of: name, in: tree.path, command: command)
            }
            return true
        }
        guard FileManager.default.fileExists(atPath: directory) else { return false }
        return reopen(runID, of: name, in: directory, command: command)
    }

    @discardableResult
    private func reopen(_ runID: UUID, of name: String, in directory: String, command: String) -> Bool {
        guard let pane = openRun?(directory, command) else { return false }
        revealPane?(pane)
        ledger.update(runID, in: name) {
            $0.outcome = .working
            $0.ended = nil
            $0.problem = nil
            $0.worktree?.state = .inUse
        }
        live[runID] = Live(job: name, pane: pane, opened: now(), inputBaseline: pane.userInputCount)
        save()
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return true
    }

    public func setPaused(_ paused: Bool, _ name: String) {
        set("paused", to: paused ? "true" : "false", of: name)
        reload()
    }

    /// Writes a job's file, and removes the old one when it was renamed.
    /// Saved from the sheet, where the user saw all of it, so what it wrote
    /// is approved.
    public func save(_ job: Job, replacing original: String?) throws {
        let digest = try folder.write(job)
        if let original, original != job.name {
            try? folder.trash(original)
            ledger.rename(original, to: job.name)
            // Its open runs go on under the new name, or their ends would be
            // looked for under the old and never found: a run "working" for
            // good, which skips every later time.
            for (id, entry) in live where entry.job == original { live[id]?.job = job.name }
        }
        ledger[job.name].approval = digest
        ledger[job.name].noticed = nil
        reload()
    }

    public func trash(_ name: String) {
        try? folder.trash(name)
        reload()
    }

    /// Reads each live run's state from its pane's attention: the same
    /// moods the tab shows, by `RunRules`. A pane that has closed ends its
    /// run, and its worktree is tidied.
    func refreshRuns(save shouldSave: Bool = true) {
        var changed = false
        let date = now()
        for (id, entry) in live {
            guard let pane = entry.pane, Self.isOpen(pane) else {
                ledger.update(id, in: entry.job) {
                    if $0.isLive {
                        $0.outcome = .stopped
                        $0.ended = date
                    }
                }
                live.removeValue(forKey: id)
                tidyWorktree(of: id, in: entry.job)
                changed = true
                continue
            }
            let attention = pane.attention
            if attention.agent != nil { live[id]?.agentShown = true }
            let observation = RunRules.Observation(
                state: Self.state(attention.mood), agentShown: live[id]?.agentShown == true,
                commandRunning: attention.commandStarted != nil,
                commandEnded: attention.commandStarted == nil && attention.lastCommand != nil, opened: entry.opened)
            guard let update = RunRules.update(for: observation, now: date) else { continue }
            ledger.update(id, in: entry.job) {
                guard $0.outcome != update.outcome || $0.problem != update.problem else { return }
                $0.outcome = update.outcome
                $0.problem = update.problem
                $0.ended = $0.isLive ? nil : date
                changed = true
            }
        }
        if changed && shouldSave {
            save()
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    private static func state(_ mood: PaneAttention.Mood) -> RunRules.PaneState {
        switch mood {
        case .idle: .idle
        case .working: .working
        case .waiting: .waiting
        case .done: .done
        case .failed: .failed
        }
    }

    /// Re-reads live runs' panes first, for a panel about to draw: a tab
    /// closed since sends no attention change.
    public func runs(of name: String) -> [JobRun] {
        if live.values.contains(where: { $0.job == name && !($0.pane.map(Self.isOpen) ?? false) }) {
            refreshRuns()
        }
        return ledger[name].runs
    }

    /// Whether a pane is still in a tab: a closed tab takes its panes out
    /// of the host, and a pane that exits leaves its tab's tree. Its view
    /// can outlive both for a while.
    static func isOpen(_ pane: TerminalView) -> Bool {
        var view = pane.superview
        while let current = view {
            if current is TabbedPaneHost { return true }
            view = current.superview
        }
        return false
    }

    // MARK: - Worktrees

    /// Makes a worktree at `tree` (relative to `folder`, or absolute) at
    /// `commit`, or at the folder's HEAD, and answers with the commit on the
    /// main actor; nil when it could not. Off the main thread: git on a slow
    /// volume must not stall typing.
    private func makeWorktree(
        in folder: String, at tree: String, commit: String?, done: @escaping @MainActor (String?) -> Void
    ) {
        guard let git else { return done(nil) }
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Self.makeWorktree(git, in: folder, at: tree, commit: commit)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(made) } }
        }
    }

    nonisolated private static func makeWorktree(
        _ git: GitChanges, in folder: String, at tree: String, commit: String?
    ) -> String? {
        let head = commit ?? (try? git.run(["rev-parse", "--verify", "HEAD"], in: folder)).map(Self.line)
        guard let head, !head.isEmpty else { return nil }
        // Kept out of `git status` by the repository's own exclude file,
        // which is never committed, rather than a .gitignore that would be.
        if let found = try? git.run(["rev-parse", "--git-path", "info/exclude"], in: folder) {
            let path = Self.line(found)
            let url = URL(fileURLWithPath: path.hasPrefix("/") ? path : folder + "/" + path)
            if let text = RunWorktree.excluding(try? String(contentsOf: url, encoding: .utf8)) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        let add = ["worktree", "add", "--detach", "--", tree, head]
        guard (try? git.run(add, in: folder, timeout: GitChanges.checkoutTimeout, mayFetch: true)) != nil else {
            return nil
        }
        return head
    }

    /// Removes a closed run's worktree when nothing in it would be lost
    /// (`RunWorktree.isRemovable`), and otherwise keeps it and says where,
    /// in the run's history. `git worktree prune` would not do: it only
    /// drops the records of trees already deleted.
    private func tidyWorktree(of id: UUID, in name: String) {
        guard let run = ledger[name].runs.first(where: { $0.id == id }), let tree = run.worktree,
            tree.state == .inUse, live[id] == nil
        else { return }
        guard let git, let folder = Self.jobFolder(of: tree.path) else {
            ledger.update(id, in: name) { $0.worktree?.state = .kept }
            return
        }
        DispatchQueue.global(qos: .utility).async {
            let (removed, head) = Self.removeWorktree(git, at: tree.path, base: tree.base, folder: folder)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self else { return }
                    self.ledger.update(id, in: self.ledger.job(of: id) ?? name) {
                        // Continued in the meantime: it is in use again.
                        guard $0.worktree?.state == .inUse, self.live[id] == nil else { return }
                        $0.worktree?.state = removed ? .removed : .kept
                        $0.worktree?.head = head
                    }
                    self.save()
                    NotificationCenter.default.post(name: Self.didChange, object: self)
                }
            }
        }
    }

    nonisolated private static func removeWorktree(
        _ git: GitChanges, at path: String, base: String, folder: String
    ) -> (removed: Bool, head: String?) {
        guard FileManager.default.fileExists(atPath: path) else { return (true, nil) }
        let head = (try? git.run(["rev-parse", "--verify", "HEAD"], in: path)).map(Self.line)
        let status = try? git.run(RunWorktree.statusArguments, in: path)
        let branches = head.flatMap {
            try? git.run(["for-each-ref", "--contains", $0, "--format=%(refname)", "refs/heads"], in: path)
        }
        let removable = RunWorktree.isRemovable(
            clean: status.map { RunWorktree.isClean($0, in: path) } == true, head: head, base: base,
            onBranch: branches?.isEmpty == false)
        guard removable else { return (false, head) }
        let remove = ["worktree", "remove", "--", path]
        let removed = (try? git.run(remove, in: folder, timeout: GitChanges.checkoutTimeout)) != nil
        return (removed, head)
    }

    /// The job's folder a worktree was made in: the path above its
    /// `.scry/worktrees`.
    nonisolated static func jobFolder(of tree: String) -> String? {
        guard let range = tree.range(of: "/" + Agent.worktreeFolder + "/", options: .backwards) else { return nil }
        return String(tree[..<range.lowerBound])
    }

    nonisolated private static func line(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Files

    /// Writes a run's prompt where only its owner can read it, created
    /// 0600 in a 0700 folder from the first byte rather than tightened
    /// after, which would leave a moment it was readable.
    private func writePrompt(_ prompt: String, for id: UUID) throws -> URL {
        let prompts = stateDirectory.appendingPathComponent("prompts", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: prompts, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A folder made by an older version was 0755.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: prompts.path)
        let url = prompts.appendingPathComponent("\(id.uuidString).txt")
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: Data(prompt.utf8))
        try handle.close()
        return url
    }

    private func save() {
        try? ledger.save(to: ledgerURL)
        // Prompt files of runs the ledger no longer keeps.
        let prompts = stateDirectory.appendingPathComponent("prompts")
        let kept = Set(ledger.jobs.values.flatMap { $0.runs.map { $0.id.uuidString + ".txt" } })
        for file in (try? FileManager.default.contentsOfDirectory(atPath: prompts.path)) ?? []
        where !kept.contains(file) {
            try? FileManager.default.removeItem(at: prompts.appendingPathComponent(file))
        }
    }

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
