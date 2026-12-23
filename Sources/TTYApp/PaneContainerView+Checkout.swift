import AppKit
import TTYAttention
import TTYIntegrations

/// Which working tree each pane is in and who else is in it, for the
/// panes' directory bars.
extension PaneContainerView {
    /// What a pane's bar shows of the agents it shares a checkout with. A
    /// pane with no agent shares nothing: its owner is the user.
    func overlapMark(for view: TerminalView, among agents: [AgentWork.Agent]) -> DirectoryBarView.OverlapMark? {
        guard let overlap = AgentWork.shared.overlap(for: view, among: agents) else { return nil }
        let palette = ChangesView.Palette(view.theme ?? .defaults)
        let who = AgentWork.names(of: overlap.others, besides: view.attention.agent?.name)
        return DirectoryBarView.OverlapMark(
            colours: overlap.others.map { palette.agent($0.member.slot) }, files: overlap.files.count,
            warn: palette.mixed,
            words: overlap.files.isEmpty
                ? "shares this checkout with \(who)"
                : "\(who) also changed \(AgentWork.names(ofFiles: overlap.files))")
    }

    /// A click on the mark: to the contested file in the panel's tree, or
    /// to the other agent when no file is.
    func followOverlap(of view: TerminalView) {
        guard let overlap = AgentWork.shared.overlap(for: view) else { return }
        if let file = overlap.files.first {
            focus(view)
            onShowFile?(overlap.root + "/" + file)
        } else if let other = overlap.others.first {
            onRevealPane?(other.view)
        }
    }
}
