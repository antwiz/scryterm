import AppKit
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing

@testable import TTYApp

// Dragging panes and tabs: every one of these presses, moves and lets go
// through the window, as a hand would.

/// Gives mouse events out as the window in use does: the view pressed keeps
/// the mouse until it is let go or hidden. AppKit's own routing drops
/// the first press in an app that is not the active one, which a test's
/// never is.
final class WindowInUse: NSWindow {
    private var pressed: NSView?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pressed = contentView.flatMap { content in
                content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? .zero)
            }
            pressed?.mouseDown(with: event)
        case .leftMouseDragged where pressed?.isHiddenOrHasHiddenAncestor == false: pressed?.mouseDragged(with: event)
        case .leftMouseUp:
            if pressed?.isHiddenOrHasHiddenAncestor == false { pressed?.mouseUp(with: event) }
            pressed = nil
        case .leftMouseDragged: break
        default: super.sendEvent(event)
        }
    }
}

@MainActor
private final class Hand {
    let host: TabbedPaneHost
    let window: NSWindow
    private var number = 0

    init(tabs: Int = 1, script: String = "sleep 30") throws {
        let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
        let size = PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
        func terminal() throws -> TerminalView {
            let session = try TerminalSession(
                .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]), size: size)
            return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
        }
        let host = TabbedPaneHost(first: PaneContainerView(first: try terminal()) { _ in try terminal() }) { _ in
            try terminal()
        }
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        host.directoryBar = .top
        host.tabBarWidth = 180
        var theme = ResolvedTheme.defaults
        theme.tabs.position = .left
        host.apply(theme)
        window = WindowInUse(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        self.host = host
        for _ in 1..<tabs { host.newTab() }
        host.layoutSubtreeIfNeeded()
    }

    func finish() {
        for panes in host.allPanes { for view in panes.terminalViews { view.session.terminate() } }
        window.close()
    }

    func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
        number += 1
        // The bar takes a press by what it last drew.
        // Its tabs know where they are once drawn; one tab alone has no bar.
        let bar = host.tabBar
        if !bar.bounds.isEmpty {
            bar.cacheDisplay(in: bar.bounds, to: try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds)))
        }
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: 1))
        // Through the app, as events come: a drag listens there.
        NSApplication.shared.sendEvent(event)
    }

    /// Down at one point and along to another, still holding.
    func pick(up start: CGPoint, to end: CGPoint) throws {
        try send(.leftMouseDown, start)
        for step in 1...4 {
            let t = CGFloat(step) / 4
            try send(
                .leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
        }
    }

    func drag(_ start: CGPoint, to end: CGPoint) throws {
        try pick(up: start, to: end)
        try send(.leftMouseUp, end)
    }

    /// The empty middle of a pane's directory bar.
    func bar(_ index: Int) throws -> CGPoint {
        let panes = try #require(host.activePanes)
        let frame = panes.paneFrames[index].frame
        return host.convert(CGPoint(x: frame.midX, y: frame.minY + 10), from: panes)
    }

    func pane(_ index: Int, _ x: CGFloat, _ y: CGFloat) throws -> CGPoint {
        let panes = try #require(host.activePanes)
        let frame = panes.paneFrames[index].frame
        return host.convert(CGPoint(x: frame.minX + frame.width * x, y: frame.minY + frame.height * y), from: panes)
    }

    func tab(_ index: Int) throws -> CGPoint {
        let frame = try #require(host.tabBar.frame(ofTab: index))
        return host.convert(CGPoint(x: frame.midX, y: frame.midY), from: host.tabBar)
    }

    var terminals: [TerminalView] { host.activePanes?.terminalViews ?? [] }
}

@MainActor
@Test func aPaneDraggedOntoAnothersEdgeGoesThere() throws {
    let hand = try Hand()
    defer { hand.finish() }
    let panes = try #require(hand.host.activePanes)
    panes.splitFocused(axis: .horizontal)
    let (left, right) = (hand.terminals[0], hand.terminals[1])

    try hand.drag(hand.bar(0), to: hand.pane(1, 0.5, 0.95))
    #expect(hand.terminals.map(ObjectIdentifier.init) == [right, left].map(ObjectIdentifier.init))
    #expect(left.frame.minY > right.frame.maxY, "under it")
    #expect(left.frame.width == right.frame.width && left.frame.width > 600, "and both as wide as the tab")
    #expect(panes.focusedView === left, "with the keyboard")
    #expect(hand.window.firstResponder === left)
    #expect(hand.host.tabCount == 1)
    #expect(hand.host.drag == nil)
}

@MainActor
@Test func aPaneDroppedInTheMiddleOfAnotherTradesPlaces() throws {
    let hand = try Hand()
    defer { hand.finish() }
    let panes = try #require(hand.host.activePanes)
    panes.splitFocused(axis: .horizontal)
    panes.tree = panes.tree.resizing(splitAt: 0, to: 0.3)
    let (left, right) = (hand.terminals[0], hand.terminals[1])
    let narrow = left.frame

    try hand.drag(hand.bar(0), to: hand.pane(1, 0.5, 0.5))
    #expect(right.frame == narrow, "the split keeps its sizes")
    #expect(left.frame.minX > right.frame.maxX)
}

@MainActor
@Test func aPaneDroppedOnItselfOrNowhereStaysPut() throws {
    let hand = try Hand()
    defer { hand.finish() }
    let panes = try #require(hand.host.activePanes)
    panes.splitFocused(axis: .horizontal)
    let before = panes.tree
    try hand.drag(hand.bar(0), to: hand.pane(0, 0.5, 0.8))
    #expect(panes.tree == before)
    try hand.drag(hand.bar(0), to: CGPoint(x: 400, y: -80))
    #expect(panes.tree == before)
    #expect(hand.host.drag == nil)
}

@MainActor
@Test func aTabDroppedOnAnotherCombinesThem() throws {
    let hand = try Hand(tabs: 3)
    defer { hand.finish() }
    let host = hand.host
    host.select(0)
    host.activePanes?.splitFocused(axis: .vertical)
    let incoming = hand.terminals
    host.select(2)
    let kept = try #require(hand.terminals.first)
    host.select(1)

    // From behind, without ever being looked at.
    try hand.drag(hand.tab(0), to: hand.tab(2))
    #expect(host.tabCount == 2)
    #expect(host.activeTabIndex == 1, "the combined tab is in front")
    #expect(hand.terminals.map(ObjectIdentifier.init) == ([kept] + incoming).map(ObjectIdentifier.init))
    #expect(incoming.allSatisfy { $0.frame.minX > kept.frame.maxX }, "to its right, split as it was")
    #expect(incoming[0].frame.maxY < incoming[1].frame.minY)
    #expect(hand.terminals.allSatisfy { $0.session.exit == nil }, "still running")
    #expect(host.activePanes?.focusedView === incoming[1])
}

@MainActor
@Test func aTabDraggedOntoThePanesInFrontGoesWhereItIsDropped() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    let incoming = try #require(hand.terminals.first)
    host.select(0)
    let kept = try #require(hand.terminals.first)

    try hand.pick(up: hand.tab(1), to: CGPoint(x: 700, y: 30))
    #expect(host.activePanes?.focusedView === kept, "the tab it is dropped on stays in front")
    #expect(host.drag?.target != nil)
    #expect(host.drag?.overlay.slotFrame != nil && host.drag?.overlay.cardFrame != nil)
    let grid = kept.frame
    #expect(host.activePanes?.paneCount == 1 && kept.frame == grid, "and nothing moves before the drop")
    try hand.send(.leftMouseUp, hand.pane(0, 0.5, 0.04))

    #expect(host.tabCount == 1)
    #expect(hand.terminals.map(ObjectIdentifier.init) == [incoming, kept].map(ObjectIdentifier.init))
    #expect(incoming.frame.maxY < kept.frame.minY, "above")
}

@MainActor
@Test func aPaneDraggedToAnotherTabOrPastThemMoves() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    host.select(0)
    host.activePanes?.splitFocused(axis: .horizontal)
    host.activePanes?.splitFocused(axis: .horizontal)
    let moving = hand.terminals[2]
    try hand.drag(hand.bar(2), to: hand.tab(1))
    #expect(host.activeTabIndex == 1 && hand.terminals.count == 2 && hand.terminals[1] === moving)
    #expect(host.panes(atTab: 0)?.paneCount == 2)

    let plus = try #require(host.tabBar.layoutNewTab(after: (0..<2).compactMap { host.tabBar.frame(ofTab: $0) }))
    try hand.drag(hand.bar(1), to: host.convert(CGPoint(x: plus.midX, y: plus.midY), from: host.tabBar))
    #expect(host.tabCount == 3 && host.activeTabIndex == 2, "a tab of its own")
    #expect(hand.terminals.count == 1 && hand.terminals[0] === moving)
    #expect(moving.session.exit == nil)
}

@MainActor
@Test func waitingOnATabBringsItForwardToDropOnItsPanes() async throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    host.select(0)
    host.activePanes?.splitFocused(axis: .horizontal)
    let moving = hand.terminals[1]
    try hand.pick(up: hand.bar(1), to: hand.tab(1))
    #expect(host.activeTabIndex == 0)
    let deadline = Date().addingTimeInterval(5)
    while host.activeTabIndex == 0, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(host.activeTabIndex == 1)

    // The bar it was picked up by is hidden now, and hears no more.
    let end = try hand.pane(0, 0.05, 0.5)
    try hand.send(.leftMouseDragged, end)
    try hand.send(.leftMouseUp, end)
    #expect(hand.terminals.count == 2 && hand.terminals[0] === moving, "on the left, where it was dropped")
}

@MainActor
@Test func escapePutsWhatIsDraggedBack() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    host.select(0)
    try hand.pick(up: hand.tab(1), to: hand.pane(0, 0.9, 0.5))
    let escape = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: hand.window.windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
    NSApplication.shared.sendEvent(escape)
    #expect(host.drag == nil)
    try hand.send(.leftMouseUp, hand.pane(0, 0.9, 0.5))
    #expect(host.tabCount == 2 && host.activeTabIndex == 0 && hand.terminals.count == 1)
}

@MainActor
@Test func aDragEndsWhenItsPaneDoes() throws {
    let hand = try Hand()
    defer { hand.finish() }
    let panes = try #require(hand.host.activePanes)
    panes.splitFocused(axis: .horizontal)
    let end = try hand.pane(0, 0.1, 0.5)
    try hand.pick(up: hand.bar(1), to: end)
    #expect(hand.host.drag != nil)
    panes.close(panes.tree.leaves[1])
    #expect(hand.host.drag == nil)
    try hand.send(.leftMouseUp, end)
    #expect(panes.paneCount == 1)
}

@MainActor
@Test func aProgramThatEndsAfterItsPaneMovedClosesItThere() async throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    try hand.drag(hand.tab(0), to: hand.tab(1))
    #expect(hand.terminals.count == 2)
    let ending = hand.terminals[1]
    ending.session.terminate()
    let deadline = Date().addingTimeInterval(5)
    while host.activePanes?.paneCount == 2, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(host.activePanes?.paneCount == 1 && !host.activePanes!.contains(ending))
}

/// Another tab's agents must not come to read a companion by its pane being
/// dragged beside them.
@MainActor
@Test func aCompanionThatChangesTabIsARegularPane() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let host = hand.host
    host.select(0)
    let panes = try #require(host.activePanes)
    #expect(panes.splitCompanion())
    let companion = try #require(panes.companion)
    try hand.drag(hand.bar(1), to: hand.pane(0, 0.5, 0.97))
    #expect(companion.isCompanion, "it may move about its own tab")
    try hand.drag(hand.bar(1), to: hand.tab(1))
    #expect(host.activePanes?.contains(companion) == true)
    #expect(!companion.isCompanion)
}

@MainActor
@Test func aClickOnATabOrABarIsStillAClick() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let start = try hand.tab(0)
    try hand.send(.leftMouseDown, start)
    try hand.send(.leftMouseDragged, CGPoint(x: start.x + 2, y: start.y + 1))
    try hand.send(.leftMouseUp, CGPoint(x: start.x + 2, y: start.y + 1))
    #expect(hand.host.activeTabIndex == 0)
    // Further, but let go over the tab it began on: an unsteady click.
    let other = try hand.tab(1)
    try hand.drag(other, to: CGPoint(x: other.x + 12, y: other.y))
    #expect(hand.host.activeTabIndex == 1 && hand.host.tabCount == 2)
}

// MARK: - The panel's sections

extension Hand {
    fileprivate func openPanel() throws -> CGPoint {
        host.showsChanges = true
        host.layoutSubtreeIfNeeded()
        host.changesPanel.layoutSubtreeIfNeeded()
        let header = try #require(host.changesPanel.headerRects.first { $0.section == .files }).rect
        return host.convert(CGPoint(x: header.midX, y: header.midY), from: host.changesPanel)
    }

    fileprivate func header(of pane: SectionPane) -> CGPoint {
        host.convert(CGPoint(x: pane.header.midX, y: pane.header.midY), from: pane)
    }
}

@MainActor
@Test func aSectionIsDraggedOutOfThePanelAndAboutLikeATerminal() throws {
    let hand = try Hand()
    defer { hand.finish() }
    let header = try hand.openPanel()
    let terminal = try #require(hand.terminals.first)

    try hand.pick(up: header, to: try hand.pane(0, 0.05, 0.5))
    #expect(hand.host.changesPanel.separated.isEmpty, "nothing moves until the drop")
    try hand.send(.leftMouseUp, try hand.pane(0, 0.05, 0.5))
    let pane = try #require(hand.host.changesPanel.separated[.files])
    #expect(pane.frame.maxX <= terminal.frame.minX, "on the side it was dropped")
    #expect(hand.host.drag == nil)

    // Then by its own header: under the terminal, and in its place.
    try hand.drag(hand.header(of: pane), to: try hand.pane(1, 0.5, 0.95))
    #expect(pane.frame.minY >= terminal.frame.maxY)
    try hand.drag(hand.header(of: pane), to: try hand.pane(0, 0.5, 0.5))
    #expect(pane.frame.maxY <= terminal.frame.minY)
    #expect(kill(terminal.session.process.pid, 0) == 0)

    // And home again.
    let panel = hand.host.changesPanel
    try hand.drag(hand.header(of: pane), to: hand.host.convert(CGPoint(x: 100, y: 300), from: panel))
    #expect(panel.separated.isEmpty && panel.files.superview === panel)
    #expect(hand.host.activePanes?.tree.count == 1)
}

@MainActor
@Test func aTerminalTradesPlacesWithASection() throws {
    let hand = try Hand()
    defer { hand.finish() }
    hand.host.changesPanel.separate(.files)
    let pane = try #require(hand.host.changesPanel.separated[.files])
    let terminal = try #require(hand.terminals.first)
    #expect(terminal.frame.maxX <= pane.frame.minX)
    try hand.drag(try hand.bar(0), to: try hand.pane(1, 0.5, 0.5))
    #expect(pane.frame.maxX <= terminal.frame.minX)
}

@MainActor
@Test func aSectionGoesToAnotherTabButNeverHasOneAlone() throws {
    let hand = try Hand(tabs: 2)
    defer { hand.finish() }
    let panel = hand.host.changesPanel
    panel.separate(.files)
    let pane = try #require(panel.separated[.files])
    let from = hand.host.activeTabIndex

    let bar = hand.host.tabBar.frame
    try hand.drag(hand.header(of: pane), to: CGPoint(x: bar.midX, y: bar.maxY - 60))
    #expect(hand.host.tabCount == 2 && hand.host.activePanes?.id(of: pane) != nil)

    try hand.drag(hand.header(of: pane), to: try hand.tab(1 - from))
    #expect(hand.host.activeTabIndex == 1 - from)
    #expect(hand.host.activePanes?.id(of: pane) != nil && pane.isShowing)

    // One tab onto the other takes the section with it.
    try hand.drag(try hand.tab(1 - from), to: try hand.tab(from))
    #expect(hand.host.tabCount == 1)
    #expect(hand.host.activePanes?.paneCount == 2 && hand.host.activePanes?.id(of: pane) != nil)
}

@MainActor
@Test func escapePutsASectionBackInThePanel() throws {
    let hand = try Hand()
    defer { hand.finish() }
    try hand.pick(up: try hand.openPanel(), to: try hand.pane(0, 0.5, 0.05))
    let escape = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: hand.window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    NSApplication.shared.sendEvent(escape)
    #expect(hand.host.drag == nil && hand.host.changesPanel.separated.isEmpty)
    #expect(hand.host.activePanes?.tree.count == 1)
}
