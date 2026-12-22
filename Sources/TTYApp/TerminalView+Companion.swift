import AppKit
import TTYAttention
import TTYVT

/// A companion: the user's own terminal beside an agent, whose commands
/// the agents in its tab may read -- filtered -- and never type into.
extension TerminalView {
    /// How many commands a companion keeps. Their output is not copied, only
    /// pinned, so this costs a few references, not the text.
    static let companionCommandLimit = 100

    func companionChanged() {
        session.withTerminal { $0.keepCommands(isCompanion ? Self.companionCommandLimit : 0) }
        // What it learned is secret is forgotten with the role: never
        // written down, and of no use to a pane nobody reads.
        if !isCompanion {
            companionFilter = CompanionFilter(rules: companionFilter.rules)
            companionReadAt = nil
        }
        onCompanionChanged?(self)
    }

    /// The commands a companion withholds, from the settings.
    public var companionRules: CompanionRules {
        get { companionFilter.rules }
        set { companionFilter.rules = newValue }
    }

    /// Programs that are coding agents, by the name the tty's foreground
    /// process has: what pauses a companion before the agent says a word.
    static let agentPrograms: Set<String> = [
        "claude", "codex", "gemini", "opencode", "pi", "aider", "goose", "amp", "copilot", "cursor-agent",
        "crush", "qwen", "droid",
    ]

    /// The agent running in this companion, if one is. A companion is for
    /// the user's own commands; while an agent runs in it, it shares nothing.
    public var agentInCompanion: String? { isCompanion ? agentInCompanionIfMade : nil }

    /// Why a companion's commands cannot be read now.
    public enum CompanionRefusal: Error, Equatable, CustomStringConvertible {
        case notACompanion
        case agentRunning(String)
        case noShellIntegration

        public var description: String {
            switch self {
            case .notACompanion: "this tab has no companion pane"
            case .agentRunning(let agent):
                "the companion is paused: \(agent) is running in it, and a companion shares only the user's own commands"
            case .noShellIntegration:
                "the companion's shell has no shell integration, so it cannot tell one command from the next and shares nothing"
            }
        }
    }

    /// The title and foreground program to list this pane under for the
    /// programs that ask. Neither for a companion: shells put the running
    /// command in the title, and either would tell what `companionCommands`
    /// withholds.
    public var listing: (title: String?, program: String?) {
        guard !isCompanion else { return (nil, nil) }
        return (session.withTerminal { $0.title }, session.process.foregroundProgram)
    }

    /// The last `count` commands run here, filtered for an agent to read,
    /// newest last. `failedOnly` keeps those that finished with an error.
    /// Reading flashes the pane's companion mark, so the user sees when an
    /// agent looked.
    public func companionCommands(count: Int, failedOnly: Bool = false) throws(CompanionRefusal) -> [SharedCommand] {
        guard isCompanion else { throw .notACompanion }
        if let agent = agentInCompanion { throw .agentRunning(agent) }
        // The input mark (OSC 133;B) is the integration saying it is there.
        guard inputMarks > 0 else { throw .noShellIntegration }

        // The output of what will be returned, and of what is withheld, whose
        // output is read for the secrets it reveals; no one else's.
        let filter = companionFilter
        let commands = session.withTerminal { terminal in
            let lines = terminal.recentCommands(outputOf: { _ in false })
            let eligible = lines.filter { !failedOnly || ($0.finished != nil && ($0.exitCode ?? 0) != 0) }
            var wanted = Set(eligible.suffix(max(1, count)).map(\.serial))
            for command in lines where filter.reason(toWithhold: command.line) != nil { wanted.insert(command.serial) }
            return terminal.recentCommands(outputOf: wanted.contains)
        }
        // Reading a command's output reads the history back, uncompressed.
        session.noteHistoryRead()
        var shared = companionFilter.share(commands)
        if failedOnly {
            shared = shared.filter { $0.command.finished != nil && ($0.command.exitCode ?? 0) != 0 }
        }
        shared = Array(shared.suffix(max(1, count)))
        for index in shared.indices {
            shared[index].command.directory = shared[index].command.directory
                .flatMap(TabDetails.path(fromReported:)).map(TabDetails.abbreviate)
        }
        companionReadAt = Date()
        onCompanionChanged?(self)
        return shared
    }

    /// Whether the companion mark should be lit now: for a moment after an
    /// agent read the pane.
    var companionJustRead: Bool {
        guard let read = companionReadAt else { return false }
        return Date().timeIntervalSince(read) < Self.companionFlash
    }

    static let companionFlash: TimeInterval = 0.8
}
