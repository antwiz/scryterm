import AppKit
import TTYPanes

/// Sections of the side panel among the panes.
///
/// One is a leaf like any other to the tree, and nothing else: it has no
/// program, no bar and never the keyboard, and a tab is not kept open by
/// one. So whatever picks a pane to focus, or asks whether a tab still has
/// anything in it, passes over them.
extension PaneContainerView {
    var sectionPanes: [SectionPane] { tree.leaves.compactMap { sections[$0] } }

    func id(of pane: SectionPane) -> PaneID? { sections.first { $0.value === pane }?.key }

    /// Whether `tree` still has a terminal or a file in it.
    func hasContent(_ tree: SplitTree<PaneID>) -> Bool { tree.leaves.contains { sections[$0] == nil } }

    /// The nearest pane that takes the keyboard, past any that do not.
    func neighbour(of id: PaneID, _ direction: SplitTree<PaneID>.Direction) -> PaneID? {
        var next = tree.neighbor(of: id, direction: direction, in: bounds, dividerThickness: thicknessOfDividers)
        var seen: Set<PaneID> = [id]
        while let pane = next, sections[pane] != nil, seen.insert(pane).inserted {
            next = tree.neighbor(of: pane, direction: direction, in: bounds, dividerThickness: thicknessOfDividers)
        }
        return next.flatMap { sections[$0] == nil && $0 != id ? $0 : nil }
    }

    /// Adds a section where there is a place for it: down the right of the
    /// tab for the first, and with the sections there already after that,
    /// sharing the room of the largest.
    func add(_ pane: SectionPane, as id: PaneID = PaneID()) {
        let largest = paneFrames.filter { sections[$0.id] != nil }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        if let largest {
            let isWide = largest.frame.width > largest.frame.height * 1.6
            install(pane, as: id, in: tree.inserting(.leaf(id), beside: largest.id, toward: isWide ? .right : .down))
        } else {
            let share = bounds.width > 0 ? min(0.45, ChangesView.width / bounds.width) : 0.3
            install(pane, as: id, in: tree.joining(.leaf(id), toward: .right, share: share))
        }
    }

    /// Adds a section on one side of a pane.
    func add(_ pane: SectionPane, beside target: PaneID, toward side: SplitTree<PaneID>.Direction) {
        let id = PaneID()
        install(pane, as: id, in: tree.inserting(.leaf(id), beside: target, toward: side))
    }

    private func install(_ pane: SectionPane, as id: PaneID, in tree: SplitTree<PaneID>?) {
        guard let tree else { return }
        adoptSection(pane, as: id)
        self.tree = tree
        applyFocusAppearance()
    }

    /// Lets go of a section's pane, whose view goes back to the panel.
    func remove(_ pane: SectionPane) {
        guard let id = id(of: pane), let remaining = tree.removing(id) else { return }
        sections.removeValue(forKey: id)
        pane.onDrag = nil
        pane.removeFromSuperview()
        tree = remaining
        applyFocusAppearance()
    }

    /// Sends every section here back to the panel, before the tab goes.
    func putSectionsBack() { for pane in sectionPanes { pane.putBack() } }
}
