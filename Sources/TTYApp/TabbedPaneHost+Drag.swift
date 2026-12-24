import AppKit
import TTYPanes
import TTYTheme

/// Dragging a pane by its bar, or a tab, onto another pane or tab.
///
/// Nothing moves until the drop: while something is in hand the panes stay
/// laid out as they were, live, under an overlay that rounds them off and
/// shows where it would go. So a drag costs the programs one resize, not one
/// for every pane it passes over.
extension TabbedPaneHost {
    /// How long over a tab before it comes forward, to drop on its panes.
    static let springDelay: TimeInterval = 0.45

    /// A tab was pressed at `point`, in the window, and has begun to move.
    func dragTab(_ index: Int, from point: CGPoint) {
        guard let tab = tabID(at: index), panes(of: tab) != nil, let frame = tabBar.frame(ofTab: index) else { return }
        // The press brought the tab forward, over the panes it may be about
        // to join.
        if let front = frontBeforePress.flatMap({ self.index(of: $0) }), front != activeTabIndex { select(front) }
        beginDrag(.tab(tab), from: convert(frame, from: tabBar), at: convert(point, from: nil))
    }

    /// A pane was pressed by its bar, and has begun to move.
    func dragPane(_ pane: PaneContainerView.PaneID, in panes: PaneContainerView, from point: CGPoint) {
        guard let tab = tabID(of: panes), let frame = panes.paneFrames.first(where: { $0.id == pane })?.frame
        else { return }
        // A tab's only pane is the tab.
        let source: PaneDrag.Source = panes.tree.count == 1 ? .tab(tab) : .pane(pane, in: tab)
        beginDrag(source, from: convert(frame, from: panes), at: convert(point, from: nil))
    }

    /// A section was pressed by its header in the side panel, and has begun
    /// to move.
    func dragSection(_ section: ChangesView.Section, from point: CGPoint) {
        guard let frame = changesPanel.rect(of: section) else { return }
        beginDrag(.section(section), from: convert(frame, from: changesPanel), at: convert(point, from: nil))
    }

    private func beginDrag(_ source: PaneDrag.Source, from origin: CGRect, at point: CGPoint) {
        guard drag == nil else { return }
        // One tab of one pane has nowhere to go.
        if case .tab = source, allPanes.count < 2 { return }
        dismissHoveredActivity()
        tabBar.hover(at: nil)
        for case let settling as PaneDragOverlay in subviews { settling.removeFromSuperview() }

        let overlay = PaneDragOverlay(theme: theme ?? .defaults)
        overlay.frame = bounds
        addSubview(overlay, positioned: .above, relativeTo: nil)
        var dragged: PaneContainerView.PaneID?
        if case .pane(let id, _) = source { dragged = id }
        let backing = window?.backingScaleFactor ?? 2
        if case .section(let section) = source {
            if let frame = changesPanel.rect(of: section), let image = changesPanel.picture(of: frame) {
                overlay.lift(image, size: Self.cardSize(for: frame.size), from: origin, at: point)
            }
        } else if let image = source.tab.flatMap(panes(of:))?
            .snapshot(of: dragged, fitting: PaneDragOverlay.cardLimit, scale: backing)
        {
            overlay.lift(image.image, size: image.size, from: origin, at: point)
        }
        let drag = PaneDrag(
            source: source, front: tabID(at: activeTabIndex), overlay: overlay, origin: origin)
        NSCursor.closedHand.push()
        drag.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            [weak self] event in
            MainActor.assumeIsolated { self?.continueDrag(event) == true } ? nil : event
        }
        self.drag = drag
        showDrag(animated: true)
    }

    /// Whether the event was the drag's, and nobody else's.
    private func continueDrag(_ event: NSEvent) -> Bool {
        // The monitor hears every window's events.
        guard let drag, event.window === window else { return false }
        let point = convert(event.locationInWindow, from: nil)
        switch event.type {
        case .leftMouseDragged:
            drag.overlay.move(to: point)
            aim(at: point)
        case .leftMouseUp:
            aim(at: point)
            if let target = drag.target {
                drop(on: target)
                break
            }
            // Let go over its own tab: a click with an unsteady hand.
            let over = tab(at: point)
            cancelDrag()
            if let over, over == drag.source.tab, let index = index(of: over) { select(index) }
        case .keyDown:
            // Escape puts it back, and is not typed into the pane with focus.
            guard event.keyCode == 53 else { return false }
            cancelDrag()
        default: return false
        }
        return true
    }

    private func tab(at point: CGPoint) -> TabID? {
        guard !tabBar.isHidden, tabBar.frame.contains(point) else { return nil }
        let inBar = convert(point, to: tabBar)
        return tabIDs.indices.first { tabBar.frame(ofTab: $0)?.contains(inBar) == true }.map { tabIDs[$0] }
    }

    /// Works out what a drop at `point` would do, and shows it if that
    /// changed.
    private func aim(at point: CGPoint) {
        guard let drag else { return }
        let over = tab(at: point)
        hover(over)
        let target = target(at: point, over: over)
        guard target != drag.target else { return }
        drag.target = target
        showDrag(animated: true)
    }

    private func target(at point: CGPoint, over tab: TabID?) -> PaneDrag.Target? {
        guard let drag else { return nil }
        if let tab { return tab == drag.source.tab || panes(of: tab) == nil ? nil : .tab(tab) }
        if !tabBar.isHidden, tabBar.frame.contains(point) {
            // The panel's sections are beside terminals, never a tab alone.
            if case .pane(let id, let tab) = drag.source, let panes = panes(of: tab), panes.paneCount > 1,
                panes.sections[id] == nil
            {
                return .newTab
            }
            return nil
        }
        if case .pane(let id, let tab) = drag.source, panes(of: tab)?.sections[id] != nil, !changesPanel.isHidden,
            changesPanel.superview === self, changesPanel.frame.contains(point)
        {
            return .panel
        }
        guard let panes = activePanes, panes.frame.contains(point) else { return nil }
        let inPanes = convert(point, to: panes)
        // Over a divider, what was aimed at still is.
        guard let hit = panes.paneFrames.first(where: { $0.frame.contains(inPanes) }) else { return drag.target }
        let here = tabID(at: activeTabIndex)
        switch drag.source {
        case .tab(let source) where source == here: return nil
        case .pane(let id, _) where id == hit.id: return nil
        case .pane(_, let source)
        where source == here
            && hit.frame.insetBy(dx: hit.frame.width * 0.3, dy: hit.frame.height * 0.3).contains(inPanes):
            return .swap(hit.id)
        default: return .beside(hit.id, .init(nearest: inPanes, in: hit.frame))
        }
    }

    /// Brings a tab forward once the pointer has waited on it.
    private func hover(_ tab: TabID?) {
        guard let drag, tab != drag.hovering else { return }
        drag.hovering = tab
        drag.spring?.invalidate()
        drag.spring = nil
        guard let tab, tab != tabID(at: activeTabIndex), panes(of: tab) != nil, drag.source != .tab(tab) else { return }
        let timer = Timer(timeInterval: Self.springDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.drag?.hovering == tab, let index = self.index(of: tab) else { return }
                self.select(index)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        drag.spring = timer
    }

    /// Draws the drag as it stands: the panes in front, loosened, and where
    /// a drop would go.
    private func showDrag(animated: Bool) {
        guard let drag else { return }
        let gap = PaneDragOverlay.gap
        var holes: [CGRect] = []
        var slot: CGRect?
        var held: CGRect?
        let panes = activePanes
        for pane in panes?.paneFrames ?? [] {
            let frame = convert(pane.frame, from: panes)
            var hole = frame.insetBy(dx: gap, dy: gap)
            switch drag.target {
            case .beside(pane.id, let side):
                hole = side.opposite.half(of: frame).insetBy(dx: gap, dy: gap)
                slot = side.half(of: frame).insetBy(dx: gap, dy: gap)
            case .swap(pane.id): slot = hole
            default: break
            }
            if case .pane(pane.id, _) = drag.source { held = hole }
            holes.append(hole)
        }
        if case .tab(let source) = drag.source, source == tabID(at: activeTabIndex) {
            held = panes.map { $0.frame.insetBy(dx: gap, dy: gap) }
        }
        switch drag.target {
        case .tab(let tab):
            slot = index(of: tab).flatMap { tabBar.frame(ofTab: $0) }.map { convert($0, from: tabBar) }
        case .newTab:
            let frames = tabIDs.indices.compactMap { tabBar.frame(ofTab: $0) }
            slot = convert(tabBar.layoutNewTab(after: frames) ?? tabBar.bounds.insetBy(dx: 3, dy: 3), from: tabBar)
        case .panel: slot = changesPanel.frame.insetBy(dx: gap, dy: gap)
        default: break
        }
        drag.overlay.show(area: panes?.frame ?? .zero, holes: holes, held: held, slot: slot, animated: animated)
    }

    /// Called after every layout: a tab came forward, the window was
    /// resized, or a program ended and took its pane.
    func refreshDrag() {
        guard let drag else { return }
        let stands =
            switch drag.source {
            case .tab(let tab): panes(of: tab) != nil
            case .pane(let id, let tab): panes(of: tab)?.tree.contains(id) == true
            case .section(let section): changesPanel.separated[section] == nil
            }
        guard stands else { return cancelDrag() }
        switch drag.target {
        case .beside(let id, _), .swap(let id):
            if activePanes?.tree.contains(id) != true { drag.target = nil }
        case .tab(let tab): if index(of: tab) == nil { drag.target = nil }
        case .newTab, .panel, nil: break
        }
        drag.overlay.frame = bounds
        if subviews.last !== drag.overlay { addSubview(drag.overlay, positioned: .above, relativeTo: nil) }
        showDrag(animated: false)
    }

    /// Puts what is in hand back where it came from.
    func cancelDrag() {
        guard let drag else { return }
        self.drag = nil
        drag.stop()
        if let front = drag.front.flatMap({ index(of: $0) }), front != activeTabIndex { select(front) }
        settle(drag.overlay, onto: drag.origin)
    }

    private func drop(on target: PaneDrag.Target) {
        guard let drag, let here = tabID(at: activeTabIndex) else { return }
        self.drag = nil
        drag.stop()
        var moved: [PaneContainerView.PaneID] = []
        switch drag.source {
        case .section: break
        case .tab(let source): moved = panes(of: source)?.tree.leaves ?? []
        case .pane(let id, _): moved = [id]
        }
        switch (drag.source, target) {
        case (.tab(let source), .beside(let id, let side)): combine(source, into: here, beside: id, toward: side)
        case (.tab(let source), .tab(let tab)): combine(source, into: tab)
        case (.pane(let id, let source), .beside(let other, let side)):
            move(id, from: source, to: here, beside: other, toward: side)
        case (.pane(let id, let source), .swap(let other)): panes(of: source)?.swap(id, with: other)
        case (.pane(let id, let source), .tab(let tab)): move(id, from: source, to: tab)
        case (.pane(let id, let source), .newTab): moveToNewTab(id, from: source)
        case (.pane(let id, let source), .panel): panes(of: source)?.sections[id]?.putBack()
        case (.section(let section), .beside(let id, let side)):
            if let pane = changesPanel.lift(section), let panes = activePanes {
                panes.add(pane, beside: id, toward: side)
                moved = panes.id(of: pane).map { [$0] } ?? []
                sectionsMoved()
            }
        case (.section(let section), .tab(let tab)):
            if let pane = changesPanel.lift(section), let panes = panes(of: tab), let index = index(of: tab) {
                panes.add(pane)
                moved = panes.id(of: pane).map { [$0] } ?? []
                select(index)
                sectionsMoved()
            }
        case (.tab, .swap), (.tab, .newTab), (.tab, .panel), (.section, .swap), (.section, .newTab),
            (.section, .panel):
            break
        }
        // The bar may have a tab more or less, and so the panes other room.
        needsLayout = true
        layoutSubtreeIfNeeded()
        let landed = (activePanes?.paneFrames ?? []).filter { moved.contains($0.id) }.map(\.frame)
        let place = landed.dropFirst().reduce(landed.first ?? .zero) { $0.union($1) }
        let isInPanel = target == .panel && !changesPanel.isHidden
        settle(
            drag.overlay,
            onto: isInPanel ? changesPanel.frame : activePanes.map { convert(place, from: $0) } ?? drag.origin)
    }

    private func settle(_ overlay: PaneDragOverlay, onto place: CGRect) {
        addSubview(overlay, positioned: .above, relativeTo: nil)
        overlay.frame = bounds
        overlay.settle(
            area: activePanes?.frame ?? .zero,
            panes: activePanes.map { panes in panes.paneFrames.map { convert($0.frame, from: panes) } } ?? [],
            card: place)
    }
}

/// Sections of the side panel as panes.
extension TabbedPaneHost {
    static func cardSize(for size: CGSize) -> CGSize {
        let limit = PaneDragOverlay.cardLimit
        let shrink = min(1, limit.width / max(1, size.width), limit.height / max(1, size.height))
        return CGSize(width: (size.width * shrink).rounded(), height: (size.height * shrink).rounded())
    }

    /// Finds a place for a section that has left the panel, in the tab in
    /// front or the one the dashboard was opened from, and shows it going
    /// there.
    func place(_ pane: SectionPane, from start: CGRect?, picture: CGImage?) {
        guard let panes = homePanes, let index = tabID(of: panes).flatMap(index(of:)) else { return pane.putBack() }
        let origin = start.map { convert($0, from: changesPanel) }
        if index != activeTabIndex { select(index) }
        panes.add(pane)
        sectionsMoved()
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard let origin, let picture, let id = panes.id(of: pane),
            let frame = panes.paneFrames.first(where: { $0.id == id })?.frame
        else { return }
        let overlay = PaneDragOverlay(theme: theme ?? .defaults)
        overlay.frame = bounds
        addSubview(overlay, positioned: .above, relativeTo: nil)
        overlay.lift(picture, size: origin.size, from: origin, at: CGPoint(x: origin.midX, y: origin.midY))
        overlay.settle(area: .zero, panes: [], card: convert(frame, from: panes))
    }

    /// Brings forward the tab a section's pane is in.
    func reveal(_ pane: SectionPane) {
        guard let index = tabIndex(of: pane), index != activeTabIndex else { return }
        select(index)
    }

    private func tabIndex(of pane: SectionPane) -> Int? {
        tabIDs.indices.first { panes(atTab: $0)?.id(of: pane) != nil }
    }

    /// A section left the panel or came back to it.
    func sectionsMoved() {
        followFocusedPane()
        onSectionsMoved?()
    }
}
