import AppKit

/// Whether the changelog's card is open, and the timers that open and
/// close it as the pointer comes and goes.
struct ChangelogState {
    var open = false
    var pointerOnCard = false
    var showTimer: Timer?
    var hideTimer: Timer?

    /// The newest section of the changelog the app ships with, read once:
    /// the file does not change while the app runs.
    @MainActor static let shipped: Changelog? = Changelog.bundled()
}

/// The foot of the sidebar: "What's new", which opens the changelog's
/// card while the pointer rests on it, a question mark for Help and a gear
/// for Settings.
extension TabbedPaneHost {
    func wireFooter() {
        tabBar.version = ChangelogState.shipped?.version
        tabBar.onHoverChangelog = { [weak self] inside in self?.hoverChangelog(inside) }
        tabBar.onShowChangelog = { [weak self] in self?.showChangelog() }
        // Help and Settings belong to the app, which answers the menu's
        // actions; the window has none of its own to open.
        tabBar.onOpenHelp = { NSApp.sendAction(Selector(("showIssues:")), to: nil, from: nil) }
        tabBar.onOpenSettings = { NSApp.sendAction(Selector(("showSettings:")), to: nil, from: nil) }
        changelogCard.onHover = { [weak self] inside in self?.hoverChangelogCard(inside) }
        changelogCard.isHidden = true
    }

    /// Opens the card now, closing the tab's activity card it would cover.
    func showChangelog() {
        changelogState.showTimer?.invalidate()
        changelogState.showTimer = nil
        guard let log = ChangelogState.shipped else { return }
        dismissHoveredActivity()
        changelogCard.changelog = log
        changelogState.open = true
        changelogCard.isHidden = false
        placeChangelogCard()
    }

    func hideChangelog() {
        changelogState.showTimer?.invalidate()
        changelogState.showTimer = nil
        changelogState.hideTimer?.invalidate()
        changelogState.hideTimer = nil
        changelogState.open = false
        changelogState.pointerOnCard = false
        changelogCard.isHidden = true
    }

    /// Beside the sidebar, its foot level with the button's, so it reads as
    /// the button's own; kept inside the window.
    func placeChangelogCard() {
        guard changelogState.open, !tabBar.isHidden, let button = tabBar.layoutFooter()?.changelog else { return }
        let anchor = convert(button, from: tabBar)
        let size = CGSize(width: ChangelogCard.width, height: changelogCard.fittingHeight)
        var card = CGRect(
            x: tabBar.frame.maxX + 6, y: anchor.maxY - size.height, width: size.width, height: size.height)
        let room = bounds.insetBy(dx: 8, dy: 8)
        card.size.height = min(card.height, room.height)
        card.origin.x = min(max(card.minX, room.minX), room.maxX - card.width)
        card.origin.y = min(max(card.minY, room.minY), room.maxY - card.height)
        changelogCard.frame = card
        if subviews.last !== changelogCard { addSubview(changelogCard, positioned: .above, relativeTo: nil) }
    }

    // MARK: - Hover

    /// The pointer rested on "What's new", or left it. It opens after the
    /// same pause as a tab's card, so crossing the button opens nothing.
    func hoverChangelog(_ inside: Bool) {
        if inside {
            changelogState.hideTimer?.invalidate()
            changelogState.hideTimer = nil
            guard !changelogState.open, changelogState.showTimer == nil else { return }
            let timer = Timer(timeInterval: ActivityState.hoverDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.showChangelog() }
            }
            RunLoop.main.add(timer, forMode: .common)
            changelogState.showTimer = timer
        } else {
            changelogState.showTimer?.invalidate()
            changelogState.showTimer = nil
            scheduleChangelogHide()
        }
    }

    func hoverChangelogCard(_ inside: Bool) {
        changelogState.pointerOnCard = inside
        if inside {
            changelogState.hideTimer?.invalidate()
            changelogState.hideTimer = nil
        } else {
            scheduleChangelogHide()
        }
    }

    /// Closes the card a moment after the pointer left both it and the
    /// button, so the pointer can travel from one to the other.
    private func scheduleChangelogHide() {
        guard changelogState.open, changelogState.hideTimer == nil else { return }
        let timer = Timer(timeInterval: ActivityState.leaveDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.changelogState.hideTimer = nil
                guard !self.changelogState.pointerOnCard, self.tabBar.hoveredFooter != .changelog else { return }
                self.hideChangelog()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        changelogState.hideTimer = timer
    }
}
