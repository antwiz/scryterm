import CryptoKit
import Foundation

/// Whether a job file is the one the user approved.
///
/// A job runs unattended with whatever permission its file names, so a file
/// anything else wrote -- an agent in a pane can write the jobs folder --
/// must not run on its schedule until the user has seen it. An approval is
/// a SHA-256 of the file's bytes, recorded when the sheet saves the job or
/// the user approves it; any change to the bytes, by hand or by another
/// program, needs approving again.
///
/// This raises the bar for a program that drops or alters a job file. It is
/// not a boundary against code running as the user, which can write the
/// approval beside the ledger as easily as the file.
public enum JobApproval {
    /// The digest an approval is of: SHA-256 of the file's bytes, in hex.
    public static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether `digest`, a file's, is the `approved` one. No digest -- the
    /// file could not be read -- is never approved.
    public static func matches(_ digest: String?, _ approved: String?) -> Bool {
        guard let digest, let approved else { return false }
        return digest == approved
    }
}

/// A run's own git worktree, for a job with `each-run: worktree`.
public struct RunWorktree: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        /// Its run's tab is open, or was at the last quit.
        case inUse
        /// Its tab closed and it held something a removal would lose:
        /// changes, or commits no branch has. Left for the user.
        case kept
        /// Removed with `git worktree remove` once its tab closed.
        case removed
    }

    /// Where it is, absolute.
    public var path: String
    /// The commit it was made at.
    public var base: String
    /// Its HEAD when it was removed, to make it again at if the run is
    /// continued: the agent finds its session by the folder it ran in.
    public var head: String?
    public var state: State

    public init(path: String, base: String, head: String? = nil, state: State = .inUse) {
        self.path = path
        self.base = base
        self.head = head
        self.state = state
    }

    /// Where a run's worktree goes, relative to the job's folder.
    public static func relativePath(job: String, stamp: String) -> String {
        Agent.worktreeFolder + "/" + job + "/" + stamp
    }

    /// The line the repository's exclude file needs so `git status` does not
    /// list the worktrees.
    public static let excludeLine = ".scry/"

    /// `existing` exclude-file text with ``excludeLine`` added; nil when it
    /// is there already. The exclude file is the repository's own and never
    /// committed, unlike a `.gitignore`.
    public static func excluding(_ existing: String?) -> String? {
        let text = existing ?? ""
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.contains(excludeLine) || lines.contains("/" + excludeLine) { return nil }
        return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + excludeLine + "\n"
    }

    /// The arguments for the status ``isClean(_:in:)`` reads. Ignored files
    /// are listed, since removing a worktree deletes them without a word,
    /// and a folder that is ignored whole is one entry.
    public static let statusArguments = ["status", "--porcelain", "-z", "--untracked-files=all", "--ignored=matching"]

    /// Ignored folders and files a tool makes again by itself.
    static let caches: Set<String> = [
        "node_modules", ".build", "DerivedData", ".next", ".nuxt", ".turbo", ".parcel-cache", ".gradle", ".venv",
        "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".DS_Store",
    ]

    /// Whether a status shows nothing a removal would lose. A change or an
    /// untracked file is something; so is an ignored one -- a `.env`, a
    /// report a run was asked for -- unless it is a cache, by its name or by
    /// the `CACHEDIR.TAG` a tool marks one with. Counting caches would keep
    /// every worktree a package was installed in, gigabytes at a time.
    public static func isClean(_ status: Data, in tree: String) -> Bool {
        status.split(separator: 0).allSatisfy { entry in
            let text = String(decoding: entry, as: UTF8.self)
            guard text.hasPrefix("!! ") else { return false }
            let path = String(text.dropFirst(3))
            if path.split(separator: "/").contains(where: { caches.contains(String($0)) }) { return true }
            return path.hasSuffix("/") && FileManager.default.fileExists(atPath: tree + "/" + path + "CACHEDIR.TAG")
        }
    }

    /// Whether a closed run's worktree can go without losing anything: no
    /// changes, tracked, untracked or ignored (``isClean(_:in:)``), and a HEAD that is where it started or that
    /// a branch holds. `git worktree remove` without `--force` refuses a
    /// dirty tree anyway; commits made on a detached HEAD it would drop
    /// silently, which is what the HEAD check is for.
    public static func isRemovable(clean: Bool, head: String?, base: String, onBranch: Bool) -> Bool {
        guard clean, let head else { return false }
        return head == base || onBranch
    }
}

/// The rules for a run once its tab is open: what its pane says about the
/// run, and which earlier runs' tabs a new run may close. Value logic, so
/// each rule is tested without a pane or a clock.
public enum RunRules {
    /// What a run's pane shows, from its attention.
    public enum PaneState: Sendable, Equatable {
        case idle, working, waiting, done, failed
    }

    /// What is known of a run's pane at a moment.
    public struct Observation: Sendable, Equatable {
        public var state: PaneState
        /// An agent has shown itself in the pane at some point since the run
        /// opened -- by its title or its reports.
        public var agentShown: Bool
        /// The shell says a command is running (shell integration).
        public var commandRunning: Bool
        /// The shell says the command ended and a new prompt came.
        public var commandEnded: Bool
        /// When the run's tab opened.
        public var opened: Date

        public init(state: PaneState, agentShown: Bool, commandRunning: Bool, commandEnded: Bool, opened: Date) {
            self.state = state
            self.agentShown = agentShown
            self.commandRunning = commandRunning
            self.commandEnded = commandEnded
            self.opened = opened
        }
    }

    /// How long after its tab opens a run's agent has to show itself: the
    /// prompt is waited for up to ten seconds before the command is typed,
    /// and an agent takes a few more to draw. A run past it with no sign of
    /// an agent is stopped rather than left working, where it would skip
    /// every later time while its tab stayed open.
    public static let startAllowance: TimeInterval = 75

    public struct Update: Sendable, Equatable {
        public var outcome: JobRun.Outcome
        public var problem: JobRun.Problem?
    }

    /// What the run's entry should say now; nil leaves it as it is.
    public static func update(for observation: Observation, now: Date) -> Update? {
        let late = now.timeIntervalSince(observation.opened) >= startAllowance
        if observation.agentShown || observation.commandRunning {
            switch observation.state {
            case .working: return Update(outcome: .working)
            case .waiting: return Update(outcome: .waiting)
            case .done: return Update(outcome: .done)
            case .failed: return Update(outcome: .failed)
            // An agent that started and has not begun a turn is at a
            // question of its own -- a folder's trust, a first-run
            // screen -- which needs the user.
            case .idle: return late && observation.agentShown ? Update(outcome: .waiting) : nil
            }
        }
        // The command came and went with no agent: not found, or it quit at
        // once. Or nothing has shown for too long: the command was likely
        // taken by something else, a startup question or a slow rc file.
        if observation.commandEnded || late { return Update(outcome: .stopped, problem: .agentDidNotStart) }
        return nil
    }

    /// An earlier run of a job whose tab is still open.
    public struct OpenRun: Sendable, Equatable {
        public var id: UUID
        public var outcome: JobRun.Outcome
        /// The user typed or pasted into its pane since it opened.
        public var typed: Bool

        public init(id: UUID, outcome: JobRun.Outcome, typed: Bool) {
            self.id = id
            self.outcome = outcome
            self.typed = typed
        }
    }

    /// Which earlier runs' tabs a new run of the same job closes: those
    /// whose turn has ended and that nobody has typed into. Each run is an
    /// agent session that never exits, so an hourly job would otherwise
    /// leave a day's tabs and processes behind. One still working or
    /// waiting is not finished, and one the user typed into is theirs. A
    /// closed run stays continuable from its history.
    public static func runsToClose(_ open: [OpenRun]) -> [UUID] {
        open.filter { run in
            guard !run.typed else { return false }
            switch run.outcome {
            case .done, .failed, .stopped: return true
            case .working, .waiting, .missed, .skipped, .unapproved: return false
            }
        }.map(\.id)
    }
}
