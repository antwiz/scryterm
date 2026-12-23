import Foundation

/// One run of a job: when it was due, how it went, and what to resume it by.
public struct JobRun: Codable, Sendable, Equatable, Identifiable {
    public enum Outcome: String, Codable, Sendable {
        /// The agent's turn is running.
        case working
        /// The agent asked something and waits for an answer.
        case waiting
        /// The agent finished its turn.
        case done
        /// The command failed, or the agent stopped on an error.
        case failed
        /// Its pane was closed before it finished.
        case stopped
        /// Due while Scry was closed or the Mac asleep, and not caught up.
        case missed
        /// Due while the job's last run was still going.
        case skipped
        /// Due, but its file is not the one that was approved: changed by
        /// hand, by another program, or never approved at all.
        case unapproved
    }

    public var id: UUID
    /// The time it was due, not when it started: a caught-up run says
    /// which time it stood in for.
    public var scheduled: Date
    public var started: Date?
    public var ended: Date?
    public var outcome: Outcome
    /// Run after the time it was due, on launch or wake.
    public var caughtUp: Bool
    /// The id the agent was started with, when it takes one.
    public var session: UUID?
    /// Where it ran: the job's folder or its worktree.
    public var directory: String?
    /// Why it did not start, when that is known.
    public var problem: Problem?
    /// The run's own worktree, for a job with `each-run: worktree`.
    public var worktree: RunWorktree?

    public enum Problem: String, Codable, Sendable {
        /// The agent's CLI is not signed in, or its sign-in expired.
        case signedOut
        /// The folder is gone, or the prompt could not be written.
        case couldNotStart
        /// Its worktree could not be made.
        case noWorktree
        /// The command was typed, and no agent showed itself.
        case agentDidNotStart
    }

    public init(
        id: UUID = UUID(), scheduled: Date, started: Date? = nil, ended: Date? = nil, outcome: Outcome,
        caughtUp: Bool = false, session: UUID? = nil, directory: String? = nil, problem: Problem? = nil,
        worktree: RunWorktree? = nil
    ) {
        self.id = id
        self.scheduled = scheduled
        self.started = started
        self.ended = ended
        self.outcome = outcome
        self.caughtUp = caughtUp
        self.session = session
        self.directory = directory
        self.problem = problem
        self.worktree = worktree
    }

    /// Still going: a new time that comes due now is skipped.
    public var isLive: Bool { outcome == .working || outcome == .waiting }
}

/// What the scheduler remembers between launches: when it last looked at
/// each job, and each job's recent runs, newest first.
///
/// This is state, not settings, so it lives in Application Support rather
/// than beside the job files: a job's file says what it is, the ledger what
/// happened.
public struct JobLedger: Codable, Sendable, Equatable {
    public struct History: Codable, Sendable, Equatable {
        /// Up to when the job's times have been dealt with.
        public var checked: Date?
        public var runs: [JobRun] = []
        /// The digest of the job file's bytes the user approved
        /// (`JobApproval`); nil until they do.
        public var approval: String?
        /// The digest a desktop notice last said needs approval, so each
        /// change is told of once.
        public var noticed: String?

        public init(checked: Date? = nil, runs: [JobRun] = [], approval: String? = nil) {
            self.checked = checked
            self.runs = runs
            self.approval = approval
        }

        /// Whether the file whose bytes have `digest` is the one approved.
        public func approves(_ digest: String?) -> Bool { JobApproval.matches(digest, approval) }
    }

    public static let kept = 30

    public var jobs: [String: History] = [:]

    public init(jobs: [String: History] = [:]) { self.jobs = jobs }

    public subscript(name: String) -> History {
        get { jobs[name] ?? History() }
        set { jobs[name] = newValue }
    }

    /// Records a run at the front of its job's history, dropping the
    /// oldest past `kept` -- but never one still going. A run waiting on an
    /// answer is what the skipped times after it are skipped for, and
    /// forgotten, the next time would start beside it.
    public mutating func record(_ run: JobRun, for name: String) {
        var history = self[name]
        history.runs.insert(run, at: 0)
        while history.runs.count > Self.kept, let oldest = history.runs.lastIndex(where: { !$0.isLive }), oldest > 0 {
            history.runs.remove(at: oldest)
        }
        self[name] = history
    }

    /// The job a run belongs to now, whatever it was called when it began.
    public func job(of id: UUID) -> String? {
        jobs.first { $0.value.runs.contains { $0.id == id } }?.key
    }

    /// Changes a run in place, wherever it is.
    public mutating func update(_ id: UUID, in name: String, _ change: (inout JobRun) -> Void) {
        guard var history = jobs[name], let index = history.runs.firstIndex(where: { $0.id == id }) else { return }
        change(&history.runs[index])
        jobs[name] = history
    }

    /// Moves a job's history to its new name.
    public mutating func rename(_ old: String, to new: String) {
        guard old != new, let history = jobs.removeValue(forKey: old) else { return }
        jobs[new] = history
    }

    /// Forgets jobs whose files are gone.
    public mutating func keep(only names: Set<String>) {
        jobs = jobs.filter { names.contains($0.key) }
    }

    /// Runs that were live when the app last quit cannot still be: their
    /// panes went with it.
    public mutating func closeLiveRuns(at date: Date) {
        for name in jobs.keys {
            for index in jobs[name]!.runs.indices where jobs[name]!.runs[index].isLive {
                jobs[name]!.runs[index].outcome = .stopped
                jobs[name]!.runs[index].ended = date
            }
        }
    }

    // MARK: - The file

    /// Reads the ledger. A file that is there and cannot be read is copied
    /// aside as `<name>.bad-<time>` before an empty ledger replaces it, and
    /// the problem says where: the next save would otherwise overwrite every
    /// job's history without a word.
    public static func load(from url: URL, now: Date = Date()) -> (ledger: JobLedger, problem: String?) {
        guard let data = try? Data(contentsOf: url) else { return (JobLedger(), nil) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let ledger = try? decoder.decode(JobLedger.self, from: data) { return (ledger, nil) }
        let stamp = ISO8601DateFormatter.string(
            from: now, timeZone: .current, formatOptions: [.withYear, .withMonth, .withDay, .withTime])
        let aside = url.deletingLastPathComponent().appendingPathComponent(
            url.lastPathComponent + ".bad-" + stamp)
        do {
            try data.write(to: aside, options: .withoutOverwriting)
            return (JobLedger(), "The run history could not be read; it was kept as \(aside.lastPathComponent).")
        } catch {
            return (JobLedger(), "The run history could not be read, nor kept aside, and starts again.")
        }
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
