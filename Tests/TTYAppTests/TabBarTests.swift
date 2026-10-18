import AppKit
import Foundation
import Testing
import TTYTheme
@testable import TTYApp

@MainActor
private func bar(
    style: Theme.Chrome.TabBar,
    titles: [String] = ["one", "two", "three"],
    active: Int = 0,
    size: CGSize = CGSize(width: 600, height: 30)
) -> TabBarView {
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(origin: .zero, size: size)
    view.tabs = titles.enumerated().map {
        TabBarView.Tab(title: $1, isActive: $0 == active)
    }
    return view
}

/// Draws the bar into a bitmap, which is what a window capture does.
@MainActor
private func render(_ view: TabBarView) -> NSBitmapImageRep? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
}

@MainActor
@Test(arguments: [
    Theme.Chrome.TabBar.Position.top,
    .bottom,
    .left,
])
func everyPositionDrawsWithoutCrashing(_ position: Theme.Chrome.TabBar.Position) {
    // A vertical bar is a different enough layout that it crashed the first
    // time it was drawn; every placement gets exercised here.
    var style = Theme.Chrome.TabBar()
    style.position = position
    style.size = position == .left ? 170 : 30
    let size = position == .left
        ? CGSize(width: 170, height: 500)
        : CGSize(width: 600, height: 30)

    let view = bar(style: style, size: size)
    #expect(render(view) != nil)
}

@MainActor
@Test(arguments: [
    Theme.Chrome.TabBar.Indicator.none,
    .underline,
    .pill,
    .glow,
])
func everyIndicatorDrawsWithoutCrashing(_ indicator: Theme.Chrome.TabBar.Indicator) {
    var style = Theme.Chrome.TabBar()
    style.indicator = indicator
    style.activeBackground = ThemeColor(hex: "#2a0d1f")
    style.indicatorColor = ThemeColor(hex: "#ff2e88")
    #expect(render(bar(style: style)) != nil)
}

@MainActor
@Test func aVerticalBarStacksTabsAtItsOwnTabSize() {
    var style = Theme.Chrome.TabBar()
    style.position = .left
    style.size = 170
    style.tabSize = 34
    style.gap = 2

    let view = bar(style: style, size: CGSize(width: 170, height: 500))
    _ = render(view)

    // Tab height comes from tabSize, not from the bar's width: deriving it
    // from the width gave 160pt-tall tabs on a wide sidebar.
    #expect(view.tabIndex(at: CGPoint(x: 80, y: 10)) == 0)
    #expect(view.tabIndex(at: CGPoint(x: 80, y: 50)) == 1)
    #expect(view.tabIndex(at: CGPoint(x: 80, y: 90)) == 2)
    #expect(view.tabIndex(at: CGPoint(x: 80, y: 400)) == nil, "past the last tab")
}

@MainActor
@Test func aHorizontalBarSharesItsWidth() {
    var style = Theme.Chrome.TabBar()
    style.position = .top
    style.gap = 0

    let view = bar(style: style, size: CGSize(width: 600, height: 30))
    _ = render(view)

    #expect(view.tabIndex(at: CGPoint(x: 10, y: 15)) == 0)
    #expect(view.tabIndex(at: CGPoint(x: 300, y: 15)) == 1)
    #expect(view.tabIndex(at: CGPoint(x: 590, y: 15)) == 2)
}

@MainActor
@Test func visibilityFollowsTheThemeAndTabCount() {
    var style = Theme.Chrome.TabBar()
    let view = TabBarView()
    view.style = style

    // One tab means no bar by default: a terminal that has never been
    // tabbed should not grow chrome it does not need.
    #expect(!view.isVisible(tabCount: 1))
    #expect(view.isVisible(tabCount: 2))

    style.showWithSingleTab = true
    view.style = style
    #expect(view.isVisible(tabCount: 1))

    style.position = .hidden
    view.style = style
    #expect(!view.isVisible(tabCount: 1))
    #expect(!view.isVisible(tabCount: 5), "hidden means hidden")
}

@MainActor
@Test func clickingATabSelectsIt() {
    let view = bar(style: Theme.Chrome.TabBar(), size: CGSize(width: 600, height: 30))
    _ = render(view)

    var selected: Int?
    view.onSelect = { selected = $0 }
    #expect(view.tabIndex(at: CGPoint(x: 300, y: 15)) == 1)
    view.onSelect?(1)
    #expect(selected == 1)
}

@MainActor
@Test func longTitlesKeepTheirEnd() {
    // Titles are usually a path or a command with the distinguishing part
    // last, so trimming the tail would leave every tab reading the same.
    let truncated = TabBarView.truncate("~/projects/ttyerminal/Sources/TTYApp", to: 14)
    #expect(truncated.count == 14)
    #expect(truncated.hasPrefix("…"))
    #expect(truncated.hasSuffix("TTYApp"))

    #expect(TabBarView.truncate("short", to: 20) == "short")
}

@MainActor
@Test func inactiveTabsFillWithTheirOwnBackground() throws {
    let theme = try stylesheet("""
        tabbar { background: #000000; }
        tab { background: #ff0000; }
        tab:active { background: #00ff00; }
        """)
    let view = bar(style: theme.tabs, size: CGSize(width: 600, height: 30))
    let rep = try #require(render(view))
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width

    // Middle of the top edge: inside the tab, clear of its title and corners.
    func color(at point: CGPoint) -> NSColor? {
        rep.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?
            .usingColorSpace(.sRGB)
    }
    let inactive = CGPoint(x: 500, y: 3)
    let active = CGPoint(x: 100, y: 3)
    #expect(view.tabIndex(at: inactive) == 2)
    #expect(view.tabIndex(at: active) == 0)

    // The bitmap is colour-managed, so a pure primary comes back near, not
    // at, its value; which channel dominates is what the fill decides.
    let red = try #require(color(at: inactive))
    #expect(red.redComponent - max(red.greenComponent, red.blueComponent) > 0.5)
    let green = try #require(color(at: active))
    #expect(green.greenComponent - max(green.redComponent, green.blueComponent) > 0.5)
}

@MainActor
@Test func withoutAnInactiveBackgroundTheBarShowsThrough() throws {
    let theme = try stylesheet("""
        tabbar { background: #0000ff; }
        tab:active { background: #00ff00; }
        """)
    let view = bar(style: theme.tabs, size: CGSize(width: 600, height: 30))
    let rep = try #require(render(view))
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    let color = try #require(
        rep.colorAt(x: Int(500 * scale), y: Int(3 * scale))?.usingColorSpace(.sRGB)
    )
    #expect(color.blueComponent - max(color.redComponent, color.greenComponent) > 0.5)
}
