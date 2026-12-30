import AppKit
import Foundation
import TTYAttention
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing

@testable import TTYApp

@MainActor
private func makeHost(script: String = "sleep 30") throws -> TabbedPaneHost {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let size = PtySize(
        columns: 30, rows: 6,
        cellWidthPx: glyphs.glyphs.metrics.cellWidth,
        cellHeightPx: glyphs.glyphs.metrics.cellHeight
    )

    func terminal() throws -> TerminalView {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
            size: size
        )
        return try TerminalView(
            session: session, glyphs: glyphs, options: TerminalRenderer.Options()
        )
    }

    let first = PaneContainerView(first: try terminal()) { _ in try terminal() }
    let host = TabbedPaneHost(first: first) { _ in try terminal() }
    host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    return host
}

@MainActor
private func teardown(_ host: TabbedPaneHost) {
    for panes in host.allPanes {
        for leaf in panes.tree.leaves {
            panes.view(for: leaf)?.session.terminate()
        }
    }
}

@MainActor
@Test func aNewHostHasOneTab() throws {
    let host = try makeHost()
    defer { teardown(host) }
    #expect(host.tabCount == 1)
    #expect(host.activePanes != nil)
}

@MainActor
@Test func openingATabSelectsIt() throws {
    let host = try makeHost()
    defer { teardown(host) }

    let first = host.activePanes
    #expect(host.newTab())
    #expect(host.tabCount == 2)
    #expect(host.activePanes !== first, "a new tab becomes the active one")
}

@MainActor
@Test func inactiveTabsKeepTheirPanesAlive() throws {
    // Switching away and back must find the splits and running programs as
    // they were; rebuilding a tab's views would be cheaper and wrong.
    let host = try makeHost()
    defer { teardown(host) }

    let first = try #require(host.activePanes)
    first.splitFocused(axis: .horizontal)
    #expect(first.paneCount == 2)

    host.newTab()
    #expect(host.activePanes?.paneCount == 1)
    #expect(first.isHidden, "an inactive tab is hidden, not torn down")

    host.select(0)
    #expect(host.activePanes === first)
    #expect(first.paneCount == 2, "its splits survived")
    #expect(!first.isHidden)
}

@MainActor
@Test func closingATabSelectsANeighbour() throws {
    let host = try makeHost()
    defer { teardown(host) }

    host.newTab()
    host.newTab()
    #expect(host.tabCount == 3)

    let tabs = host.allPanes
    host.select(1)
    host.closeTab(at: 1)
    #expect(host.tabCount == 2)
    #expect(host.activePanes === tabs[2], "the tab after it")

    host.closeTab(at: 1)
    #expect(host.activePanes === tabs[0], "and the one before, when it was the last")
}

@MainActor
@Test func closingTheLastTabReportsEmpty() throws {
    let host = try makeHost()
    defer { teardown(host) }

    var emptied = false
    host.onEmpty = { emptied = true }
    host.closeActiveTab()
    #expect(emptied)
}

@MainActor
@Test func aTabWhosePanesAllCloseGoesAway() throws {
    // Closing the last pane in a tab closes the tab, not the window -- unless
    // it was also the last tab.
    let host = try makeHost()
    defer { teardown(host) }

    host.newTab()
    #expect(host.tabCount == 2)

    var emptied = false
    host.onEmpty = { emptied = true }
    host.activePanes?.closeFocused()

    #expect(host.tabCount == 1)
    #expect(!emptied, "one tab remains, so the window stays")
}

@MainActor
@Test func cyclingTabsWraps() throws {
    let host = try makeHost()
    defer { teardown(host) }

    host.newTab()
    host.newTab()
    host.select(0)

    let tabs = host.allPanes
    host.selectNext()
    #expect(host.activePanes === tabs[1])
    host.selectNext()
    #expect(host.activePanes === tabs[2])
    host.selectNext()
    #expect(host.activePanes === tabs[0], "next from the last wraps")

    host.selectPrevious()
    #expect(host.activePanes === host.allPanes.last, "previous from the first wraps")
}

@MainActor
@Test func ordinalSelectionIgnoresTabsThatDoNotExist() throws {
    let host = try makeHost()
    defer { teardown(host) }

    host.newTab()
    let active = host.activePanes

    // Cmd-5 with two tabs means nothing, rather than clamping to the last.
    host.selectOrdinal(5)
    #expect(host.activePanes === active)

    host.selectOrdinal(1)
    #expect(host.activePanes === host.allPanes.first)
}

@MainActor
@Test func titlesComeFromTheFocusedTerminal() throws {
    let host = try makeHost(script: "printf '\\033]2;forge\\007'; sleep 30")
    defer { teardown(host) }

    let deadline = Date().addingTimeInterval(5)
    while host.activeTitle == nil, Date() < deadline {
        host.refreshTitles()
        Thread.sleep(forTimeInterval: 0.05)
    }
    #expect(host.activeTitle == "forge")
}

@MainActor
@Test func theBarIsHiddenForASingleTabByDefault() throws {
    let host = try makeHost()
    defer { teardown(host) }

    host.apply(try stylesheet(""))
    host.layoutSubtreeIfNeeded()
    #expect(host.tabBar.isHidden, "one tab should not grow chrome it does not need")

    host.newTab()
    host.layoutSubtreeIfNeeded()
    #expect(!host.tabBar.isHidden)
}

@MainActor
@Test func theBarTakesItsSliceFromTheContentPerPosition() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()

    for (position, check) in [
        (TabBarStyle.Position.top, "top"),
        (.bottom, "bottom"),
        (.left, "left"),
    ] {
        host.apply(try stylesheet("tabbar { position: \(position.rawValue); size: 40; }"))
        host.layoutSubtreeIfNeeded()

        let panes = try #require(host.activePanes)
        switch position {
        case .top:
            #expect(panes.frame.minY == 40, "\(check): content starts below the bar")
            #expect(panes.frame.width == host.bounds.width)
        case .bottom:
            #expect(panes.frame.minY == 0)
            #expect(panes.frame.height == host.bounds.height - 40)
        case .left:
            #expect(panes.frame.minX == 40, "\(check): content starts beside the bar")
            #expect(panes.frame.width == host.bounds.width - 40)
        case .hidden:
            break
        }
    }
}

/// A themed host with a bar at `position`, always showing, in a window-sized view.
@MainActor
private func barHost(_ position: String) throws -> TabbedPaneHost {
    let host = try makeHost()
    host.apply(try stylesheet("tabbar { position: \(position); size: 50; show-single: true; }"))
    host.layoutSubtreeIfNeeded()
    return host
}

@MainActor
private func mouse(_ type: NSEvent.EventType, at point: CGPoint, clicks: Int = 1) throws -> NSEvent {
    try #require(
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, clickCount: clicks, pressure: 1
        ))
}

@MainActor
@Test func draggingASidebarsEdgeWidensItAndGivesThePanesTheRest() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    var reported: [(Bool, Int?)] = []
    host.onTabBarResized = { reported.append(($0, $1)) }
    #expect(host.tabBar.frame.width == 50)

    // Through what a click there really lands on, so a view stacked above the
    // edge fails this rather than leaving a seam nothing can grab.
    let edge = try #require(host.hitTest(CGPoint(x: 50, y: 300)) as? TabBarEdgeView)
    #expect(!(host.hitTest(CGPoint(x: 60, y: 300)) is TabBarEdgeView))
    edge.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 50, y: 300)))
    edge.mouseDragged(with: try mouse(.leftMouseDragged, at: CGPoint(x: 240, y: 300)))
    #expect(host.tabBar.frame.width == 240)
    #expect(host.activePanes?.frame.minX == 240)
    #expect(host.activePanes?.frame.width == 560)
    #expect(reported.isEmpty, "a drag reports when it ends, not on every move")

    edge.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 240, y: 300)))
    #expect(reported.count == 1)
    #expect(reported.first?.0 == true)
    #expect(reported.first?.1 == 240)
}

@MainActor
@Test func aClickOnTheEdgeThatDoesNotDragChangesNothing() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    var reports = 0
    host.onTabBarResized = { _, _ in reports += 1 }
    let edge = try #require(host.hitTest(CGPoint(x: 50, y: 300)) as? TabBarEdgeView)
    edge.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 50, y: 300)))
    edge.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 50, y: 300)))
    #expect(reports == 0)
    #expect(host.tabBar.frame.width == 50)
}

@MainActor
@Test func aBarAlongTheBottomGrowsUpward() throws {
    let host = try barHost("bottom")
    defer { teardown(host) }
    host.dragTabBarEdge(to: CGPoint(x: 400, y: 500))
    #expect(host.tabBar.frame.height == 100)
    #expect(host.tabBar.frame.minY == 500)
    #expect(host.activePanes?.frame.height == 500)
}

@MainActor
@Test func aBarCannotBeDraggedPastUsefulSizes() throws {
    let top = try barHost("top")
    defer { teardown(top) }
    // It still holds every line a tab shows, and the panes keep their room.
    top.dragTabBarEdge(to: CGPoint(x: 400, y: 1))
    #expect(top.tabBar.frame.height == top.tabBar.contentHeight)
    top.dragTabBarEdge(to: CGPoint(x: 400, y: 599))
    #expect(top.activePanes?.frame.height == 200)

    let side = try barHost("left")
    defer { teardown(side) }
    side.dragTabBarEdge(to: CGPoint(x: 1, y: 300))
    #expect(side.tabBar.frame.width == 80)
    side.dragTabBarEdge(to: CGPoint(x: 799, y: 300))
    #expect(side.activePanes?.frame.width == 200)
}

@MainActor
@Test func aSavedSizeThatNoLongerFitsTheWindowIsClamped() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    host.tabBarWidth = 3000
    host.layoutSubtreeIfNeeded()
    #expect(host.activePanes?.frame.width == 200)
}

@MainActor
@Test func aWidthDoesNotBecomeAHeightWhenAThemeMovesTheBar() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    host.dragTabBarEdge(to: CGPoint(x: 300, y: 300))
    host.apply(try stylesheet("tabbar { position: top; size: 50; show-single: true; }"))
    host.layoutSubtreeIfNeeded()
    #expect(host.tabBar.frame.height == max(50, host.tabBar.contentHeight))
    #expect(host.tabBarWidth == 300, "and it is there for the next theme with a sidebar")
}

@MainActor
@Test func aDoubleClickOnTheEdgeGoesBackToTheThemesSize() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    var reported: [(Bool, Int?)] = []
    host.onTabBarResized = { reported.append(($0, $1)) }
    host.dragTabBarEdge(to: CGPoint(x: 300, y: 300))
    let edge = try #require(host.hitTest(CGPoint(x: 300, y: 300)) as? TabBarEdgeView)
    edge.mouseDown(with: try mouse(.leftMouseDown, at: CGPoint(x: 300, y: 300), clicks: 2))
    edge.mouseUp(with: try mouse(.leftMouseUp, at: CGPoint(x: 300, y: 300), clicks: 2))
    #expect(host.tabBar.frame.width == 50)
    #expect(reported.count == 1)
    #expect(reported.first?.1 == nil)
}

@MainActor
@Test func noBarMeansNoEdgeToGrab() throws {
    let host = try barHost("hidden")
    defer { teardown(host) }
    #expect(!(host.hitTest(CGPoint(x: 0, y: 0)) is TabBarEdgeView))
}

@MainActor
@Test func aTabsOwnCloseButtonAsksBeforeClosing() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()
    var asked: [[String]] = []
    var pending: (@MainActor () -> Void)?
    host.confirmClose = { programs, close in
        asked.append(programs)
        pending = close
    }

    // The button, not the menu: both must ask.
    host.tabBar.onClose?(0)
    #expect(asked.count == 1)
    #expect(host.tabCount == 2, "nothing closes until the answer")
    pending?()
    #expect(host.tabCount == 1)
}

@MainActor
@Test func aTabClosesTheOneAskedAboutEvenIfOthersMoved() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()
    host.newTab()
    var pending: (@MainActor () -> Void)?
    host.confirmClose = { _, close in pending = close }

    let second = host.allPanes[1]
    host.requestClose(tabAt: 2)
    // While the question is open, another tab closes and the indices shift.
    host.closeTab(at: 0)
    pending?()
    #expect(host.tabCount == 1)
    #expect(host.allPanes.first === second, "the third tab went, not whichever is third now")
}

@MainActor
@Test func aHiddenBarGivesTheWholeWindowToTheContent() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()

    host.apply(try stylesheet("tabbar { position: hidden; }"))
    host.layoutSubtreeIfNeeded()

    #expect(host.activePanes?.frame == host.bounds)
}

@MainActor
@Test func aThemeReachesTabsOpenedAfterIt() throws {
    let host = try makeHost()
    defer { teardown(host) }

    host.apply(try stylesheet("terminal { padding: 17; }"))

    host.newTab()
    let fresh = try #require(host.activePanes?.focusedView)
    #expect(fresh.renderer.options.padding == 17)
}

// MARK: - Attention

@MainActor
@Test func jumpingToTheLatestAlertSwitchesTabAndFocus() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let firstTab = try #require(host.activePanes)
    let target = firstTab.focused
    host.newTab()
    #expect(host.activePanes !== firstTab)

    try #require(firstTab.view(for: target)).receive([.bell], visible: false)
    #expect(host.alertCount == 1)
    #expect(host.latestAlertSummary == "Bell")

    #expect(host.jumpToLatestAlert())
    #expect(host.activePanes === firstTab)
    #expect(firstTab.focused == target)
}

@MainActor
@Test func withNothingWaitingThereIsNowhereToJump() throws {
    let host = try makeHost()
    defer { teardown(host) }
    #expect(!host.jumpToLatestAlert())
    #expect(host.alertCount == 0)
}

@MainActor
@Test func aHiddenTabsAttentionReachesTheBar() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let firstTab = try #require(host.activePanes)
    host.newTab()
    try #require(firstTab.focusedView)
        .receive([.notification(title: "", body: "ready")], visible: false)
    #expect(host.tabBar.tabs.first?.attention == .alert)
    #expect(host.tabBar.tabs.last?.attention == PaneAttention.Level.none)
}

@MainActor
@Test func aNewThemeRestylesBadgesAlreadyOnScreen() throws {
    // Hot reload hands the host a new theme; the bar must take every part of
    // it, badges included, without the tabs being rebuilt.
    let host = try makeHost()
    defer { teardown(host) }
    host.apply(try stylesheet("badge:attention { shape: square; color: #00ff00; }"))
    #expect(host.tabBar.style.badges.attention.shape == .square)
    host.apply(try stylesheet("badge:attention { shape: diamond; glow: 2; }"))
    #expect(host.tabBar.style.badges.attention.shape == .diamond)
    #expect(host.tabBar.style.badges.attention.glow == 2)
}

@MainActor
@Test func tabsShowTheDetailsTheThemeAsksFor() async throws {
    let host = try makeHost(script: "printf '\\033]7;file://localhost/tmp\\007'; sleep 30")
    defer { teardown(host) }
    host.apply(try stylesheet("tab { lines: title directory panes; }"))
    host.newTab()
    host.select(0)

    var details: [TabLine: String] = [:]
    for _ in 0..<40 {
        host.updateBar()
        details = host.tabBar.tabs.first?.details ?? [:]
        // The kernel's answer arrives first; the shell's report then wins.
        if details[.directory] == "/tmp" { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(details[.directory] == "/tmp")
    #expect(details[.panes] == nil, "one pane is not worth a line")

    try #require(host.activePanes).splitFocused(axis: .horizontal)
    host.updateBar()
    #expect(host.tabBar.tabs.first?.details[.panes] == "2 panes")
}

@MainActor
@Test func aThemeAskingForOnlyTitlesGathersNothing() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.apply(try stylesheet(""))
    host.updateBar()
    #expect(host.tabBar.tabs.first?.details.isEmpty == true)
}

@MainActor
@Test func theWindowsSpriteIsHomedOnThePaneItActsOut() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("s.sprite").path
    try "colors\n  k #ff0000\nanimation sit\n  kk\n".write(toFile: path, atomically: true, encoding: .utf8)
    var theme = ResolvedTheme.defaults
    var sprite = SpriteStyle(source: path)
    sprite.track = .pace
    sprite.acts[.idle] = .init(animation: "sit")
    theme.sprites[.window] = sprite
    host.apply(theme)
    host.layoutSubtreeIfNeeded()

    let panes = try #require(host.activePanes)
    let first = panes.focused
    #expect(panes.splitFocused(axis: .horizontal))
    host.layoutSubtreeIfNeeded()
    let second = try #require(panes.focusedView)
    let other = try #require(panes.view(for: first))
    func span(of view: TerminalView) -> ClosedRange<CGFloat> {
        let frame = host.windowSprite.convert(view.bounds, from: view)
        return frame.minX...frame.maxX
    }
    #expect(span(of: second) != span(of: other), "side by side")
    #expect(host.windowSprite.home == span(of: second), "all quiet: it keeps to the focused pane")

    other.receive(
        [.programStatus(.init(state: .blocked, need: .permission, app: "claude-code"))],
        visible: false)
    #expect(host.windowSprite.mood == .waiting)
    #expect(host.windowSprite.home == span(of: other), "it goes to the pane that wants you")
}

@MainActor
@Test func thePaletteOpensOverThePanesAndClosesAgain() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.layoutSubtreeIfNeeded()
    host.togglePalette([PaletteCommand(title: "New Tab") {}])
    let palette = try #require(host.palette)
    #expect(host.subviews.last === palette, "over everything")
    #expect(host.activePanes.map { $0.frame.contains(palette.frame) } == true)
    host.togglePalette([])
    #expect(host.palette == nil)
    #expect(palette.superview == nil)
}

@MainActor
@Test func theChangesPanelTakesTheRightOfTheContentAndOnlyRunsWhileOpen() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let before = host.activePanes!.frame
    #expect(!host.changesPanel.isActive)

    host.showsChanges = true
    let panel = host.changesPanel.frame
    let panes = host.activePanes!.frame
    #expect(!host.changesPanel.isHidden && host.changesPanel.isActive)
    #expect(panel.width == ChangesView.width)
    #expect(panel.maxX == before.maxX && panes.maxX == panel.minX)
    #expect(panes.width == before.width - ChangesView.width)

    host.showsChanges = false
    #expect(host.changesPanel.isHidden && !host.changesPanel.isActive)
    #expect(host.activePanes!.frame == before)
}

@MainActor
@Test func aWindowTooNarrowForThePanelKeepsItsPanes() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
    host.showsChanges = true
    #expect(host.changesPanel.isHidden && !host.changesPanel.isActive)
    #expect(host.activePanes!.frame.width == 420)
}

@MainActor
@Test func theTreeAndTheMapAreOnePanelThatOnlyWatchesWhileOpen() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.frame = NSRect(x: 0, y: 0, width: 1200, height: 400)
    let before = host.activePanes!.frame
    #expect(!host.changesPanel.files.isActive)

    host.showsChanges = true
    host.changesPanel.layoutSubtreeIfNeeded()
    #expect(host.changesPanel.files.isActive)
    #expect(host.changesPanel.files.superview === host.changesPanel)
    #expect(!host.changesPanel.files.isHidden, "the tree is the panel's first view")
    #expect(host.activePanes!.frame.width == before.width - ChangesView.width)

    host.showsChanges = false
    #expect(!host.changesPanel.files.isActive)
    #expect(host.activePanes!.frame == before)
}

@MainActor
@Test func theDirectoryViewerListsTheFolderItFollows() async throws {
    let folder = "/private/tmp/scry-viewer-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: folder + "/sub", withIntermediateDirectories: true)
    try "x".write(toFile: folder + "/a.txt", atomically: false, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: folder) }

    let view = DirectoryView(frame: NSRect(x: 0, y: 0, width: 260, height: 400))
    view.isActive = true
    view.follow(root: folder.replacingOccurrences(of: "/private/tmp", with: "/tmp"), here: nil)
    #expect(view.root == folder, "keyed by the real path FSEvents reports")
    for _ in 0..<40 where view.controller.tree?.listings[folder] == nil {
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(view.controller.tree?.rows.count == 2)

    // A file added while open shows up without being asked.
    try "y".write(toFile: folder + "/b.txt", atomically: false, encoding: .utf8)
    for _ in 0..<60 where view.controller.tree?.rows.count != 3 {
        try await Task.sleep(for: .milliseconds(50))
    }
    #expect(view.controller.tree?.rows.count == 3)
    view.isActive = false
}

@MainActor
@Test func theActivityCardIsShutAtRestAndPinsToTheTabInFront() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.layoutSubtreeIfNeeded()
    #expect(host.activityCard.isHidden, "nothing at rest")
    host.updateBar()
    #expect(host.activityCard.isHidden, "a beat opens nothing")

    host.toggleTabActivity()
    #expect(host.showsTabActivity)
    #expect(!host.activityCard.isHidden)
    #expect(host.subviews.last === host.activityCard, "over everything")
    #expect(host.activityCard.activity?.panes.count == 1)

    let panes = try #require(host.activePanes)
    #expect(panes.splitFocused(axis: .horizontal))
    #expect(host.activityCard.activity?.panes.count == 2, "it follows the panes")

    let pane = try #require(panes.focusedView)
    pane.receive([.programStatus(.init(state: .blocked, need: .permission, app: "claude-code"))], visible: false)
    #expect(host.activityCard.activity?.mood == .waiting, "and their state, as it changes")
    #expect(host.activityCard.activity?.panes.last?.why?.contains("permission") == true)

    host.openTab()
    #expect(host.activityCard.activity?.panes.count == 1, "a pinned card follows the tab in front")

    host.toggleTabActivity()
    #expect(host.activityCard.isHidden)
    #expect(!host.showsTabActivity)
}

@MainActor
@Test func theActivityCardNeverCutsAFolderBarInHalf() throws {
    for placement in [DirectoryBarPlacement.top, .bottom] {
        let host = try makeHost()
        defer { teardown(host) }
        host.openTab()
        let panes = try #require(host.activePanes)
        panes.directoryBar = placement
        host.layoutSubtreeIfNeeded()
        host.toggleTabActivity()
        let card = host.activityCard.frame
        let bars = host.activePanes?.visibleDirectoryBars ?? []
        #expect(!bars.isEmpty)
        for bar in bars {
            let edge = host.convert(bar.frame, from: bar.superview)
            let clear = !edge.intersects(card) || (edge.minY >= card.minY && edge.maxY <= card.maxY)
            #expect(clear, "\(placement): bar \(edge) is cut by the card \(card)")
        }
    }
}

@MainActor
@Test func pickingAPaneOnTheCardBringsItForward() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.layoutSubtreeIfNeeded()
    let panes = try #require(host.activePanes)
    let first = try #require(panes.focusedView)
    #expect(panes.splitFocused(axis: .horizontal))
    host.openTab()
    host.select(0)
    host.select(1)

    host.hoverTab(0)
    #expect(host.activityCard.isHidden, "a pointer passing over opens nothing at once")
    RunLoop.main.run(until: Date().addingTimeInterval(ActivityState.hoverDelay + 0.2))
    #expect(!host.activityCard.isHidden, "resting on a tab opens its card")
    #expect(host.activityCard.activity?.panes.count == 2, "the hovered tab's, not the one in front")

    host.pickActivityPane(0)
    #expect(host.activePanes === panes)
    #expect(panes.focusedView === first)
    #expect(host.activityCard.isHidden, "it has done its job")
}

@MainActor
@Test func theDashboardOpensAsATabBesideTheOneInFrontShowingThePanelWide() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.frame = NSRect(x: 0, y: 0, width: 1200, height: 500)
    host.newTab()
    host.select(0)
    let home = host.activePanes
    host.openDashboard()
    #expect(host.tabCount == 3)
    #expect(host.activeTabIndex == 1, "beside the tab it was opened from")
    #expect(host.showsDashboard)
    #expect(host.activePanes == nil)
    #expect(host.homePanes === home, "pane commands still have a tab to act on")
    #expect(host.changesPanel.isDashboard && !host.changesPanel.isHidden && host.changesPanel.isActive)
    #expect(host.allPanes.allSatisfy { $0.isHidden })

    // One per window: opening again brings it forward.
    host.select(2)
    host.openDashboard()
    #expect(host.tabCount == 3 && host.activeTabIndex == 1)
}

@MainActor
@Test func leavingTheDashboardGoesBackToItsTabAndTheSideLayout() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.frame = NSRect(x: 0, y: 0, width: 1200, height: 500)
    host.newTab()
    let home = host.activePanes
    host.toggleDashboard()
    host.toggleDashboard()
    #expect(host.activePanes === home)
    #expect(!host.changesPanel.isDashboard)
    #expect(host.changesPanel.isHidden, "the side panel was not open, so it is not now")

    host.openDashboard()
    host.closeActiveTab()
    #expect(host.activePanes === home, "closing it goes back to where it was opened")
    #expect(host.tabCount == 2)
}

@MainActor
@Test func aSavedSessionIsTheTerminalsWithoutTheDashboard() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.frame = NSRect(x: 0, y: 0, width: 1200, height: 500)
    host.newTab()
    host.openDashboard()
    let arrangement = host.arrangement
    #expect(arrangement.tabs.count == 2)
    #expect(arrangement.active == 1, "the tab the dashboard was opened from")
}

@MainActor
@Test func aTabAProgramOpensGoesUnderTheTabItCameFrom() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let opener = try #require(host.activePanes?.focusedView)
    host.openTab()  // a second tab, which takes the front
    #expect(host.activeTabIndex == 1)

    // The first tab's program opens two tabs behind the one in front.
    let child = try #require(host.openTab(select: false, openedBy: opener))
    let second = try #require(host.openTab(select: false, openedBy: opener))
    host.updateBar()
    #expect(host.tabBar.tabs.map(\.depth) == [0, 1, 1, 0], "grouped under their opener")
    #expect(host.activeTabIndex == 3, "the tab in front stays in front")
    #expect(host.panes(atTab: 1)?.contains(child) == true)
    #expect(host.panes(atTab: 2)?.contains(second) == true, "after its sibling")

    // With its opener gone, a child is a tab like any other.
    host.closeTab(at: 0)
    host.updateBar()
    #expect(host.tabBar.tabs.map(\.depth) == [0, 0, 0])
}

@MainActor
@Test func aTabListsItsSubagentsAndThePanesAnAgentOpened() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let panes = try #require(host.activePanes)
    let agent = try #require(panes.focusedView)
    agent.receive([.programStatus(.init(state: .working, app: "claude-code"))], visible: true)
    agent.receive([.programStatus(.init(state: .working, id: "agents/a1", title: "Explore"))], visible: true)
    host.updateBar()
    #expect(host.tabBar.tabs.first?.rows == [.init(.subagent, name: "Explore", mood: .working)])

    #expect(panes.splitFocused(axis: .horizontal))
    let opened = try #require(panes.focusedView)
    opened.openedBy = agent
    opened.receive([.command(.outputStarted(command: "npm run dev"))], visible: true)
    host.updateBar()
    #expect(host.tabBar.tabs.first?.rows.map(\.name) == ["Explore", "npm run dev"])

    agent.receive([.programStatus(.init(state: .clear, id: "agents/a1"))], visible: true)
    host.updateBar()
    #expect(host.tabBar.tabs.first?.rows.map(\.kind) == [.pane], "a subagent goes when it stops")
}

@MainActor
@Test func aTabsNameIsTheAgentsTaskAndItsFolderIsOptional() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.updateBar()
    #expect(host.tabBar.tabs.first?.folder == nil, "off by default")
    host.showsTabFolder = true
    #expect(host.tabBar.tabs.first?.folder?.isEmpty == false)
}

@MainActor
@Test func anAgentInACompanionMovesToATabOfItsOwnAndTheTabKeepsACompanion() throws {
    let host = try makeHost()
    defer { teardown(host) }
    let panes = try #require(host.allPanes.first)
    let agent = try #require(panes.focusedView)
    panes.makeCompanion(agent)
    agent.session.withTerminal { $0.write("\u{1b}]0;\u{25D0} Fixing the build\u{07}") }
    agent.pollTitle(visible: false)
    #expect(agent.agentInCompanion != nil)

    panes.moveAgentOut(of: agent)
    #expect(host.tabCount == 2)
    #expect(!agent.isCompanion)
    #expect(!panes.contains(agent), "the agent left the tab")
    #expect(host.allPanes.last?.contains(agent) == true, "and has a tab of its own")
    #expect(panes.companion != nil && panes.companion !== agent, "a fresh companion took its place")
    #expect(kill(agent.session.process.pid, 0) == 0, "moved, not restarted")
}

/// Its shell exits, a job's run is tidied away, its button is clicked: what
/// is being typed in front must not land in another shell.
@MainActor
@Test func closingATabBehindTheOneInFrontLeavesItInFront() throws {
    let host = try makeHost()
    defer { teardown(host) }
    for _ in 0..<3 { host.openTab(select: false) }
    host.select(1)
    let front = try #require(host.activePanes)
    var told = 0
    host.onActiveChanged = { _ in told += 1 }

    host.closeTab(at: 3)
    #expect(host.activePanes === front, "one after it")
    #expect(host.activeTabIndex == 1)
    host.closeTab(at: 0)
    #expect(host.activePanes === front, "one before it")
    #expect(host.activeTabIndex == 0)
    #expect(!front.isHidden)
    #expect(told == 0, "nothing came to the front")
    #expect(host.tabBar.tabs.map(\.isActive) == [true, false])

    host.closeTab(at: 0)
    #expect(host.activePanes != nil && host.activePanes !== front, "the one in front gives way to a neighbour")
}

@MainActor
@Test func aBackgroundTabsLastPaneClosingLeavesTheOneInFront() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()
    let tabs = host.allPanes
    #expect(host.activePanes === tabs[1])

    tabs[0].closeFocused()
    #expect(host.tabCount == 1)
    #expect(host.activePanes === tabs[1])
    #expect(!tabs[1].isHidden)
}

@MainActor
@Test func closingATabBehindTheDashboardLeavesTheDashboard() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.openTab(select: false)
    host.openDashboard()
    host.closeTab(at: 0)
    #expect(host.showsDashboard)
    #expect(host.homePanes != nil, "and it follows a tab that is there")
}

@MainActor
@Test func aChosenPositionMovesTheBarAndKeepsEachDirectionsSize() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    let side = host.tabBar.frame.width

    host.tabBarPosition = .top
    host.layoutSubtreeIfNeeded()
    #expect(host.tabBar.frame.width == host.bounds.width)
    #expect(host.tabBar.frame.height < 60, "a sidebar's width is not a height")
    #expect(try #require(host.activePanes).frame.minY >= host.tabBar.frame.maxY)

    host.tabBarPosition = .bottom
    host.layoutSubtreeIfNeeded()
    #expect(host.tabBar.frame.maxY == host.bounds.maxY)

    host.tabBarPosition = nil
    host.layoutSubtreeIfNeeded()
    #expect(host.tabBar.frame.width == side, "unset, the bar is the theme's again")
}

@MainActor
@Test func aTabsDetailsAreOpenedByItsChevronAndOnlyInASidebar() throws {
    let host = try barHost("left")
    defer { teardown(host) }
    _ = host.refreshTitles()
    #expect(host.tabBar.tabs[0].canExpand)
    #expect(host.tabBar.tabs[0].expansion == nil)

    host.tabBar.onToggleExpanded?(0)
    #expect(host.isExpanded(tabAt: 0))
    #expect(try #require(host.tabBar.tabs[0].expansion).contains { $0.kind == .pane })

    // Across there is one line a tab; the choice is kept for the way back.
    host.tabBarPosition = .top
    _ = host.refreshTitles()
    #expect(!host.canExpand(tabAt: 0))
    #expect(host.tabBar.tabs[0].expansion == nil)
    host.tabBarPosition = nil
    _ = host.refreshTitles()
    #expect(host.tabBar.tabs[0].expansion != nil)

    host.tabBar.onToggleExpanded?(0)
    #expect(host.tabBar.tabs[0].expansion == nil)
}
