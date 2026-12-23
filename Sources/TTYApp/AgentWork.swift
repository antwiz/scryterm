import AppKit
import TTYAttention
import TTYChanges
import TTYIntegrations

/// Which checkout each directory is in, kept for a moment: bars, sections
/// and attribution all ask on the beat, for the same few folders.
@MainActor
final class Checkouts {
    static let shared = Checkouts()

    private var entries: [String: (checkout: Checkout?, at: Date)] = [:]
    private var lists: [String: (checkouts: [Checkout], at: Date)] = [:]
    var lifetime: TimeInterval = 2

    func checkout(for directory: String, now: Date = Date()) -> Checkout? {
        if let entry = entries[directory], now.timeIntervalSince(entry.at) < lifetime { return entry.checkout }
        if entries.count > 128 { entries.removeAll() }
        let checkout = Checkout.containing(directory)
        entries[directory] = (checkout, now)
        return checkout
    }

    /// Every checkout of the same repository, the main one first.
    func all(of checkout: Checkout, now: Date = Date()) -> [Checkout] {
        if let entry = lists[checkout.common], now.timeIntervalSince(entry.at) < lifetime { return entry.checkouts }
        if lists.count > 16 { lists.removeAll() }
        let found = Checkout.all(of: checkout)
        lists[checkout.common] = (found, now)
        return found
    }
}

/// What the agents in every window are doing to the files of each
/// checkout: who wrote what, and which files two of them have both changed.
///
/// One for the app, because the agents that collide need not share a tab
/// or a window.
@MainActor
final class AgentWork {
    static let shared = AgentWork()

    /// An agent running in a pane, and the checkout it is working in.
    struct Agent {
        let view: TerminalView
        let member: AgentRoster.Member
        let turn: PaneAttention.Agent
        let checkout: Checkout?

        var name: String { Untrusted.text(turn.name, limit: 40) }
    }

    /// By the checkout's real root.
    private var trails: [String: AgentTrails] = [:]
    /// What each checkout looked like when its files were last checked.
    private var checked: [String: String] = [:]
    private var checking: Set<String> = []
    private var lastTick = Date.distantPast
    private let git = GitChanges.locate()
    private let queue = DispatchQueue(label: "scry.agent-work", qos: .utility)

    /// Every agent running in any window. An agent is where its own process
    /// is, so one that moved into a worktree is counted there and not in
    /// the checkout its shell was started in.
    func agents() -> [Agent] {
        AgentRoster.shared.live().compactMap { pane, member in
            guard let view = pane as? TerminalView, let turn = view.attention.agent else { return nil }
            return Agent(
                view: view, member: member, turn: turn,
                checkout: view.currentDirectory.flatMap { Checkouts.shared.checkout(for: $0) })
        }
    }

    /// The agents mid-turn in the checkout at `root`, a real path. A turn
    /// that ended less than `grace` seconds ago still counts: what it wrote
    /// is found a moment behind the writing.
    func working(in root: String, grace: Double) -> [Agent] {
        let uptime = ProcessInfo.processInfo.systemUptime
        return agents().filter {
            $0.checkout?.root == root && ($0.turn.phase == .working || uptime - $0.turn.since < grace)
        }
    }

    func trails(in root: String) -> AgentTrails { trails[root] ?? AgentTrails() }

    /// Puts a snapshot's changed files down to the agent that reported
    /// them, else to the one agent working in the checkout, else to nobody.
    func record(_ paths: [String], in root: String, at date: Date) {
        let author = AgentTrails.author(among: working(in: root, grace: 3).map(\.member.serial))
        trails[root, default: AgentTrails()].record(paths, by: author, at: date)
    }

    /// Records a file the agent in `view` says it wrote. It is filed under
    /// the checkout the file is in, wherever the agent itself is. False
    /// when there is no agent there or the file is in no repository.
    @discardableResult
    func report(_ path: String, by view: TerminalView, at date: Date = Date()) -> Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(0), let member = AgentRoster.shared.member(for: view)
        else { return false }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let folder = RepositoryWatcher.realPath(url.deletingLastPathComponent().path)
        guard let checkout = Checkouts.shared.checkout(for: folder, now: date) else { return false }
        let file = (folder as NSString).appendingPathComponent(url.lastPathComponent)
        guard file.hasPrefix(checkout.root + "/") else { return false }
        trails[checkout.root, default: AgentTrails()].report(
            String(file.dropFirst(checkout.root.count + 1)), by: member.serial, at: date)
        return true
    }

    /// Lets go of agents that have left, and of files that were committed.
    ///
    /// Called on the beat, and cheap on almost all of them: git runs only
    /// when a checkout with agents' work in it has moved to another commit,
    /// or one with a contested file has a new contested file or a turn
    /// that began or ended -- the moments when the answer can have changed.
    func tick(now: Date = Date()) {
        // Every window has a beat.
        guard now.timeIntervalSince(lastTick) > 0.5 else { return }
        lastTick = now
        guard !trails.isEmpty else { return }
        let agents = agents()
        let live = Set(agents.map(\.member.serial))
        for root in Array(trails.keys) {
            trails[root]?.keep(agents: live)
            guard let current = trails[root], !current.authors.isEmpty else {
                if trails[root]?.writes.isEmpty == true { trails[root] = nil }
                checked[root] = nil
                continue
            }
            var state = Checkout.head(of: root) ?? ""
            let contested = current.contested.keys.sorted()
            if !contested.isEmpty {
                state += "|" + contested.joined(separator: "\0")
                for agent in agents where agent.checkout?.root == root {
                    state += "|\(agent.member.serial) \(agent.turn.phase)"
                }
            }
            // The first look is where it starts from, not a change, unless
            // there is something to confirm.
            if checked[root] == nil, contested.isEmpty {
                checked[root] = state
                continue
            }
            guard checked[root] != state, !checking.contains(root) else { continue }
            checked[root] = state
            check(root, Array(current.authors.keys.sorted().prefix(500)))
        }
    }

    private func check(_ root: String, _ paths: [String]) {
        guard let git else { return }
        checking.insert(root)
        queue.async { [weak self] in
            let left = try? git.uncommitted(among: paths, root: root)
            Task { @MainActor in
                guard let self else { return }
                self.checking.remove(root)
                if let left { self.trails[root]?.settle(uncommitted: left, among: Set(paths)) }
            }
        }
    }

    // MARK: - Overlap

    /// The other agents in one agent's checkout, and the files it and
    /// another have both changed.
    struct Overlap {
        var root: String
        /// Everyone else in the checkout, or, when there are contested
        /// files, everyone else party to one.
        var others: [Agent]
        /// Contested files, relative to the root, in order.
        var files: [String]
    }

    /// What the agent in `view` shares, or nil when it has its checkout to
    /// itself.
    func overlap(for view: TerminalView, among agents: [Agent]? = nil) -> Overlap? {
        let agents = agents ?? self.agents()
        guard let own = agents.first(where: { $0.view === view }), let root = own.checkout?.root else { return nil }
        let trails = trails(in: root)
        let files = trails.contested(by: own.member.serial)
        let parties = Set(files.flatMap { trails.contested[$0] ?? [] })
        let others = agents.filter {
            $0.view !== view && (files.isEmpty ? $0.checkout?.root == root : parties.contains($0.member.serial))
        }
        return others.isEmpty ? nil : Overlap(root: root, others: others, files: files)
    }

    /// Who the others are, in words, for a tooltip or the card.
    static func names(of others: [Agent], besides own: String?) -> String {
        var counts: [(name: String, count: Int)] = []
        for other in others {
            if let index = counts.firstIndex(where: { $0.name == other.name }) {
                counts[index].count += 1
            } else {
                counts.append((other.name, 1))
            }
        }
        let words = counts.map { name, count in
            count > 1 ? "\(count) \(name == own ? "other " : "")\(name)s" : name == own ? "another \(name)" : name
        }
        return words.count > 1 ? words.dropLast().joined(separator: ", ") + " and " + words.last! : words.first ?? ""
    }

    /// A few file names, and how many more there are.
    static func names(ofFiles files: [String]) -> String {
        let shown = files.prefix(3).map { Untrusted.text(($0 as NSString).lastPathComponent, limit: 60) }
        return shown.joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "")
    }
}

extension TerminalView {
    /// Records a file this pane's agent says it has just written.
    public func reportWrite(_ path: String) { AgentWork.shared.report(path, by: self) }

    /// Which checkout the pane is in, for `scry-ctl list`.
    public var checkoutListing: (root: String, worktree: String?, branch: String?, contested: [String])? {
        guard let checkout = currentDirectory.flatMap({ Checkouts.shared.checkout(for: $0) }) else { return nil }
        return (
            checkout.root, checkout.worktree, checkout.branch, AgentWork.shared.overlap(for: self)?.files ?? []
        )
    }
}
