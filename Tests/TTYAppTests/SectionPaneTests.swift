import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing

@testable import TTYApp

// The side panel's sections as panes, and a tab in a window of its own.

@MainActor
private final class Desk {
    let terminal: TerminalWindow
    var host: TabbedPaneHost { terminal.host }
    var panel: ChangesView { terminal.host.changesPanel }

    init() throws {
        terminal = TerminalWindow(
            title: "Test", tree: .leaf(try Desk.pane()), focusing: 0, makePane: { _ in try Desk.pane() })
        terminal.window.setContentSize(NSSize(width: 1000, height: 640))
        terminal.window.isReleasedWhenClosed = false
        // Nothing here asks a forge, a container engine or the ports.
        terminal.setIntegrations(ci: false, ports: false, containers: false)
    }

    static func pane() throws -> TerminalView {
        let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
        let size = PtySize(
            columns: 60, rows: 20, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight)
        let session = try TerminalSession(
            .init(
                executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"],
                workingDirectory: NSTemporaryDirectory()), size: size)
        return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    }

    func finish() { terminal.window.close() }

    /// A click in the side panel, or in a section's pane.
    func click(_ point: CGPoint, in other: NSView? = nil) throws {
        let view = other ?? panel
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: terminal.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1))
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }
}

@MainActor
@Test func aSectionsButtonMakesItAPaneAndClosingThatPutsItBack() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.toggleFiles()
    desk.panel.layoutSubtreeIfNeeded()
    let tree = desk.panel.files
    let panes = try #require(desk.host.activePanes)
    let terminal = try #require(panes.focusedView)
    let before = terminal.frame.width
    let header = try #require(desk.panel.headerRects.first { $0.section == .files }).rect
    let button = desk.panel.separateButton(in: header)
    #expect(header.contains(button))

    try desk.click(CGPoint(x: button.midX, y: button.midY))
    let pane = try #require(desk.panel.separated[.files])
    #expect(pane.superview === panes, "in the window, among the terminals")
    #expect(tree.superview === pane, "the tree itself, not a second one")
    #expect(!desk.panel.shownSections.contains(.files))
    #expect(tree.isActive && !tree.isHiddenOrHasHiddenAncestor)
    #expect(terminal.frame.width < before && terminal.frame.maxX <= pane.frame.minX, "beside it, not over it")
    #expect(panes.focusedView === terminal && panes.paneCount == 1)

    try desk.click(CGPoint(x: pane.closeButton.midX, y: pane.closeButton.midY), in: pane)
    #expect(desk.panel.separated.isEmpty && panes.tree.count == 1)
    #expect(tree.superview === desk.panel)
    #expect(desk.panel.shownSections.contains(.files))
}

@MainActor
@Test func aSectionsPaneWorksWithThePanelShut() throws {
    let desk = try Desk()
    defer { desk.finish() }
    #expect(!desk.host.showsChanges)
    desk.terminal.togglePane(of: .files)
    #expect(desk.panel.files.isActive)
    #expect(desk.panel.files.root != nil, "it follows the focused pane")
    desk.terminal.togglePane(of: .files)
    #expect(!desk.terminal.hasSectionPanes)
    #expect(!desk.panel.files.isActive, "nothing runs once it is out of sight")
}

@MainActor
@Test func sectionsStopWhileAnotherTabIsInFront() throws {
    let desk = try Desk()
    defer { desk.finish() }
    for section in ChangesView.Section.allCases { desk.terminal.togglePane(of: section) }
    #expect(desk.panel.separated.count == ChangesView.Section.allCases.count)
    #expect(desk.panel.bodies.values.allSatisfy { $0.isExpanded })
    desk.terminal.newTab()
    #expect(desk.panel.bodies.values.allSatisfy { !$0.isExpanded && !$0.isActive })
    #expect(!desk.panel.controller.isActive && !desk.panel.files.isActive)
    // Asking for the files goes to the tab they are in.
    desk.terminal.toggleFiles()
    #expect(desk.host.activeTabIndex == 0 && !desk.host.showsChanges)
    #expect(desk.panel.files.isActive)
}

@MainActor
@Test func theChangesPaneReadsThePanelsSnapshot() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.togglePane(of: .changes)
    let pane = try #require(desk.panel.separated[.changes])
    let alone = try #require(pane.content as? ChangesView)
    #expect(alone.controller === desk.panel.controller)
    #expect(desk.panel.controller.isActive)
    alone.layoutSubtreeIfNeeded()
    #expect(alone.changesBody == alone.bounds)
    #expect(alone.headerRects.isEmpty)
}

@MainActor
@Test func everySectionAtOnceSharesTheWindowAndShutsTheEmptyPanel() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.toggleFiles()
    desk.terminal.separateSections()
    #expect(!desk.host.showsChanges, "nothing left in it")
    desk.host.layoutSubtreeIfNeeded()
    let panes = try #require(desk.host.activePanes)
    let frames = panes.paneFrames.map(\.frame)
    #expect(frames.count == desk.panel.separated.count + 1)
    for (index, frame) in frames.enumerated() {
        #expect(panes.bounds.contains(frame))
        #expect(frames[..<index].allSatisfy { !$0.insetBy(dx: 1, dy: 1).intersects(frame) })
    }
    desk.terminal.putSectionsBack()
    #expect(panes.tree.count == 1)
}

@MainActor
@Test func aSectionNeverHasTheKeyboardOrKeepsATabOpen() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.newTab()
    let panes = try #require(desk.host.activePanes)
    let left = try #require(panes.focusedView)
    desk.terminal.togglePane(of: .files)
    #expect(!panes.moveFocus(.right))
    #expect(panes.focusedView === left)
    desk.terminal.splitRight()
    let right = try #require(panes.focusedView)
    #expect(panes.moveFocus(.left) && panes.focusedView === left)
    panes.cycleFocus()
    panes.cycleFocus()
    #expect(panes.focusedView === left, "round two panes, not three")
    #expect(panes.arrangement?.tree.count == 2, "a session saves the terminals")

    panes.close(left)
    #expect(panes.focusedView === right)
    panes.close(right)
    #expect(desk.host.tabCount == 1)
    #expect(desk.panel.separated.isEmpty && desk.panel.files.superview === desk.panel)
}

@MainActor
@Test func aTabThatGoesLeavesItsSectionsBehind() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.newTab()
    desk.terminal.togglePane(of: .files)
    desk.host.closeTab(at: 1)
    #expect(desk.panel.separated.isEmpty && desk.panel.files.superview === desk.panel)

    desk.terminal.newTab()
    desk.terminal.togglePane(of: .files)
    let released = try #require(desk.terminal.releaseTab())
    defer { for view in released.terminalViews { view.session.terminate() } }
    #expect(released.tree.count == 1)
    #expect(desk.panel.separated.isEmpty && desk.panel.files.superview === desk.panel)
}

@MainActor
@Test func aTabMovesToAWindowWithItsProgramsRunning() throws {
    let desk = try Desk()
    defer { desk.finish() }
    #expect(!desk.terminal.canMoveTab && desk.terminal.releaseTab() == nil, "the only tab has its window")
    desk.terminal.newTab()
    desk.terminal.splitRight()
    let views = try #require(desk.host.activePanes).terminalViews
    let pids = views.map { $0.session.process.pid }

    let tab = try #require(desk.terminal.releaseTab())
    #expect(desk.host.tabCount == 1)
    let moved = TerminalWindow(title: "Other", tab: tab, size: desk.host.frame.size) { _ in try Desk.pane() }
    let other = try #require(moved)
    other.window.isReleasedWhenClosed = false
    defer { other.window.close() }
    #expect(other.host.activePanes?.terminalViews.map(ObjectIdentifier.init) == views.map(ObjectIdentifier.init))
    #expect(views.allSatisfy { $0.window === other.window })
    #expect(pids.allSatisfy { kill($0, 0) == 0 })
    // The window it left no longer hears of it.
    for _ in views { other.closeFocusedPane() }
    #expect(desk.host.tabCount == 1)
}

@MainActor
@Test func aPaneMovesToATabOfItsOwn() throws {
    let desk = try Desk()
    defer { desk.finish() }
    #expect(!desk.terminal.movePaneToNewTab(), "alone, it has its tab")
    desk.terminal.splitRight()
    let pane = try #require(desk.host.activePanes?.focusedView)
    #expect(desk.terminal.movePaneToNewTab())
    #expect(desk.host.tabCount == 2)
    #expect(desk.host.activePanes?.terminalViews.map(ObjectIdentifier.init) == [ObjectIdentifier(pane)])
}
