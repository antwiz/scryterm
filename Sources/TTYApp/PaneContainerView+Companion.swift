import AppKit
import TTYAttention
import TTYPanes

/// The tab's companion: at most one pane, the user's own terminal, whose
/// commands the agents in the tab may read.
extension PaneContainerView {
    /// The companion pane, if the tab has one.
    public var companion: TerminalView? { terminalViews.first { $0.isCompanion } }

    /// Makes `view` the tab's companion, and whichever pane was before a
    /// regular one; nil leaves the tab with none. A pane with an agent
    /// running is refused: the point of a companion is a terminal free for
    /// the user's own commands.
    @discardableResult
    public func makeCompanion(_ view: TerminalView?) -> Bool {
        if let view {
            guard contains(view), view.agentInCompanionIfMade == nil else { return false }
        }
        for pane in terminalViews where pane !== view && pane.isCompanion { pane.isCompanion = false }
        view?.isCompanion = true
        return true
    }

    /// Splits the focused pane and makes the new one the companion, with
    /// focus in it: it is opened to be typed in.
    @discardableResult
    public func splitCompanion(axis: SplitTree<PaneID>.Axis = .horizontal) -> Bool {
        let before = focusedView
        guard splitFocused(axis: axis), let created = focusedView, created !== before else { return false }
        return makeCompanion(created)
    }

    /// Called when a pane becomes or stops being the companion, is read,
    /// or pauses: the tab bar redraws its mark.
    func companionMoved(_ view: TerminalView) {
        refreshDirectoryBars()
        onCompanionChanged?()
        // The flash after a read goes out by itself.
        if view.companionJustRead {
            DispatchQueue.main.asyncAfter(deadline: .now() + TerminalView.companionFlash + 0.05) { [weak self] in
                self?.refreshDirectoryBars()
                self?.onCompanionChanged?()
            }
        }
    }

    /// The colour the companion is drawn in: the colour of the agent it
    /// serves, so the two read as a pair, or the theme's accent with no
    /// agent in the tab.
    public var companionColour: NSColor {
        let palette = ChangesView.Palette(theme ?? .defaults)
        let serving = terminalViews.lazy
            .filter { !$0.isCompanion }
            .compactMap { AgentRoster.shared.member(for: $0) }
            .first
        return serving.map { palette.agent($0.slot) } ?? palette.accent
    }

    /// What a pane's directory bar shows of the companion, if it is one.
    func companionMark(for view: TerminalView) -> DirectoryBarView.CompanionMark? {
        guard view.isCompanion else { return nil }
        let look = theme ?? .defaults
        let amber = look.ansi.indices.contains(11) ? Self.nsColor(look.ansi[11]) : .systemOrange
        return DirectoryBarView.CompanionMark(
            colour: companionColour, paused: view.agentInCompanion != nil, lit: view.companionJustRead,
            warn: amber)
    }

    /// Sends the agent running in a companion to a tab of its own, and puts
    /// a fresh companion where it was, so the tab keeps a terminal free for
    /// the user's commands.
    func moveAgentOut(of view: TerminalView) {
        focus(view)
        guard splitCompanion(axis: .horizontal) else { return }
        view.isCompanion = false
        if paneCount > 1 { onMoveToNewTab?(view) }
    }

    /// What a click on the companion mark says, and what it offers: for a
    /// paused companion, the two ways out of it.
    func explainCompanion(_ view: TerminalView) {
        guard view.isCompanion, let window else { return }
        let alert = NSAlert()
        if let agent = view.agentInCompanion {
            alert.alertStyle = .warning
            alert.messageText = "\(Untrusted.text(agent, limit: 40)) is running in this tab's companion"
            alert.informativeText =
                "A companion is for your own commands, which the agents in this tab can read. "
                + "While an agent runs in it, it shares nothing."
            // The agent goes, not the companion: a fresh companion takes the
            // pane's place, and the agent keeps running in a tab of its own.
            // Only a container in a window can open a tab.
            let canMove = onMoveToNewTab != nil
            if canMove { alert.addButton(withTitle: "Move It to a New Tab") }
            alert.addButton(withTitle: "Make This a Regular Pane")
            alert.addButton(withTitle: "Cancel")
            let offset = canMove ? 0 : 1
            alert.beginSheetModal(for: window) { [weak self, weak view] response in
                guard let self, let view else { return }
                switch response.rawValue + offset {
                case NSApplication.ModalResponse.alertFirstButtonReturn.rawValue:
                    self.moveAgentOut(of: view)
                case NSApplication.ModalResponse.alertSecondButtonReturn.rawValue:
                    self.makeCompanion(nil)
                default:
                    break
                }
            }
        } else {
            alert.messageText = "This is the tab's companion"
            alert.informativeText =
                "Agents in this tab can read the commands you run here and what they print, "
                + "with secrets blanked, and cannot type into it. A command typed with a leading "
                + "space is never shared. The mark lights when an agent reads it."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Make This a Regular Pane")
            alert.beginSheetModal(for: window) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.makeCompanion(nil) }
            }
        }
    }
}

extension TerminalView {
    /// The agent that would pause this pane were it a companion.
    public var agentInCompanionIfMade: String? {
        if let agent = attention.agent { return agent.name }
        guard let program = runningProgram?.lowercased() else { return nil }
        return Self.agentPrograms.contains(program) ? program : nil
    }
}
