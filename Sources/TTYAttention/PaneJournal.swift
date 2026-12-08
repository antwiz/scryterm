/// What happened in a pane, kept so it can be told back: each agent turn
/// and what it wrote, the commands that finished, and when the user last
/// looked.
///
/// `PaneAttention` says where things stand now and forgets the rest once
/// it is seen. A recap needs the rest: someone back from ten minutes away
/// wants to know that Claude finished two turns, wrote six files and is
/// waiting on a permission, not only the last of those. A value type fed
/// the same attention the pane already keeps, so the rules are tested
/// without a window or a clock.
public struct PaneJournal: Equatable, Sendable {
    public struct Turn: Equatable, Sendable {
        public enum Outcome: Equatable, Sendable {
            case replied, failed
            /// The agent left, or the turn was interrupted, before it said.
            case stopped
        }

        public var agent: String
        /// What the agent titled the turn, when it does.
        public var task: String?
        public var started: Double
        public var ended: Double?
        public var outcome: Outcome?
        /// How many times the turn stopped to ask the user something.
        public var waits = 0
        /// Files written while the turn ran, relative to the watched folder,
        /// in the order first written.
        public var files: [String] = []

        public init(agent: String, task: String? = nil, started: Double) {
            self.agent = agent
            self.task = task
            self.started = started
        }

        public func duration(now: Double) -> Double { (ended ?? now) - started }

        /// One line: what the turn did, how long it took, how it ended.
        public func summary(now: Double) -> String {
            var parts: [String] = []
            if let task { parts.append(task) }
            parts.append(PaneJournal.duration(duration(now: now)))
            if !files.isEmpty { parts.append(files.count == 1 ? "1 file" : "\(files.count) files") }
            if waits > 0 { parts.append(waits == 1 ? "asked once" : "asked \(waits)×") }
            switch outcome {
            case .replied?: parts.append("replied")
            case .failed?: parts.append("failed")
            case .stopped?: parts.append("stopped")
            case nil: parts.append("still working")
            }
            return parts.joined(separator: " · ")
        }
    }

    public struct Command: Equatable, Sendable {
        public var line: String
        public var exitCode: Int32?
        public var ended: Double

        public init(line: String, exitCode: Int32?, ended: Double) {
            self.line = line
            self.exitCode = exitCode
            self.ended = ended
        }

        public var failed: Bool { exitCode.map { $0 != 0 } ?? false }
    }

    /// What happened since the user last looked.
    public struct Recap: Equatable, Sendable {
        public var away: Double
        /// Turns that ended while away, and the one still running if any.
        public var turns: [Turn]
        /// Files written while away, most recent first.
        public var files: [String]
        public var commands: [Command]

        public init(away: Double, turns: [Turn], files: [String], commands: [Command]) {
            self.away = away
            self.turns = turns
            self.files = files
            self.commands = commands
        }

        public var isEmpty: Bool { turns.isEmpty && files.isEmpty && commands.isEmpty }
    }

    static let turnLimit = 30
    static let commandLimit = 50
    static let writeLimit = 400
    static let filesPerTurnLimit = 200

    public private(set) var turns: [Turn] = []
    public private(set) var commands: [Command] = []
    /// Each written file and when it was last written.
    public private(set) var writes: [String: Double] = [:]
    public private(set) var lastSeen: Double?

    private var phase: PaneAttention.Agent.Phase?
    private var commandStarted: Double?

    public init() {}

    /// The turn running now, if one is.
    public var currentTurn: Turn? { turns.last.flatMap { $0.ended == nil ? $0 : nil } }

    /// The most recent turn that ended.
    public var lastTurn: Turn? { turns.last { $0.ended != nil } }

    // MARK: - Input

    /// Reads the pane's attention after it changed.
    public mutating func observe(_ attention: PaneAttention, now: Double) {
        noteTurn(attention.agent, now: now)
        noteCommand(attention, now: now)
    }

    private mutating func noteTurn(_ agent: PaneAttention.Agent?, now: Double) {
        let previous = phase
        phase = agent?.phase
        guard previous != phase || agent?.task != currentTurn?.task else { return }
        switch agent?.phase {
        case .working?:
            if currentTurn == nil {
                turns.append(Turn(agent: agent?.name ?? "The agent", task: agent?.task, started: now))
                if turns.count > Self.turnLimit { turns.removeFirst(turns.count - Self.turnLimit) }
            } else if let task = agent?.task {
                turns[turns.count - 1].task = task
            }
        case .waiting?:
            guard currentTurn != nil else { return }
            if previous != .waiting { turns[turns.count - 1].waits += 1 }
            if let task = agent?.task { turns[turns.count - 1].task = task }
        case .replied?: end(.replied, now: now)
        case .failed?: end(.failed, now: now)
        case .ready?:
            // A wait answered by typing reads as ready until the agent spins
            // again; the turn is still the same turn.
            if previous != .waiting { end(.stopped, now: now) }
        case nil: end(.stopped, now: now)
        }
    }

    private mutating func end(_ outcome: Turn.Outcome, now: Double) {
        guard currentTurn != nil else { return }
        turns[turns.count - 1].ended = now
        turns[turns.count - 1].outcome = outcome
    }

    private mutating func noteCommand(_ attention: PaneAttention, now: Double) {
        defer { commandStarted = attention.commandStarted }
        // Running a moment ago and not now, with a status: it finished. A
        // program that exited takes its command with it and says nothing.
        guard commandStarted != nil, attention.commandStarted == nil, let line = attention.lastCommand else { return }
        commands.append(Command(line: line, exitCode: attention.lastExitCode, ended: now))
        if commands.count > Self.commandLimit { commands.removeFirst(commands.count - Self.commandLimit) }
    }

    /// Files under the pane's folder were written.
    public mutating func noteWrites(_ paths: [String], now: Double) {
        for path in paths where !path.isEmpty {
            writes[path] = now
            if currentTurn != nil, !turns[turns.count - 1].files.contains(path),
                turns[turns.count - 1].files.count < Self.filesPerTurnLimit
            {
                turns[turns.count - 1].files.append(path)
            }
        }
        if writes.count > Self.writeLimit {
            let oldest = writes.sorted { $0.value < $1.value }.prefix(writes.count - Self.writeLimit)
            for (path, _) in oldest { writes.removeValue(forKey: path) }
        }
    }

    /// The user looked at the pane.
    public mutating func markSeen(now: Double) { lastSeen = now }

    // MARK: - Reading

    /// What happened since the user last looked, when they were away long
    /// enough to have missed something and something happened. Nil before
    /// they have ever looked: there is nothing to come back to.
    public func recap(now: Double, minimumAway: Double = 30) -> Recap? {
        guard let since = lastSeen, now - since >= minimumAway else { return nil }
        let turns = self.turns.filter { $0.ended.map { $0 > since } ?? true }
        let files = writes.filter { $0.value > since }.sorted { $0.value > $1.value }.map(\.key)
        let commands = self.commands.filter { $0.ended > since }
        let recap = Recap(away: now - since, turns: turns, files: files, commands: commands)
        return recap.isEmpty ? nil : recap
    }

    /// `45s`, `4m`, `1h 5m`: a duration as briefly as it reads.
    public static func duration(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m" }
        let minutes = (total % 3600) / 60
        return minutes == 0 ? "\(total / 3600)h" : "\(total / 3600)h \(minutes)m"
    }
}
