import Foundation
import TTYPty
import TTYSchedule

/// The conversation a pane's coding agent is in, and the command that opens
/// it again after a restart.
///
/// Saved as the agent's name and the conversation's id, never as a command:
/// the saved session is a file, and a line read from it would be typed into
/// a shell.
public struct AgentConversation: Hashable, Sendable {
    /// The agents that can be told to pick a conversation up again.
    public enum Agent: String, Sendable, CaseIterable {
        case claude
        case codex
        case pi

        /// The agent a command line starts, by its program's name -- the
        /// script's, when what runs is its interpreter.
        init?(commandLine: [String]) {
            func name(_ word: String) -> String { URL(fileURLWithPath: word).lastPathComponent }
            guard let program = commandLine.first else { return nil }
            if let agent = Agent(rawValue: name(program)) {
                self = agent
            } else if ["node", "bun", "deno"].contains(name(program)), commandLine.count > 1,
                let agent = Agent(rawValue: name(commandLine[1]))
            {
                self = agent
            } else {
                return nil
            }
        }
    }

    public var agent: Agent
    /// Which conversation; nil when it could not be told, and the agent's
    /// own list is opened to pick from.
    public var id: UUID?
    /// The folder it was started in, when that is known. The agent looks for
    /// the conversation there, so it is where the pane has to come back.
    public var directory: String?

    public init(agent: Agent, id: UUID?, directory: String? = nil) {
        self.agent = agent
        self.id = id
        self.directory = directory
    }

    /// What picks the conversation up again, typed in the folder the agent
    /// was started in. The id is the only thing in it that varies.
    public var command: String {
        switch agent {
        case .claude: TTYSchedule.Agent.claude.resumeCommand(session: id) ?? "claude --resume"
        case .codex: "codex resume"
        case .pi: "pi --resume"
        }
    }

    // MARK: - Finding it

    /// The conversation of the agent running as `pid`, a pane's foreground
    /// process, or as a child of it when that is a wrapper.
    ///
    /// Claude Code keeps a record of each running process, which names its
    /// conversation, so there is nothing for the user to set up. The others
    /// keep none, and two in one folder could not be told apart, so for them
    /// the command opens the agent's own list.
    ///
    /// - Parameter isAgent: whether the pane shows an agent at work, by its
    ///   title or its reports. Without a record that is what tells a
    ///   conversation from `codex login` or `claude --print`.
    public static func running(
        as pid: pid_t, isAgent: Bool, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AgentConversation? {
        for candidate in [pid] + ProcessInspector.children(of: pid) {
            guard let process = ProcessInspector.process(candidate),
                let agent = Agent(commandLine: process.arguments)
            else { continue }
            if agent == .claude,
                let record = ClaudeRecord.read(for: candidate, started: process.started, home: home)
            {
                // Nothing said yet is nothing to go back to.
                guard record.hasTranscript(home: home) else { return nil }
                return AgentConversation(agent: .claude, id: record.session, directory: record.directory)
            }
            return isAgent ? AgentConversation(agent: agent, id: nil) : nil
        }
        return nil
    }
}

/// What Claude Code writes about each of its running processes, in
/// `~/.claude/sessions/<pid>.json`. Only this file is read: the ones beside
/// it are keys.
struct ClaudeRecord {
    var session: UUID
    var directory: String

    /// The record of `pid`, unless it is not a conversation someone is in,
    /// or was left by an earlier process with the same number.
    static func read(for pid: pid_t, started: Date, home: URL) -> ClaudeRecord? {
        struct File: Decodable {
            var sessionId: String
            var cwd: String
            /// Milliseconds since 1970, taken once the agent is up.
            var startedAt: Double
            var kind: String?
        }
        let url = home.appendingPathComponent(".claude/sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url),
            let file = try? JSONDecoder().decode(File.self, from: data),
            file.kind == nil || file.kind == "interactive",
            // A whole second of slack, for a clock set back a little.
            file.startedAt / 1000 >= started.timeIntervalSince1970 - 1,
            let session = UUID(uuidString: file.sessionId)
        else { return nil }
        return ClaudeRecord(session: session, directory: file.cwd)
    }

    /// Whether anything was said: the transcript is made by the first
    /// message, and `--resume` finds nothing without one.
    func hasTranscript(home: URL) -> Bool {
        let manager = FileManager.default
        let projects = home.appendingPathComponent(".claude/projects")
        let name = session.uuidString.lowercased() + ".jsonl"
        // Filed under the folder's path, with everything but letters and
        // digits a dash; anywhere else only if the agent has since moved.
        let filed = String(directory.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
        if manager.fileExists(atPath: projects.appendingPathComponent(filed + "/" + name).path) { return true }
        let folders = (try? manager.contentsOfDirectory(atPath: projects.path)) ?? []
        return folders.contains { manager.fileExists(atPath: projects.appendingPathComponent($0 + "/" + name).path) }
    }
}

// MARK: - In a pane

/// What a restored pane does with the conversation its agent was in.
public enum ResumeAgents: String, Sendable {
    /// Types the command and leaves Return to the user.
    case type
    /// Runs it.
    case run
    case off
}

extension TerminalView {
    /// A conversation offered to a restored pane that nobody has answered.
    struct OfferedConversation {
        var conversation: AgentConversation
        /// ``userInputCount`` when it was offered.
        var inputCount: Int
    }

    /// The conversation to bring back if the app restarted now: the running
    /// agent's, or one offered here and not yet taken up -- quitting again
    /// before pressing Return must not lose it.
    public var conversation: AgentConversation? {
        if let pid = session.process.foregroundProcess {
            return AgentConversation.running(as: pid, isAgent: attention.agent != nil)
        }
        guard let offered = offeredConversation, offered.inputCount == userInputCount else { return nil }
        return offered.conversation
    }

    /// Where the pane should come back. Not what the shell last reported
    /// while an agent runs: after `cd project && claude` that is still the
    /// folder before, where the agent would not find its conversation.
    func restoredDirectory(resuming conversation: AgentConversation?) -> String? {
        guard let conversation, session.process.foregroundProcess != nil else { return currentDirectory }
        return conversation.directory ?? session.process.workingDirectory ?? currentDirectory
    }

    /// Puts the command that resumes `conversation` at a restored pane's
    /// prompt, and runs it when `mode` says so. A pane the user has already
    /// typed in is left alone: the two would run together on one line.
    public func offer(_ conversation: AgentConversation, mode: ResumeAgents) {
        guard mode != .off else { return }
        offeredConversation = OfferedConversation(conversation: conversation, inputCount: userInputCount)
        send(afterPrompt: conversation.command, submitting: mode == .run, unlessTyped: true)
    }
}
