import Foundation
import TTYAttention
import TTYIntegrations
import TTYTheme

/// What one tab is doing, pane by pane: what the hover card draws.
///
/// A value built on demand from what the app already knows -- each pane's
/// attention, its foreground process, its directory -- so the card asks
/// nothing of a program and runs nothing. It is built only while the card
/// is open: words about state appear when asked for, never at rest.
public struct TabActivity: Equatable, Sendable {
    public struct Pane: Equatable, Sendable {
        public var mood: PaneAttention.Mood
        public var focused: Bool
        /// Who is doing it: the agent, the command, the program.
        public var what: String
        /// Where it stands, in a word or two.
        public var state: String
        /// When the current phase began, on the uptime clock, for elapsed time.
        public var since: Double?
        public var progress: Double?
        /// The folder and branch.
        public var place: String?
        /// Why it wants the user, when it does.
        public var why: String?
        /// The files this pane's agent and another have both changed, in
        /// words, while nobody has committed them.
        public var overlap: String? = nil
        /// What the agent's last finished turn did, in one line, while the
        /// agent is still in the pane.
        public var lastTurn: String? = nil
        /// What the pane's program reported beneath itself and is still
        /// doing: an agent's subagents.
        public var subtasks: [Subtask] = []
        /// Whether another pane's program opened this one.
        public var opened = false
        /// How the agent's last minutes went, a bar each; empty for none.
        public var trail: [ActivityTrail.Bar] = []
        /// The agent's place in the roster, which is what it is marked by.
        public var agent: Int? = nil
    }

    /// A subagent, or any record a program reports beneath its own.
    public struct Subtask: Equatable, Sendable {
        public var name: String
        public var waiting: Bool
        public var since: Double
    }

    public var title: String
    public var mood: PaneAttention.Mood
    /// The focused pane's folder and branch: where the tab is.
    public var place: String? = nil
    public var panes: [Pane]

    /// Who and what, from a pane's attention and its foreground program.
    ///
    /// The order is the mood's: an agent outranks the command it runs in, a
    /// program blocked on the user outranks one merely running, and a shell
    /// with nothing in front is idle.
    static func describe(
        _ attention: PaneAttention, program: String?
    ) -> (what: String, state: String, since: Double?) {
        if let agent = attention.agent {
            let state =
                switch agent.phase {
                case .ready: "ready"
                case .working: "working"
                case .waiting: "waiting on you"
                case .replied: "replied"
                case .failed: "stopped with an error"
                }
            return (agent.name, state, agent.since)
        }
        let command = attention.runningCommand.flatMap { $0.isEmpty ? nil : $0 }
        if attention.isBlocked {
            return (command ?? program ?? "A program", "waiting on you", attention.commandStarted)
        }
        if let command { return (command, "running", attention.commandStarted) }
        if let program { return (program, "running", nil) }
        if let code = attention.lastExitCode {
            let last = attention.lastCommand.flatMap { $0.isEmpty ? nil : $0 } ?? "Last command"
            return (last, code == 0 ? "finished" : "exited \(code)", nil)
        }
        return ("Shell", "idle", nil)
    }

    /// The last finished turn's summary, shown only while its agent is
    /// still in the pane: a turn from an agent that has left says nothing
    /// about what the pane is doing.
    static func lastTurn(_ journal: PaneJournal, attention: PaneAttention) -> String? {
        guard attention.agent != nil, let turn = journal.lastTurn, let ended = turn.ended else { return nil }
        return Untrusted.text(turn.summary(now: ended), limit: 160)
    }
}

extension TabActivity {
    /// The folder and branch; in a linked worktree, the repository and the
    /// tree's name, which say more than the path to wherever it is kept.
    @MainActor
    static func place(_ directory: String, checkout: Checkout?, branch: String?) -> String {
        guard let checkout, let worktree = checkout.worktree else {
            let folder = TabDetails.abbreviate(directory)
            return branch.map { "\(folder) · \($0)" } ?? folder
        }
        let label = DirectoryBarView.label(worktree: worktree, branch: branch)
        return (["\(checkout.repository)", "worktree \(label.name)"] + (label.branch.map { [$0] } ?? []))
            .joined(separator: " · ")
    }

    /// The activity of one tab's panes.
    @MainActor
    static func gather(title: String, panes: PaneContainerView, branches: inout BranchCache) -> TabActivity {
        var rows: [Pane] = []
        var tabPlace: String?
        let agents = AgentWork.shared.agents()
        for leaf in panes.tree.leaves {
            guard let view = panes.view(for: leaf) else { continue }
            let attention = view.attention
            let (what, state, since) = describe(attention, program: view.runningProgram)
            var place: String?
            if let directory = view.currentDirectory {
                place = Self.place(
                    directory, checkout: Checkouts.shared.checkout(for: directory),
                    branch: branches.branch(for: directory))
            }
            let overlap = AgentWork.shared.overlap(for: view, among: agents).flatMap { overlap in
                overlap.files.isEmpty
                    ? nil
                    : AgentWork.names(of: overlap.others, besides: attention.agent?.name) + " also changed "
                        + AgentWork.names(ofFiles: overlap.files)
            }
            let mood = attention.mood
            let why = mood == .idle ? nil : attention.summary
            if leaf == panes.focused { tabPlace = place }
            rows.append(
                Pane(
                    mood: mood, focused: leaf == panes.focused,
                    // All of it is program text, or made from it.
                    what: Untrusted.text(what, limit: 80),
                    state: state, since: since,
                    progress: attention.progress?.fraction,
                    place: place.map { Untrusted.text($0, limit: 160) },
                    why: why.map { Untrusted.text($0, limit: 200) }.flatMap { $0.isEmpty ? nil : $0 },
                    overlap: overlap,
                    lastTurn: lastTurn(view.journal, attention: attention),
                    subtasks: attention.subtasks.map {
                        Subtask(
                            name: Untrusted.text($0.name, limit: 80), waiting: $0.state == .blocked, since: $0.since)
                    },
                    opened: view.openedBy != nil,
                    trail: ActivityTrail.bars([view.trail], now: ProcessInfo.processInfo.systemUptime),
                    agent: AgentRoster.shared.member(for: view)?.slot
                ))
        }
        return TabActivity(
            title: Untrusted.text(title, limit: 80), mood: panes.mood,
            place: tabPlace.map { Untrusted.text($0, limit: 160) }, panes: rows)
    }
}

extension TabActivity {
    /// What an expanded tab lists under its name, narrower than the card:
    /// where it is, then a line per pane with how it stands and for how
    /// long, and under each what it wants and what runs beneath it.
    @MainActor
    func details(now: Double, marks: ChangesView.Palette? = nil, trails: Bool = true) -> [TabBarView.Detail] {
        var lines: [TabBarView.Detail] = []
        if let place { lines.append(.init(.place, place)) }
        for pane in panes {
            let elapsed = pane.since.map { SpriteSpeech.duration(now - $0) }
            let progress = pane.progress.map { "\(Int(($0 * 100).rounded()))%" }
            lines.append(
                .init(
                    .pane, pane.what,
                    trailing: [pane.state, progress ?? elapsed].compactMap(\.self).joined(separator: " · "),
                    mood: pane.mood, mark: pane.agent.flatMap { marks?.mark($0) }))
            if trails, !pane.trail.isEmpty {
                lines.append(.init(trail: pane.trail, mark: pane.agent.flatMap { marks?.mark($0) }))
            }
            if let why = pane.why, pane.mood == .waiting || pane.mood == .failed {
                lines.append(.init(.reason, why, mood: pane.mood))
            }
            if let overlap = pane.overlap { lines.append(.init(.reason, overlap, mood: .waiting)) }
            lines += pane.subtasks.map { task in
                .init(
                    .subagent, task.name, trailing: SpriteSpeech.duration(now - task.since),
                    mood: task.waiting ? .waiting : .working)
            }
            if let turn = pane.lastTurn, pane.mood != .working, pane.mood != .waiting {
                lines.append(.init(.note, turn))
            }
        }
        return lines
    }
}
