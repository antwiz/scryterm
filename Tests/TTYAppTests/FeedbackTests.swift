import AppKit
import Foundation
import TTYAttention
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import Testing

@testable import TTYApp

// What the UI shows about what is happening: a pane's status strip and a
// tab's spinner, hover and close button.

@Test func aPanesMoodBecomesItsStrip() {
    var attention = PaneAttention()
    #expect(PaneStatusView.State(attention) == .idle)
    attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 0)
    #expect(PaneStatusView.State(attention) == .working)
    attention.apply(.command(.finished(exitCode: 2)), visible: true, now: 5)
    #expect(PaneStatusView.State(attention) == .failed)
    attention.apply(.command(.outputStarted(command: "make")), visible: true, now: 6)
    attention.apply(.command(.finished(exitCode: 0)), visible: true, now: 9)
    #expect(PaneStatusView.State(attention) == .done)
}

@MainActor
@Test func aQuickSuccessYouWatchedDoesNotFlash() {
    let strip = PaneStatusView(frame: CGRect(x: 0, y: 0, width: 300, height: 2))
    strip.show(.working, noticed: true)
    strip.show(.done, noticed: true)
    #expect(strip.state == .idle, "a command quicker than a blink, in the pane you are looking at")

    let elsewhere = PaneStatusView(frame: CGRect(x: 0, y: 0, width: 300, height: 2))
    elsewhere.show(.working, noticed: false)
    elsewhere.show(.done, noticed: false)
    #expect(elsewhere.state == .done, "the same success in a pane you are not looking at is news")

    let broken = PaneStatusView(frame: CGRect(x: 0, y: 0, width: 300, height: 2))
    broken.show(.working, noticed: true)
    broken.show(.failed, noticed: true)
    #expect(broken.state == .failed, "a failure always shows")
}

@MainActor
private func makeContainer(
    script: String = "sleep 30",
    columns: Int = 30,
    rows: Int = 6
) throws -> PaneContainerView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let size = PtySize(
        columns: columns, rows: rows,
        cellWidthPx: glyphs.glyphs.metrics.cellWidth,
        cellHeightPx: glyphs.glyphs.metrics.cellHeight
    )

    func view() throws -> TerminalView {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
            size: size
        )
        return try TerminalView(
            session: session, glyphs: glyphs, options: TerminalRenderer.Options()
        )
    }

    let container = PaneContainerView(first: try view()) { _ in try view() }
    container.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    return container
}

@MainActor
private func teardown(_ container: PaneContainerView) {
    for leaf in container.tree.leaves {
        container.view(for: leaf)?.session.terminate()
    }
}

@MainActor
@Test func everyPaneHasAStripAlongItsTopEdge() throws {
    let container = try makeContainer()
    defer { for leaf in container.tree.leaves { container.view(for: leaf)?.session.terminate() } }
    container.splitFocused(axis: .horizontal)
    container.layoutSubtreeIfNeeded()
    for leaf in container.tree.leaves {
        let pane = try #require(container.view(for: leaf)).frame
        let strip = try #require(container.statusStrip(for: leaf)).frame
        #expect(strip.height == PaneStatusView.height)
        #expect(strip.minY >= pane.minY && strip.minY < pane.minY + 4, "on the pane's top edge")
        #expect(strip.minX >= pane.minX && strip.maxX <= pane.maxX, "and within its width")
    }
    #expect(container.visibleStatusStrips.isEmpty, "at rest nothing shows, and capture draws nothing")
}

@MainActor
private func bar(_ tabs: [TabBarView.Tab]) -> TabBarView {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.showWithSingleTab = true
    style.inactiveForeground = ThemeColor(hex: "#ffffff")
    style.activeForeground = ThemeColor(hex: "#ffffff")
    let view = TabBarView()
    view.style = style
    view.tabs = tabs
    view.frame = CGRect(x: 0, y: 0, width: 400, height: view.thickness)
    return view
}

@MainActor
private func lit(_ view: TabBarView) -> Int {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
    view.cacheDisplay(in: view.bounds, to: rep)
    var total = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                c.redComponent + c.greenComponent + c.blueComponent > 0.15
            {
                total += 1
            }
        }
    }
    return total
}

@MainActor
@Test func aWorkingTabShowsASpinner() {
    let quiet = bar([TabBarView.Tab(title: "a", isActive: true), TabBarView.Tab(title: "b", isActive: false)])
    let busy = bar([
        TabBarView.Tab(title: "a", isActive: true),
        TabBarView.Tab(title: "b", isActive: false, mood: .working),
    ])
    #expect(lit(busy) > lit(quiet) + 10, "the spinner's dots are drawn")
}

@MainActor
@Test func theTabUnderThePointerLightsAndOffersToClose() {
    let view = bar([TabBarView.Tab(title: "a", isActive: true), TabBarView.Tab(title: "b", isActive: false)])
    let before = lit(view)
    let second = CGPoint(x: 300, y: view.bounds.midY)
    view.hover(at: second)
    #expect(view.hovered == 1)
    #expect(lit(view) > before, "a wash and a close button")

    var closed: Int?
    view.onClose = { closed = $0 }
    var selected: Int?
    view.onSelect = { selected = $0 }
    let frame = CGRect(x: 200, y: 0, width: 200, height: view.bounds.height)
    let close = view.closeRect(in: frame)
    // A click on the tab selects it; one on its close button closes it.
    view.mouseDown(with: click(at: CGPoint(x: 230, y: view.bounds.midY), in: view))
    #expect(selected == 1 && closed == nil)
    view.mouseDown(with: click(at: CGPoint(x: close.midX, y: close.midY), in: view))
    #expect(closed == 1)

    view.hover(at: nil)
    #expect(view.hovered == nil)
}

@MainActor
private func click(at point: CGPoint, in view: TabBarView) -> NSEvent {
    let window = NSWindow(contentRect: view.frame, styleMask: [], backing: .buffered, defer: true)
    window.contentView = view
    let inWindow = view.convert(point, to: nil)
    return NSEvent.mouseEvent(
        with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
