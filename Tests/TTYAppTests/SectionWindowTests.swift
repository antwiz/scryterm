import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing

@testable import TTYApp

// The side panel's sections in windows of their own, and a tab in another.

@MainActor
private final class Desk {
    let terminal: TerminalWindow
    var host: TabbedPaneHost { terminal.host }
    var panel: ChangesView { terminal.host.changesPanel }

    init(kind: TerminalWindow.Kind = .standard) throws {
        terminal = TerminalWindow(
            title: "Test", tree: .leaf(try Desk.pane()), focusing: 0, kind: kind, makePane: { _ in try Desk.pane() })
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

    /// A click in the side panel, where a section's header has it.
    func click(_ point: CGPoint) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: panel.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: terminal.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1))
            if type == .leftMouseDown { panel.mouseDown(with: event) } else { panel.mouseUp(with: event) }
        }
    }
}

@MainActor
@Test func aSectionsButtonGivesItAWindowAndClosingThatPutsItBack() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.toggleFiles()
    desk.panel.layoutSubtreeIfNeeded()
    let tree = desk.panel.files
    let header = try #require(desk.panel.headerRects.first { $0.section == .files }).rect
    let button = desk.panel.separateButton(in: header)
    #expect(header.contains(button))

    try desk.click(CGPoint(x: button.midX, y: button.midY))
    let window = try #require(desk.panel.windows[.files])
    #expect(tree.window === window.panel, "the tree itself, not a second one")
    #expect(!desk.panel.shownSections.contains(.files))
    #expect(tree.isActive && !tree.isHiddenOrHasHiddenAncestor)
    #expect(window.panel.styleMask.contains([.titled, .closable, .resizable]))
    #expect(!window.panel.canBecomeMain, "menus go on acting on the terminal")

    window.panel.performClose(nil)
    #expect(desk.panel.windows.isEmpty)
    #expect(tree.superview === desk.panel)
    #expect(desk.panel.shownSections.contains(.files))
}

@MainActor
@Test func aSectionsWindowWorksWithThePanelShut() throws {
    let desk = try Desk()
    defer { desk.finish() }
    #expect(!desk.host.showsChanges)
    desk.terminal.toggleWindow(of: .files)
    #expect(desk.panel.files.isActive)
    #expect(desk.panel.files.root != nil, "it follows the focused pane")
    // Asking for the files again brings their window forward.
    desk.terminal.toggleFiles()
    #expect(!desk.host.showsChanges)
    desk.terminal.toggleWindow(of: .files)
    #expect(!desk.terminal.hasSectionWindows)
    #expect(!desk.panel.files.isActive, "nothing runs once it is out of sight")
}

@MainActor
@Test func aWindowOutOfSightStopsItsSection() throws {
    let desk = try Desk()
    defer { desk.finish() }
    for section in ChangesView.Section.allCases { desk.terminal.toggleWindow(of: section) }
    #expect(desk.panel.windows.count == ChangesView.Section.allCases.count)
    #expect(desk.panel.bodies.values.allSatisfy { $0.isExpanded })
    for window in desk.panel.windows.values { window.panel.orderOut(nil) }
    for window in desk.panel.windows.values {
        window.windowDidChangeOcclusionState(Notification(name: NSWindow.didChangeOcclusionStateNotification))
    }
    #expect(desk.panel.bodies.values.allSatisfy { !$0.isExpanded && !$0.isActive })
    #expect(!desk.panel.controller.isActive && !desk.panel.files.isActive)
}

@MainActor
@Test func theChangesWindowReadsThePanelsSnapshot() throws {
    let desk = try Desk()
    defer { desk.finish() }
    desk.terminal.toggleWindow(of: .changes)
    let window = try #require(desk.panel.windows[.changes])
    let alone = try #require(window.view as? ChangesView)
    #expect(alone.controller === desk.panel.controller)
    #expect(desk.panel.controller.isActive)
    alone.layoutSubtreeIfNeeded()
    #expect(alone.changesBody == alone.bounds)
    #expect(alone.headerRects.isEmpty)
}

@MainActor
@Test func aTerminalWindowTakesItsSectionsWithIt() throws {
    let desk = try Desk()
    desk.terminal.toggleWindow(of: .files)
    desk.terminal.toggleWindow(of: .history)
    let panels = desk.panel.windows.values.map(\.panel)
    #expect(panels.count == 2 && panels.allSatisfy { $0.isVisible })
    #expect(panels[0].frame.minX != panels[1].frame.minX, "one does not open on top of the other")
    desk.finish()
    #expect(panels.allSatisfy { !$0.isVisible })
}

@MainActor
@Test func theQuickTerminalKeepsItsSections() throws {
    let desk = try Desk(kind: .quick)
    defer { desk.finish() }
    desk.terminal.toggleWindow(of: .files)
    #expect(!desk.terminal.canSeparateSections && !desk.terminal.hasSectionWindows)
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
