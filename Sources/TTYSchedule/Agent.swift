import Foundation

/// A coding agent's command-line interface, and how a job starts and
/// resumes it.
///
/// A run types its command into a pane's shell, so it is plain what ran and
/// the agent's own interface is what the user answers. The prompt is read
/// from a file by the shell (`"$(cat …)"`) rather than typed: a prompt of
/// several lines, or with quotes in it, would otherwise have to survive
/// being typed into an interactive shell.
public enum Agent: String, Sendable, CaseIterable, Identifiable {
    case claude
    case codex
    case gemini

    public var id: String { rawValue }

    /// The executable's name.
    public var executable: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .gemini: "Gemini CLI"
        }
    }

    /// Models offered by name, best known first. Nil -- the agent's own
    /// default -- is always offered too, and a job file may name any model
    /// the agent accepts.
    public var models: [String] {
        switch self {
        case .claude: ["opus", "sonnet", "haiku"]
        case .codex: ["gpt-5-codex", "gpt-5"]
        case .gemini: ["gemini-2.5-pro", "gemini-2.5-flash"]
        }
    }

    /// Whether a run can be resumed by the session id Scry gives it when
    /// it starts. Only Claude Code takes one (`--session-id`).
    public var namesItsSession: Bool { self == .claude }

    /// Whether letting a run execute commands unasked has been checked
    /// against the agent's real CLI. For Codex and Gemini it maps to turning
    /// approvals off altogether (`--ask-for-approval never`, `yolo`), which
    /// is not offered on documentation alone.
    public var checkedForRun: Bool { self == .claude }

    /// Where a user install puts the agent. A Finder launch has the bare
    /// system `PATH`, so the app's own is no help; the run itself goes
    /// through the user's login shell, which knows better.
    public func locate(home: String = NSHomeDirectory()) -> String? {
        Self.locate(executable, home: home)
    }

    /// The same, for an agent no job can run: onboarding names those too.
    public static func locate(_ executable: String, home: String = NSHomeDirectory()) -> String? {
        let folders = [
            home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", home + "/.npm-global/bin",
            home + "/.bun/bin", home + "/.volta/bin", home + "/bin", "/opt/local/bin",
        ]
        let fm = FileManager.default
        return folders.map { $0 + "/" + executable }.first(where: fm.isExecutableFile(atPath:))
    }

    // MARK: - Commands

    /// Where a run's worktree goes, under the job's folder: inside it, so a
    /// folder Claude Code was told to trust covers the worktree too. A new
    /// folder anywhere else gets its "do you trust this folder?" check, and
    /// an unattended run would wait on it.
    public static let worktreeFolder = ".scry/worktrees"

    /// The line a run types in the job's folder: into its worktree at
    /// `worktree`, relative to the folder and under ``worktreeFolder``
    /// (`RunWorktree.relativePath`), when it has one -- made beforehand, so
    /// the line is only a `cd` -- then the agent with the
    /// job's model and permission and the prompt read from `promptFile`.
    ///
    /// The prompt is a positional argument after the options, and a prompt
    /// is often a Markdown list: a first line of `- fix the tests` would be
    /// read as an option the CLI does not know. So it goes after `--`, which
    /// ends the options for Claude Code (a Commander CLI) and Codex (a clap
    /// CLI) alike. Gemini CLI takes it as the value of
    /// `--prompt-interactive`, and its parser (yargs) reads a separate value
    /// that starts with `-` as the next option; joined with `=` it is the
    /// value whatever it starts with. Codex's and Gemini's forms are from
    /// how those parsers treat arguments, not from a checked install.
    public func startCommand(
        for job: Job, promptFile: String, session: UUID?, worktree: String?
    ) -> String {
        let prompt = "\"$(cat \(Shell.quote(promptFile)))\""
        var words = [executable]
        switch self {
        case .claude:
            if let model = job.model { words += ["--model", Shell.quote(model)] }
            words += ["--permission-mode", claudeMode(job.permission)]
            if let session { words += ["--session-id", session.uuidString.lowercased()] }
            words += ["--", prompt]
        case .codex:
            if let model = job.model { words += ["--model", Shell.quote(model)] }
            switch job.permission {
            case .read: words += ["--sandbox", "read-only"]
            case .edit: words += ["--sandbox", "workspace-write"]
            case .run: words += ["--sandbox", "workspace-write", "--ask-for-approval", "never"]
            }
            words += ["--", prompt]
        case .gemini:
            if let model = job.model { words += ["--model", Shell.quote(model)] }
            switch job.permission {
            case .read: words += ["--approval-mode", "default"]
            case .edit: words += ["--approval-mode", "auto_edit"]
            case .run: words += ["--approval-mode", "yolo"]
            }
            words.append("--prompt-interactive=" + prompt)
        }
        let agent = words.joined(separator: " ")
        guard let worktree else { return agent }
        return "cd \(Shell.quote(worktree)) && \(agent)"
    }

    /// The line that picks a finished run up again, in the folder it ran
    /// in; nil when the agent cannot be pointed at that run.
    public func resumeCommand(session: UUID?) -> String? {
        switch self {
        case .claude: session.map { "claude --resume \($0.uuidString.lowercased())" }
        case .codex: "codex resume"
        case .gemini: nil
        }
    }

    /// Claude Code's permission modes: plan reads and proposes, acceptEdits
    /// edits without asking, auto lets its classifier allow commands too.
    func claudeMode(_ permission: Job.Permission) -> String {
        switch permission {
        case .read: "plan"
        case .edit: "acceptEdits"
        case .run: "auto"
        }
    }
}

/// POSIX shell quoting for words typed into a pane.
public enum Shell {
    public static func quote(_ word: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:@%+=")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(safe.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
