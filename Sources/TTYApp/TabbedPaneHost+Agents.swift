import AppKit
import TTYAttention
import TTYChanges

/// Which agent is where: each one's colour on its tab, and its writes lit
/// in that colour in the panel's tree, with its mark on the row it
/// wrote last. Words about it stay on the activity card.
extension TabbedPaneHost {
    /// The marks of the agents in a tab's panes, in pane order. Seeing
    /// them here is also what enrolls them in the roster.
    func tabAgents(in panes: PaneContainerView, _ palette: ChangesView.Palette) -> [TabBarView.Agent] {
        panes.tree.leaves
            .compactMap { panes.view(for: $0) }
            .compactMap { view in
                AgentRoster.shared.member(for: view).map {
                    TabBarView.Agent(mark: palette.mark($0.slot), mood: view.attention.mood)
                }
            }
    }

    /// Hands the panel's tree what lights its rows. Cheap when nothing
    /// changed: the viewer compares before redrawing.
    func refreshFilesLight() {
        let tree = changesPanel.files
        guard changesPanel.isActive || tree.isActive, let root = changesPanel.controller.root else {
            if tree.light != nil { tree.light = nil }
            return
        }
        let palette = ChangesView.Palette(theme ?? .defaults)
        var agents: [Int: DirectoryLight.Agent] = [:]
        for (pane, member) in AgentRoster.shared.live() {
            guard let agent = (pane as? TerminalView)?.attention.agent else { continue }
            agents[member.serial] = DirectoryLight.Agent(
                mark: palette.mark(member.slot), glyph: AgentRoster.glyph(for: agent.app),
                present: agent.phase == .working || agent.phase == .waiting,
                working: agent.phase == .working)
        }
        let trails = AgentWork.shared.trails(in: realRoot(root))
        tree.light = DirectoryLight(
            root: realRoot(root), history: changesPanel.controller.history, trails: trails, agents: agents)
    }

    /// The one agent working in a repository now, if exactly one is: what
    /// a push from it is put down to.
    func agentWorking(in root: String) -> (colour: NSColor, name: String)? {
        let palette = ChangesView.Palette(theme ?? .defaults)
        let working = AgentWork.shared.working(in: realRoot(root), grace: 10).map {
            ($0.member.serial, palette.agent($0.member.slot), $0.turn.name)
        }
        guard Set(working.map(\.0)).count == 1, let only = working.first else { return nil }
        return (only.1, only.2)
    }

    /// The panes standing in each checkout, by its root: every window's
    /// agents, and this window's other panes.
    func occupants() -> [String: [WorktreesView.Occupant]] {
        let palette = ChangesView.Palette(theme ?? .defaults)
        var found: [String: [WorktreesView.Occupant]] = [:]
        var seen: Set<ObjectIdentifier> = []
        let focused = homePanes?.focusedView
        for agent in AgentWork.shared.agents() {
            seen.insert(ObjectIdentifier(agent.view))
            guard let root = agent.checkout?.root else { continue }
            found[root, default: []].append(
                .init(
                    view: agent.view, mark: palette.mark(agent.member.slot), mood: agent.view.attention.mood,
                    name: agent.name, isFocused: agent.view === focused))
        }
        for view in allPanes.flatMap(\.terminalViews) where !seen.contains(ObjectIdentifier(view)) {
            guard let root = view.currentDirectory.flatMap({ Checkouts.shared.checkout(for: $0) })?.root else {
                continue
            }
            let what = view.isCompanion ? "Companion" : view.attention.runningCommand ?? "Shell"
            found[root, default: []].append(
                .init(
                    view: view, mark: nil, mood: view.attention.mood, name: Untrusted.text(what, limit: 60),
                    isFocused: view === focused))
        }
        return found
    }

    /// Every pane in every tab, named for the Running section: its title,
    /// else what runs in it.
    func runningPanes() -> [RunningPane] {
        allPanes.enumerated().flatMap { index, panes in
            panes.tree.leaves.compactMap { leaf -> RunningPane? in
                guard let view = panes.view(for: leaf) else { return nil }
                let title =
                    view.session.withTerminal { $0.title } ?? view.runningProgram
                    ?? (tabBar.tabs.indices.contains(index) ? tabBar.tabs[index].title : nil)
                    ?? "Tab \(index + 1)"
                return RunningPane(key: ObjectIdentifier(view), title: title, view: view)
            }
        }
    }

    /// Points the sections that watch more than the panel shows -- CI --
    /// at the focused pane's repository, panel open or not.
    func followIntegrations(directory: String?) {
        let root: String? = directory.flatMap { directory in
            if let known = repositoryRoots[directory] { return known }
            if repositoryRoots.count > 64 { repositoryRoots.removeAll() }
            let found = Repository.root(containing: directory)
            repositoryRoots[directory] = found
            return found
        }
        ciPanel.follow(directory: directory, repository: root)
    }

    /// FSEvents and the panel's tree speak real paths; a repository
    /// found from a pane's directory may not be spelled as one.
    func realRoot(_ root: String) -> String {
        if let known = realRoots[root] { return known }
        if realRoots.count > 64 { realRoots.removeAll() }
        let real = RepositoryWatcher.realPath(root)
        realRoots[root] = real
        return real
    }
}
