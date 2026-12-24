import TTYVT

/// Whether a pane needs the user, and why.
///
/// Built from the events its terminal raises: bells, notifications, the steps
/// of shell commands, and program-status reports (OSC 7501). A value type, so
/// the rules are testable without a window, a process or a clock -- the
/// caller says whether the pane is visible and what time it is.
///
/// "Visible" means the user is looking at this pane: its window is key, the
/// app is active, and it has focus. An event the user watched happen needs no
/// reminder; one that happened elsewhere waits until they look.
public struct PaneAttention: Equatable, Sendable {
    public enum Level: Int, Comparable, Sendable {
        case none
        /// Output arrived while the user was elsewhere.
        case activity
        /// Something finished while the user was elsewhere.
        case finished
        /// Something needs the user: a bell, a notification, a failed
        /// command, a program blocked on them or reporting an error.
        case alert

        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Notice: Equatable, Hashable, Sendable {
        public var title: String
        public var body: String
    }

    /// One OSC 7501 record. Text fields are already cleaned.
    public struct Record: Equatable, Sendable {
        public var state: TerminalEvent.ProgramStatus.State
        public var need: TerminalEvent.ProgramStatus.Need
        public var progress: Int?
        public var app: String
        public var title: String
        public var message: String
        /// When the record entered its state, on the clock events arrive
        /// with: a report repeating the state keeps it, so a subagent's
        /// elapsed time runs from its start, not its latest tool.
        public var since: Double = 0
        /// Update order, for "the oldest goes first" and "the latest wins".
        var stamp: Int
    }

    /// Work a program reports beneath itself -- an agent's subagents, a
    /// deploy's regions -- while it is under way. Finished ones are not
    /// listed: state shows while it changes.
    public struct Subtask: Equatable, Sendable {
        public var id: String
        /// The record's title, or the last part of its id when it has none.
        public var name: String
        public var state: TerminalEvent.ProgramStatus.State
        public var app: String
        public var since: Double
    }

    /// The records beneath the program's own that are working or blocked,
    /// oldest first, so a row keeps its place as others come and go.
    public var subtasks: [Subtask] {
        records.filter { !$0.key.isEmpty && ($0.value.state == .working || $0.value.state == .blocked) }
            .sorted { $0.value.stamp < $1.value.stamp }
            .map { id, record in
                let name = record.title.isEmpty ? String(id.split(separator: "/").last ?? Substring(id)) : record.title
                return Subtask(id: id, name: name, state: record.state, app: app(of: id), since: record.since)
            }
    }

    /// A coding agent running in the pane, and where its turn stands.
    ///
    /// Read from what the agent reports (OSC 7501, sent by its hooks) or,
    /// failing that, from its title and notifications. Either way it
    /// outranks "a command is running": an agent is one long command, and
    /// what matters is whether it is working or waiting on you.
    public struct Agent: Equatable, Sendable {
        public enum Phase: Equatable, Sendable {
            /// Started, with no turn yet.
            case ready
            /// A turn is running.
            case working
            /// Blocked on the user: a permission, a question.
            case waiting
            /// The turn ended with a reply. The user's move.
            case replied
            /// The turn ended in an error.
            case failed
        }

        public internal(set) var phase: Phase
        /// A stable machine name -- "claude-code", "codex" -- or empty.
        public internal(set) var app: String
        /// When the phase began.
        public internal(set) var since: Double
        /// Whether the agent reports itself. Its title is then not read: a
        /// report is exact and a title is a convention.
        var reported: Bool
        /// The title the phase was read from, so a title that is no agent's
        /// can be told from one that merely stopped spinning.
        var title: String?
        /// Whether `waiting` came from a notification, which says nothing
        /// about when the wait ends.
        var notified: Bool

        /// What the turn is about, as the agent titles it.
        public var task: String? { title.flatMap(AgentTitle.task) }

        /// What to call it in a sentence.
        public var name: String {
            if let known = Self.name(ofApp: app) { return known }
            return app.isEmpty ? "The agent" : app.prefix(1).uppercased() + app.dropFirst()
        }

        /// A known agent's name for its machine name, which is what its
        /// hooks report: "claude-code" reads as Claude everywhere it shows.
        public static func name(ofApp app: String) -> String? {
            switch app {
            case "claude-code", "claude": "Claude"
            case "codex": "Codex"
            case "opencode": "OpenCode"
            case "gemini": "Gemini"
            default: nil
            }
        }
    }

    public enum Progress: Equatable, Sendable {
        case fraction(Double)
        case indeterminate
        case failed(Double?)
        case paused(Double?)
    }

    /// The protocol says keep at most 256 records and allow at least 64.
    static let recordLimit = 256

    public private(set) var records: [String: Record] = [:]
    public private(set) var bell = false
    public private(set) var notification: Notice?
    public private(set) var activity = false
    /// The command line of the command running now, when the shell said.
    public private(set) var runningCommand: String?
    /// When the latest alert arrived, for jumping to the most recent one.
    public private(set) var lastAlert: Double?

    /// The last command's exit status, seen or not, until the next starts.
    /// Unlike `failure`, which is an alert and so only for panes no one was
    /// looking at, this is for things that react to every command.
    public private(set) var lastExitCode: Int32?
    /// The command line `lastExitCode` belongs to, kept as long as it is.
    public private(set) var lastCommand: String?
    /// When the running command started, on the clock events arrive with.
    public private(set) var commandStarted: Double?
    /// The coding agent in the pane, if one has shown itself.
    public private(set) var agent: Agent?
    /// The agent's turn ended while nobody was looking.
    private var agentUnseen = false

    private var failure: (command: String, exitCode: Int32)?
    private var finishedCommand: String?
    private var commandRunning = false
    private var terminalProgress: TerminalEvent.Progress?
    private var nextStamp = 0

    // The alert budget: a burst of five, refilling at one a second, so a
    // program spinning on BEL cannot bounce the dock forever.
    private var tokens = 5.0
    private var refilledAt: Double?
    private var lastRaised: (notice: Notice, at: Double)?

    public init() {}

    public static func == (a: PaneAttention, b: PaneAttention) -> Bool {
        a.records == b.records && a.bell == b.bell && a.notification == b.notification
            && a.activity == b.activity && a.runningCommand == b.runningCommand
            && a.lastAlert == b.lastAlert && a.failure?.command == b.failure?.command
            && a.failure?.exitCode == b.failure?.exitCode
            && a.finishedCommand == b.finishedCommand && a.terminalProgress == b.terminalProgress
            && a.lastExitCode == b.lastExitCode && a.commandRunning == b.commandRunning
            && a.lastCommand == b.lastCommand && a.commandStarted == b.commandStarted
            && a.agent == b.agent && a.agentUnseen == b.agentUnseen
    }

    // MARK: - Input

    /// Applies one event. Returns true when it raised a new alert the user
    /// has not seen -- the cue for anything louder than a badge.
    @discardableResult
    public mutating func apply(_ event: TerminalEvent, visible: Bool, now: Double) -> Bool {
        switch event {
        case .bell:
            noteAgentCalling(now: now)
            guard !visible else { return false }
            bell = true
            return raise(now)

        case .notification(let title, let body):
            noteAgentCalling(now: now)
            guard !visible else { return false }
            let notice = Notice(
                title: Untrusted.text(title, limit: 128),
                body: Untrusted.text(body, limit: 1024)
            )
            notification = notice
            return raise(now, notice: notice)

        case .progress(let progress):
            terminalProgress = progress == .removed ? nil : progress
            return false

        case .programStatus(let report):
            return apply(report, visible: visible, now: now)

        case .command(let step):
            return apply(step, visible: visible, now: now)

        case .workingDirectoryChanged:
            return false
        }
    }

    /// Output arrived. Only matters when nobody was looking.
    public mutating func noteOutput(visible: Bool) {
        if !visible { activity = true }
    }

    /// The user looked at the pane.
    ///
    /// Clears everything that was waiting to be seen. A blocked program stays
    /// blocked: looking does not answer its question.
    public mutating func markSeen() {
        bell = false
        notification = nil
        failure = nil
        finishedCommand = nil
        activity = false
        agentUnseen = false
        records = records.filter { $0.value.state != .done && $0.value.state != .error }
        if !isBlocked { lastAlert = nil }
    }

    // MARK: - Agents

    /// Reads the pane's title for an agent's turn. Polled on the title
    /// timer's beat, like every title. Returns true for a new alert.
    @discardableResult
    public mutating func noteTitle(_ title: String?, visible: Bool, now: Double) -> Bool {
        if agent?.reported == true { return false }
        guard let title, let (signal, app) = AgentTitle.read(title) else {
            guard let current = agent else { return false }
            // No agent's mark. Mid-turn that ends the turn -- Codex drops
            // its spinner for the bare project name -- and after one, a
            // title of its own means the agent has gone.
            if current.phase == .working {
                return move(agentTo: .replied, app: nil, title: title, visible: visible, now: now)
            }
            if title != current.title { agent = nil }
            return false
        }
        switch signal {
        case .working:
            return move(agentTo: .working, app: app, title: title, visible: visible, now: now)
        case .waiting:
            return move(agentTo: .waiting, app: app, title: title, visible: visible, now: now)
        case .resting:
            switch agent?.phase {
            case nil:
                return move(agentTo: .ready, app: app, title: title, visible: visible, now: now)
            case .working?:
                return move(agentTo: .replied, app: app, title: title, visible: visible, now: now)
            case .ready?, .waiting?, .replied?, .failed?:
                // Still resting; Claude retitles its task as it goes.
                agent?.title = title
                return false
            }
        }
    }

    /// The user typed into the pane. A wait known only from a notification
    /// is answered by that, as far as anything here can tell.
    public mutating func noteInput(now: Double) {
        guard let current = agent, current.phase == .waiting, current.notified else { return }
        _ = move(agentTo: .ready, app: nil, title: current.title, visible: true, now: now)
    }

    /// A bell or notification mid-turn is the agent calling for the user:
    /// Claude Code notifies when it shows a permission dialog, if it was
    /// told how. One after the turn is only a reminder that it replied.
    private mutating func noteAgentCalling(now: Double) {
        guard let current = agent, current.phase == .working, !current.reported else { return }
        _ = move(agentTo: .waiting, app: nil, title: current.title, notified: true, visible: true, now: now)
    }

    /// A report on the program's root record is the agent's turn, told
    /// exactly; one about a part of the work is not.
    private mutating func noteAgentReport(_ report: TerminalEvent.ProgramStatus, app: String, now: Double) {
        let phase: Agent.Phase
        switch report.state {
        case .idle: phase = .ready
        case .working: phase = .working
        case .blocked: phase = .waiting
        case .done: phase = .replied
        case .error: phase = .failed
        case .clear:
            agent = nil
            return
        }
        // The report path raises its own alerts.
        _ = move(agentTo: phase, app: app, title: nil, reported: true, visible: true, now: now)
    }

    /// Moves the agent to `phase`, starting one if there is none. Returns
    /// true for a new alert.
    private mutating func move(
        agentTo phase: Agent.Phase, app: String?, title: String?, reported: Bool = false,
        notified: Bool = false, visible: Bool, now: Double
    ) -> Bool {
        let known = { (name: String?) in name.flatMap { $0.isEmpty ? nil : $0 } }
        let app = known(app) ?? known(agent?.app) ?? commandName
        if var current = agent, current.phase == phase {
            current.app = app
            current.title = title
            current.reported = current.reported || reported
            agent = current
            return false
        }
        agent = Agent(
            phase: phase, app: app, since: now, reported: reported || agent?.reported == true,
            title: title, notified: notified)
        switch phase {
        case .working, .ready:
            agentUnseen = false
            return false
        case .replied:
            agentUnseen = !visible
            return false
        case .waiting:
            lastAlert = now
            return visible ? false : raise(now)
        case .failed:
            agentUnseen = !visible
            return visible ? false : raise(now)
        }
    }

    /// The running command's program, as a stand-in for an agent's name.
    private var commandName: String {
        guard let word = runningCommand?.split(separator: " ").first else { return "" }
        return String(word.split(separator: "/").last ?? word)
    }

    private mutating func apply(
        _ report: TerminalEvent.ProgramStatus, visible: Bool, now: Double
    ) -> Bool {
        let id = Untrusted.text(report.id, limit: 256)
        if id.isEmpty { noteAgentReport(report, app: Untrusted.text(report.app, limit: 64), now: now) }
        guard report.state != .clear else {
            // An empty id clears everything; otherwise the record and every
            // record beneath it.
            records =
                id.isEmpty
                ? [:]
                : records.filter {
                    $0.key != id && !$0.key.hasPrefix(id + "/")
                }
            return false
        }

        // A report replaces its record completely: anything it leaves out is
        // gone, not kept from before.
        let since = records[id].flatMap { $0.state == report.state ? $0.since : nil } ?? now
        records[id] = Record(
            state: report.state,
            need: report.need,
            progress: report.progress,
            app: Untrusted.text(report.app, limit: 64),
            title: Untrusted.text(report.title, limit: 128),
            message: Untrusted.text(report.message, limit: 1024),
            since: since,
            stamp: nextStamp
        )
        nextStamp += 1
        if records.count > Self.recordLimit,
            let oldest = records.min(by: { $0.value.stamp < $1.value.stamp })?.key
        {
            records.removeValue(forKey: oldest)
        }

        switch report.state {
        case .blocked:
            lastAlert = now
            return visible ? false : raise(now)
        case .error:
            if visible {
                records.removeValue(forKey: id)
                return false
            }
            return raise(now)
        case .done:
            if visible { records.removeValue(forKey: id) }
            return false
        case .idle, .working, .clear:
            return false
        }
    }

    private mutating func apply(
        _ step: TerminalEvent.CommandStep, visible: Bool, now: Double
    ) -> Bool {
        switch step {
        case .promptStarted:
            // The protocol: a new prompt ends any work the last command was
            // reporting. Results stay until they are seen.
            records = records.filter {
                $0.value.state != .working && $0.value.state != .blocked
            }
            // OSC 9;4 is the running program's to clear, and one that was
            // interrupted or crashed never did.
            terminalProgress = nil
            agent = nil
            agentUnseen = false
            return false
        case .inputStarted:
            return false
        case .outputStarted(let command):
            runningCommand = Untrusted.text(command, limit: 256)
            commandRunning = true
            commandStarted = now
            lastExitCode = nil
            lastCommand = nil
            return false
        case .finished(let exitCode):
            // Shells redraw a prompt on resize; without a command having
            // started, nothing finished.
            guard commandRunning else { return false }
            let command = runningCommand ?? ""
            runningCommand = nil
            commandRunning = false
            commandStarted = nil
            lastExitCode = exitCode
            lastCommand = command
            terminalProgress = nil
            agent = nil
            agentUnseen = false
            guard !visible else { return false }
            if let exitCode, exitCode != 0 {
                failure = (command, exitCode)
                return raise(now)
            }
            finishedCommand = command
            return false
        }
    }

    /// Records an alert and decides whether it is worth raising.
    private mutating func raise(_ now: Double, notice: Notice? = nil) -> Bool {
        lastAlert = now
        if let notice, let last = lastRaised, last.notice == notice, now - last.at < 5 {
            return false
        }
        if let refilledAt { tokens = min(5, tokens + (now - refilledAt)) }
        refilledAt = now
        guard tokens >= 1 else { return false }
        tokens -= 1
        if let notice { lastRaised = (notice, now) }
        return true
    }

    // MARK: - Reading

    /// What the pane is doing, for things that act it out. Most pressing
    /// first: a program waiting on you outranks a failure, which outranks
    /// work in progress.
    public enum Mood: String, CaseIterable, Sendable {
        case idle, working, waiting, done, failed

        /// The mood of several panes together: the most pressing one's.
        public static func mostPressing(_ moods: some Sequence<Mood>) -> Mood {
            moods.max { $0.urgency < $1.urgency } ?? .idle
        }

        private var urgency: Int {
            switch self {
            case .idle: 0
            case .done: 1
            case .working: 2
            case .failed: 3
            case .waiting: 4
            }
        }
    }

    public var mood: Mood {
        if isBlocked { return .waiting }
        if let agent {
            switch agent.phase {
            case .ready: return .idle
            case .working: return .working
            case .waiting: return .waiting
            case .replied: return .done
            case .failed: return .failed
            }
        }
        if failure != nil || records.values.contains(where: { $0.state == .error })
            || (lastExitCode.map { $0 != 0 } ?? false)
        {
            return .failed
        }
        if commandRunning || records.values.contains(where: { $0.state == .working }) || progress != nil {
            return .working
        }
        if lastExitCode == 0 || finishedCommand != nil
            || records.values.contains(where: { $0.state == .done })
        {
            return .done
        }
        return .idle
    }

    /// How the pane stands now, whatever has gone unseen in it: `mood` goes
    /// on showing a failure nobody has looked at after the next command has
    /// started, and even after it succeeds. For a program waiting on the
    /// pane, which asked about the last thing it ran.
    public var latestMood: Mood {
        if isBlocked { return .waiting }
        if agent != nil { return mood }
        if commandRunning || progress != nil || records.values.contains(where: { $0.state == .working }) {
            return .working
        }
        if let lastExitCode { return lastExitCode == 0 ? .done : .failed }
        if records.values.contains(where: { $0.state == .error }) { return .failed }
        if finishedCommand != nil || records.values.contains(where: { $0.state == .done }) { return .done }
        return .idle
    }

    /// An agent's turn ended while nobody was looking. Not an alert -- it
    /// asks nothing of anyone -- but what someone running agents in the
    /// background most wants to hear about.
    public var hasUnseenReply: Bool { agentUnseen && agent?.phase == .replied }

    public var isBlocked: Bool {
        agent?.phase == .waiting || records.values.contains { $0.state == .blocked }
    }

    public var level: Level {
        if bell || notification != nil || failure != nil || isBlocked
            || records.values.contains(where: { $0.state == .error })
            || (agentUnseen && agent?.phase == .failed)
        {
            return .alert
        }
        if finishedCommand != nil || records.values.contains(where: { $0.state == .done })
            || (agentUnseen && agent?.phase == .replied)
        {
            return .finished
        }
        return activity ? .activity : .none
    }

    /// One line saying why the pane wants the user, most urgent reason first.
    public var summary: String? {
        if let (id, record) = latest(.blocked) {
            let who = name(of: id, record)
            let need: String =
                switch record.need {
                case .permission: "needs permission"
                case .question: "has a question"
                case .auth: "needs you to sign in"
                case .none: "is waiting for you"
                }
            return line("\(who) \(need)", record.message)
        }
        if let agent, agent.phase == .waiting {
            return line("\(agent.name) is waiting for you", notification?.body ?? "")
        }
        if let (id, record) = latest(.error) {
            return line("\(name(of: id, record)) failed", record.message)
        }
        if let agent, agentUnseen, agent.phase == .failed { return "\(agent.name) stopped with an error" }
        if let failure {
            return "\(failure.command.isEmpty ? "Command" : failure.command) exited \(failure.exitCode)"
        }
        if let notification {
            return notification.title.isEmpty
                ? notification.body : line(notification.title, notification.body)
        }
        if bell { return "Bell" }
        if let agent, agentUnseen, agent.phase == .replied { return "\(agent.name) replied" }
        if let finishedCommand {
            return "\(finishedCommand.isEmpty ? "Command" : finishedCommand) finished"
        }
        if let (id, record) = latest(.done) {
            return line("\(name(of: id, record)) done", record.message)
        }
        return nil
    }

    /// How far along the pane's work is. A program's own report wins over the
    /// generic progress sequence, and the program itself over its parts.
    public var progress: Progress? {
        let reporting = records.filter {
            ($0.value.state == .working || $0.value.state == .blocked) && $0.value.progress != nil
        }
        if let value = reporting[""]?.progress
            ?? reporting.max(by: { $0.value.stamp < $1.value.stamp })?.value.progress
        {
            return .fraction(Double(value) / 100)
        }
        switch terminalProgress {
        case .value(let value): return .fraction(Double(value) / 100)
        case .indeterminate: return .indeterminate
        case .error(let value): return .failed(value.map { Double($0) / 100 })
        case .paused(let value): return .paused(value.map { Double($0) / 100 })
        case .removed, nil: return nil
        }
    }

    /// The app a record belongs to: its own, or its nearest ancestor's.
    public func app(of id: String) -> String {
        var current: String? = id
        while let key = current {
            if let app = records[key]?.app, !app.isEmpty { return app }
            if key.isEmpty { break }
            current = key.lastIndex(of: "/").map { String(key[..<$0]) } ?? ""
        }
        return ""
    }

    private func latest(_ state: TerminalEvent.ProgramStatus.State) -> (String, Record)? {
        records.filter { $0.value.state == state }
            .max(by: { $0.value.stamp < $1.value.stamp })
            .map { ($0.key, $0.value) }
    }

    private func name(of id: String, _ record: Record) -> String {
        let app = app(of: id)
        if !app.isEmpty { return Agent.name(ofApp: app) ?? app }
        return record.title.isEmpty ? "Program" : record.title
    }

    private func line(_ head: String, _ detail: String) -> String {
        detail.isEmpty ? head : "\(head): \(detail)"
    }
}
