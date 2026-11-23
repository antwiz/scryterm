import AppKit
import TTYAttention
import TTYChanges

/// Which agent is where: each one's colour on its tab, and its writes lit
/// in that colour in the panel's tree, with its mark on the row it
/// wrote last. Words about it stay on the activity card.
extension TabbedPaneHost {
    /// The colours of the agents in a tab's panes, in pane order. Seeing
    /// them here is also what enrolls them in the roster.
    func agentColours(in panes: PaneContainerView, _ palette: ChangesView.Palette) -> [NSColor] {
        panes.tree.leaves
            .compactMap { panes.view(for: $0) }
            .compactMap { AgentRoster.shared.member(for: $0) }
            .map { palette.agent($0.slot) }
    }

    /// Puts a snapshot's changed files down to the one agent working in
    /// their repository, in any window, or to nobody.
    func attribute(_ paths: [String], in root: String, at date: Date) {
        let real = realRoot(root)
        let uptime = ProcessInfo.processInfo.systemUptime
        let working = AgentRoster.shared.live().compactMap { pane, member -> Int? in
            guard let view = pane as? TerminalView, let agent = view.attention.agent else { return nil }
            // A turn that ended a moment ago still wrote what git saw
            // only now: snapshots run up to a second behind the writes.
            guard agent.phase == .working || uptime - agent.since < 3,
                let directory = view.currentDirectory
            else { return nil }
            let place = RepositoryWatcher.realPath(directory)
            return place == real || place.hasPrefix(real + "/") ? member.serial : nil
        }
        agentTrails[root, default: AgentTrails()].record(paths, by: AgentTrails.author(among: working), at: date)
    }

    /// Hands the panel's tree what lights its rows. Cheap when nothing
    /// changed: the viewer compares before redrawing.
    func refreshFilesLight() {
        let tree = changesPanel.files
        guard changesPanel.isActive, let root = changesPanel.controller.root else {
            if tree.light != nil { tree.light = nil }
            return
        }
        let palette = ChangesView.Palette(theme ?? .defaults)
        var agents: [Int: DirectoryLight.Agent] = [:]
        for (pane, member) in AgentRoster.shared.live() {
            guard let agent = (pane as? TerminalView)?.attention.agent else { continue }
            agents[member.serial] = DirectoryLight.Agent(
                colour: palette.agent(member.slot), glyph: AgentRoster.glyph(for: agent.app),
                present: agent.phase == .working || agent.phase == .waiting,
                working: agent.phase == .working)
        }
        var trails = agentTrails[root] ?? AgentTrails()
        trails.keep(agents: Set(agents.keys))
        agentTrails[root] = trails
        tree.light = DirectoryLight(
            root: realRoot(root), history: changesPanel.controller.history, trails: trails, agents: agents)
    }

    /// The one agent working in a repository now, if exactly one is: what
    /// a push from it is put down to.
    func agentWorking(in root: String) -> (colour: NSColor, name: String)? {
        let real = realRoot(root)
        let uptime = ProcessInfo.processInfo.systemUptime
        let palette = ChangesView.Palette(theme ?? .defaults)
        let working = AgentRoster.shared.live().compactMap { pane, member -> (Int, NSColor, String)? in
            guard let view = pane as? TerminalView, let agent = view.attention.agent,
                agent.phase == .working || uptime - agent.since < 10, let directory = view.currentDirectory
            else { return nil }
            let place = RepositoryWatcher.realPath(directory)
            guard place == real || place.hasPrefix(real + "/") else { return nil }
            return (member.serial, palette.agent(member.slot), agent.name)
        }
        guard Set(working.map(\.0)).count == 1, let only = working.first else { return nil }
        return (only.1, only.2)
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
