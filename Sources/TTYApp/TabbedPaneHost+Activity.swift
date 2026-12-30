import AppKit
import TTYAttention

/// Which tab the activity card shows, and why it is open.
///
/// Two ways in: resting the pointer on a tab, which shows that tab until
/// the pointer leaves both it and the card; and View › Show Tab Activity,
/// which pins the card to the tab in front until asked again or Escape. A
/// hovered tab wins over a pinned one while the pointer is on it.
struct ActivityState {
    var hovered: TabbedPaneHost.TabID?
    var pinned = false
    var pointerOnCard = false
    var showTimer: Timer?
    var hideTimer: Timer?
    var escape: Any?

    /// How long the pointer rests on a tab before its card opens: long
    /// enough that crossing the bar on the way somewhere opens nothing,
    /// short enough that the card feels like the tab's own.
    static let hoverDelay: TimeInterval = 0.25
    /// How long the card stays after the pointer leaves, so it can travel
    /// from the tab onto the card.
    static let leaveDelay: TimeInterval = 0.3
}

extension TabbedPaneHost {
    /// Whether the card is pinned open by the menu command.
    public var showsTabActivity: Bool { activityState.pinned }

    /// Pins the card to the tab in front, or unpins it.
    public func toggleTabActivity() {
        activityState.pinned.toggle()
        if activityState.pinned {
            activityState.escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // Escape closes a pinned card and goes no further; every
                // other key is the terminal's.
                guard event.keyCode == 53 else { return event }
                let consumed = MainActor.assumeIsolated { () -> Bool in
                    guard let self, self.activityState.pinned, !self.activityCard.isHidden else { return false }
                    self.toggleTabActivity()
                    return true
                }
                return consumed ? nil : event
            }
        } else if let monitor = activityState.escape {
            NSEvent.removeMonitor(monitor)
            activityState.escape = nil
        }
        refreshActivity()
    }

    /// The tab the card is showing, if it is showing one.
    var activityTabIndex: Int? {
        let id = activityState.hovered ?? (activityState.pinned ? tabID(at: activeTabIndex) : nil)
        return id.flatMap { id in tabIDs.firstIndex(of: id) }
    }

    /// Rebuilds the card for its tab, or hides it. Runs on every beat and
    /// attention change, and costs nothing while the card is closed.
    func refreshActivity() {
        guard let index = activityTabIndex, let panes = panes(atTab: index) else {
            if !activityCard.isHidden { activityCard.isHidden = true }
            return
        }
        let title = tabBar.tabs[safe: index]?.title ?? "Tab \(index + 1)"
        activityCard.activity = TabActivity.gather(title: title, panes: panes, branches: &activityBranches)
        // Elapsed times move every second, and the beat is what asks.
        activityCard.needsDisplay = true
        activityCard.isHidden = false
        placeActivityCard()
    }

    /// Beside its tab: right of a sidebar, under a top bar, over a bottom
    /// one; at the panes' corner when there is no bar to point at.
    func placeActivityCard() {
        guard !activityCard.isHidden, let index = activityTabIndex else { return }
        let size = CGSize(width: TabActivityView.width, height: activityCard.fittingHeight)
        let panes = activePanes?.frame ?? bounds
        var origin = CGPoint(x: panes.minX + 12, y: panes.minY + 12)
        if !tabBar.isHidden, let tab = tabBar.frame(ofTab: index).map({ convert($0, from: tabBar) }) {
            switch tabStyle.position {
            case .left: origin = CGPoint(x: tabBar.frame.maxX + 6, y: tab.minY)
            case .top: origin = CGPoint(x: tab.minX, y: tabBar.frame.maxY + 6)
            case .bottom: origin = CGPoint(x: tab.minX, y: tabBar.frame.minY - 6 - size.height)
            case .hidden: break
            }
        }
        // A folder bar cut by the card's edge reads as a torn strip, half a
        // path showing above the card. Clear the bar instead; one wholly
        // under the card is covered like any output.
        var card = CGRect(origin: origin, size: size)
        for bar in activePanes?.visibleDirectoryBars ?? [] where !bar.isHidden {
            let edge = convert(bar.frame, from: bar.superview)
            guard edge.intersects(card) else { continue }
            if edge.minY < card.minY {
                card.origin.y = edge.maxY + 6
            } else if edge.maxY > card.maxY {
                card.origin.y = edge.minY - 6 - card.height
            }
        }
        let room = bounds.insetBy(dx: 8, dy: 8)
        card.origin.x = min(max(card.minX, room.minX), room.maxX - size.width)
        card.origin.y = min(max(card.minY, room.minY), room.maxY - size.height)
        activityCard.frame = card
        if subviews.last !== activityCard { addSubview(activityCard, positioned: .above, relativeTo: nil) }
    }

    // MARK: - Hover

    func hoverTab(_ index: Int?) {
        activityState.showTimer?.invalidate()
        activityState.showTimer = nil
        // An expanded tab shows its details already, and the card would lie
        // over the terminal to say them again.
        guard let index, let id = tabID(at: index), tabBar.tabs[safe: index]?.expansion == nil else {
            scheduleActivityHide()
            return
        }
        activityState.hideTimer?.invalidate()
        activityState.hideTimer = nil
        // Already open: follow the pointer from tab to tab at once.
        if activityState.hovered != nil || (activityState.pinned && !activityCard.isHidden) {
            activityState.hovered = id
            return refreshActivity()
        }
        let timer = Timer(timeInterval: ActivityState.hoverDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.activityState.hovered = id
                self.refreshActivity()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        activityState.showTimer = timer
    }

    func hoverActivityCard(_ inside: Bool) {
        activityState.pointerOnCard = inside
        if inside {
            activityState.hideTimer?.invalidate()
            activityState.hideTimer = nil
        } else {
            scheduleActivityHide()
        }
    }

    private func scheduleActivityHide() {
        guard activityState.hovered != nil, activityState.hideTimer == nil else { return }
        let timer = Timer(timeInterval: ActivityState.leaveDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.activityState.hideTimer = nil
                guard !self.activityState.pointerOnCard, self.tabBar.hovered == nil else { return }
                self.dismissHoveredActivity()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        activityState.hideTimer = timer
    }

    /// Closes a card the pointer opened; a pinned one stays, on its tab.
    func dismissHoveredActivity() {
        activityState.showTimer?.invalidate()
        activityState.showTimer = nil
        activityState.hovered = nil
        activityState.pointerOnCard = false
        refreshActivity()
    }

    /// A pane picked on the card: bring it forward, and close the card,
    /// which has done its job.
    func pickActivityPane(_ position: Int) {
        guard let index = activityTabIndex, let panes = panes(atTab: index),
            // The card has a row for each terminal, not for each pane.
            let view = panes.terminalViews[safe: position]
        else { return }
        activityState.hovered = nil
        if activityState.pinned { toggleTabActivity() }
        refreshActivity()
        reveal(view)
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
