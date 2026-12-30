import AppKit
import TTYPanes

/// Tells a drag from a click: a press becomes one once it has travelled.
struct DragPress {
    private static let slop: CGFloat = 5
    private var start: CGPoint?
    private var travelled = false

    @MainActor mutating func down(_ event: NSEvent) {
        start = event.locationInWindow
        travelled = false
    }

    /// Where the press was, in the window, at the moment it becomes a drag;
    /// nil before and after. Not where that was noticed, so what is picked
    /// up is what was under the pointer.
    @MainActor mutating func begins(_ event: NSEvent) -> CGPoint? {
        guard let start, !travelled else { return nil }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) >= Self.slop else { return nil }
        travelled = true
        return start
    }

    /// Whether what ends here was a click.
    mutating func up() -> Bool {
        defer { start = nil }
        return !travelled
    }
}

/// A pane or a tab in the user's hand.
@MainActor
final class PaneDrag {
    typealias PaneID = PaneContainerView.PaneID
    typealias Side = SplitTree<PaneID>.Direction

    enum Source: Equatable {
        case tab(TabbedPaneHost.TabID)
        case pane(PaneID, in: TabbedPaneHost.TabID)
        /// A section still in the side panel, which is in no tab.
        case section(ChangesView.Section)

        var tab: TabbedPaneHost.TabID? {
            switch self {
            case .tab(let tab), .pane(_, let tab): tab
            case .section: nil
            }
        }
    }

    enum Target: Equatable {
        /// One side of a pane in the tab in front.
        case beside(PaneID, Side)
        /// Another pane's place, for a pane of the same tab.
        case swap(PaneID)
        case tab(TabbedPaneHost.TabID)
        case newTab
        /// The side panel, for a section that came out of it.
        case panel
    }

    let source: Source
    /// The tab in front when the drag began, for putting things back.
    let front: TabbedPaneHost.TabID?
    let overlay: PaneDragOverlay
    /// Where what is dragged was picked up, for a drag let go of nowhere.
    let origin: CGRect
    var target: Target?
    /// The tab under the pointer, and what brings it forward if it stays.
    var hovering: TabbedPaneHost.TabID?
    var spring: Timer?
    /// Hears the rest of the drag. The view it began in cannot: a pane's bar
    /// is hidden with its tab when another comes forward, and AppKit sends a
    /// hidden view no more of the mouse.
    var monitor: Any?

    init(source: Source, front: TabbedPaneHost.TabID?, overlay: PaneDragOverlay, origin: CGRect) {
        self.source = source
        self.front = front
        self.overlay = overlay
        self.origin = origin
    }

    func stop() {
        spring?.invalidate()
        spring = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSCursor.pop()
    }
}
