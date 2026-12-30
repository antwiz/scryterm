import AppKit
import Foundation
import TTYAttention
import TTYTheme
import Testing

@testable import TTYApp

@MainActor
private func bar(
    style: TabBarStyle,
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
    TabBarStyle.Position.top,
    .bottom,
    .left,
])
func everyPositionDrawsItsTabs(_ position: TabBarStyle.Position) throws {
    // A vertical bar is a different enough layout that it crashed the first
    // time it was drawn; every placement gets exercised here.
    var style = TabBarStyle()
    style.position = position
    style.size = position == .left ? 170 : 30
    let size =
        position == .left
        ? CGSize(width: 170, height: 500)
        : CGSize(width: 600, height: 30)

    let tabs = try #require(render(bar(style: style, size: size))?.tiffRepresentation)
    let empty = try #require(render(bar(style: style, titles: [], size: size))?.tiffRepresentation)
    #expect(tabs != empty)
}

@MainActor
@Test(arguments: [
    TabBarStyle.Indicator.none,
    .underline,
    .pill,
    .glow,
])
func everyIndicatorDrawsItself(_ indicator: TabBarStyle.Indicator) throws {
    var style = TabBarStyle()
    style.activeBackground = ThemeColor(hex: "#2a0d1f")
    style.indicatorColor = ThemeColor(hex: "#ff2e88")
    style.indicator = .none
    let without = try #require(render(bar(style: style))?.tiffRepresentation)
    style.indicator = indicator
    let with = try #require(render(bar(style: style))?.tiffRepresentation)
    #expect((with == without) == (indicator == .none))
}

@MainActor
@Test func aVerticalBarStacksTabsAtItsOwnTabSize() {
    var style = TabBarStyle()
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
    var style = TabBarStyle()
    style.position = .top
    style.gap = 0

    let view = bar(style: style, size: CGSize(width: 600, height: 30))
    _ = render(view)

    #expect(view.tabIndex(at: CGPoint(x: 10, y: 15)) == 0)
    #expect(view.tabIndex(at: CGPoint(x: 300, y: 15)) == 1)
    #expect(view.tabIndex(at: CGPoint(x: 560, y: 15)) == 2)
    #expect(view.tabIndex(at: CGPoint(x: 590, y: 15)) == nil, "the plus has the end")
    let widths = (0..<3).compactMap { view.frame(ofTab: $0)?.width.rounded() }
    #expect(Set(widths).count == 1)
}

@MainActor
@Test func visibilityFollowsTheThemeAndTabCount() {
    var style = TabBarStyle()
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
@Test func clickingATabSelectsIt() throws {
    let view = bar(style: TabBarStyle(), size: CGSize(width: 600, height: 30))
    _ = render(view)

    var selected: Int?
    view.onSelect = { selected = $0 }
    view.mouseDown(
        with: try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: view.convert(CGPoint(x: 300, y: 15), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    #expect(selected == 1)
}

@MainActor
@Test func longTitlesKeepTheirEnd() {
    // Titles are usually a path or a command with the distinguishing part
    // last, so trimming the tail would leave every tab reading the same.
    let truncated = TabBarView.truncate("~/projects/scry/Sources/TTYApp", to: 14)
    #expect(truncated.count == 14)
    #expect(truncated.hasPrefix("…"))
    #expect(truncated.hasSuffix("TTYApp"))

    #expect(TabBarView.truncate("short", to: 20) == "short")
}

@MainActor
@Test func inactiveTabsFillWithTheirOwnBackground() throws {
    let theme = try stylesheet(
        """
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
    let theme = try stylesheet(
        """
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

// MARK: - Attention

@MainActor
private func pixel(_ rep: NSBitmapImageRep, _ view: NSView, x: CGFloat, y: CGFloat) -> NSColor? {
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    return rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)
}

@MainActor
@Test func aTabThatNeedsYouCarriesABadge() throws {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.badges.attention.color = ThemeColor(hex: "#ff0000")
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 600, height: 30)
    view.tabs = [
        TabBarView.Tab(title: "one", isActive: true),
        TabBarView.Tab(title: "two", isActive: false, attention: .alert),
    ]
    let rep = try #require(render(view))
    // The badge sits at the trailing edge of the second tab.
    let second = try #require(view.frame(ofTab: 1))
    let badge = try #require(pixel(rep, view, x: second.maxX - 6 - 3.5, y: 15))
    #expect(badge.redComponent - max(badge.greenComponent, badge.blueComponent) > 0.5)
    let first = try #require(view.frame(ofTab: 0))
    let quiet = try #require(pixel(rep, view, x: first.maxX - 6 - 3.5, y: 15))
    #expect(quiet.redComponent < 0.5, "the first tab has nothing to report")
}

@MainActor
@Test func progressFillsItsShareOfTheTab() throws {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.indicatorColor = ThemeColor(hex: "#00ff00")
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 400, height: 30)
    view.tabs = [TabBarView.Tab(title: "", isActive: false, progress: .fraction(0.5))]
    let rep = try #require(render(view))
    // Along the edge nearest the terminal: the bottom, for a top bar.
    let filled = try #require(pixel(rep, view, x: 100, y: 29))
    let empty = try #require(pixel(rep, view, x: 300, y: 29))
    #expect(filled.greenComponent - max(filled.redComponent, filled.blueComponent) > 0.5)
    #expect(empty.greenComponent < 0.5)
}

@MainActor
private func badgeBar(_ configure: (inout TabBarStyle) -> Void) throws -> (NSBitmapImageRep, TabBarView) {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.badges.attention.color = ThemeColor(hex: "#ff0000")
    configure(&style)
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 300, height: 30)
    view.tabs = [TabBarView.Tab(title: "", isActive: false, attention: .alert)]
    return (try #require(render(view)), view)
}

@MainActor
private func isRed(_ color: NSColor?) -> Bool {
    guard let color else { return false }
    return color.redComponent - max(color.greenComponent, color.blueComponent) > 0.5
}

@MainActor
@Test func aBadgeCanMoveToTheLeadingEdge() throws {
    let (rep, view) = try badgeBar { $0.badges.attention.position = .leading }
    #expect(isRed(pixel(rep, view, x: 6 + 3.5, y: 15)))
    let tab = try #require(view.frame(ofTab: 0))
    #expect(!isRed(pixel(rep, view, x: tab.maxX - 6 - 3.5, y: 15)))
}

@MainActor
@Test func aBadgeTakesTheThemesShapeAndSize() throws {
    // A square fills its corners; a dot of the same size does not.
    let (square, view) = try badgeBar {
        $0.badges.attention.shape = .square
        $0.badges.attention.size = 12
    }
    let tab = try #require(view.frame(ofTab: 0))
    let corner = (x: tab.maxX - 6 - 12 + 1, y: CGFloat(15 - 6 + 1))
    #expect(isRed(pixel(square, view, x: CGFloat(corner.x), y: CGFloat(corner.y))))
    let (dot, _) = try badgeBar { $0.badges.attention.size = 12 }
    #expect(!isRed(pixel(dot, view, x: CGFloat(corner.x), y: CGFloat(corner.y))))
}

@MainActor
@Test func aBadgeShapedNoneIsNotDrawn() throws {
    let (rep, view) = try badgeBar { $0.badges.attention.shape = .none }
    let tab = try #require(view.frame(ofTab: 0))
    #expect(!isRed(pixel(rep, view, x: tab.maxX - 6 - 3.5, y: 15)))
}

@MainActor
@Test func progressTakesTheThemesColourTrackAndThickness() throws {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.progress.normal = ProgressStyle(
        color: ThemeColor(hex: "#ff0000"), background: ThemeColor(hex: "#0000ff"), thickness: 6
    )
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 400, height: 30)
    view.tabs = [TabBarView.Tab(title: "", isActive: false, progress: .fraction(0.25))]
    let rep = try #require(render(view))
    #expect(isRed(pixel(rep, view, x: 50, y: 25)), "six points thick, so 25 is inside it")
    let track = try #require(pixel(rep, view, x: 300, y: 27))
    #expect(track.blueComponent - max(track.redComponent, track.greenComponent) > 0.5)
}

@MainActor
@Test func thePillsInsetComesFromTheTheme() throws {
    // With a wide inset the pill leaves the tab's edge showing the bar.
    func edge(inset: Double) throws -> NSColor? {
        var style = TabBarStyle()
        style.background = ThemeColor(hex: "#000000")
        style.indicator = .pill
        style.indicatorColor = ThemeColor(hex: "#ff0000")
        style.indicatorInset = inset
        let view = TabBarView()
        view.style = style
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 30)
        view.tabs = [TabBarView.Tab(title: "", isActive: true)]
        let rep = try #require(render(view))
        return pixel(rep, view, x: 150, y: 5)
    }
    #expect(isRed(try edge(inset: 2)))
    #expect(!isRed(try edge(inset: 8)))
}

// MARK: - Lines

@MainActor
@Test func aBarGrowsToHoldEveryLineATabShows() {
    var style = TabBarStyle()
    style.size = 28
    let view = TabBarView()
    view.style = style
    view.tabs = [
        TabBarView.Tab(title: "one", isActive: true),
        TabBarView.Tab(title: "two", isActive: false),
    ]
    let single = view.thickness
    #expect(single == 28, "one line fits the theme's size")

    style.lines = [.title, .directory, .status]
    view.style = style
    #expect(view.thickness > single + 15, "three lines need more than one")

    style.size = 200
    view.style = style
    #expect(view.thickness == 200, "the theme's size is a minimum")
}

@MainActor
@Test func verticalTabsGrowToo() {
    var style = TabBarStyle()
    style.position = .left
    style.size = 170
    style.tabSize = 20
    style.lines = [.title, .directory, .branch]
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 170, height: 500)
    view.tabs = [
        TabBarView.Tab(
            title: "one", isActive: true, details: [.directory: "~/src", .branch: "main"]),
        TabBarView.Tab(title: "two", isActive: false),
    ]
    #expect(view.thickness == 170, "a sidebar keeps its width")
    #expect(view.contentHeight > 40)
    #expect(view.tabIndex(at: CGPoint(x: 50, y: view.contentHeight - 2)) == 0)
    // A tab with only its title is as tall as its title: a list does not
    // hold room open for a status that is not there.
    let second = view.contentHeight + 1
    #expect(view.tabIndex(at: CGPoint(x: 50, y: second + 20)) == 1)
    #expect(view.tabIndex(at: CGPoint(x: 50, y: second + 40)) == nil)
}

@MainActor
@Test func aBarsPaddingKeepsTabsOffItsEdges() {
    var style = TabBarStyle()
    style.position = .left
    style.size = 170
    style.tabSize = 30
    style.barPadding = 8
    let view = bar(style: style, size: CGSize(width: 170, height: 500))
    _ = render(view)

    #expect(view.tabIndex(at: CGPoint(x: 80, y: 4)) == nil, "above the first tab")
    #expect(view.tabIndex(at: CGPoint(x: 4, y: 20)) == nil, "beside it")
    #expect(view.tabIndex(at: CGPoint(x: 80, y: 20)) == 0)
}

@MainActor
@Test func detailLinesAreDrawnBelowTheTitle() throws {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.lines = [.title, .directory]
    style.showWithSingleTab = true
    style.details[.directory] = TabDetailStyle(color: ThemeColor(hex: "#ff0000"), fontSize: 14)
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 300, height: view.thickness)
    view.tabs = [TabBarView.Tab(title: "", isActive: false, details: [.directory: "WWWWWWWW"])]
    view.frame.size.height = view.thickness
    let rep = try #require(render(view))
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    var red = 0
    for y in 0..<rep.pixelsHigh {
        for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                c.redComponent > 0.6, c.greenComponent < 0.3
            {
                red += 1
            }
        }
    }
    #expect(red > Int(20 * scale), "the directory line is drawn in its theme colour")
}

@MainActor
private func count(_ rep: NSBitmapImageRep, where match: (NSColor) -> Bool) -> Int {
    var total = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), match(c) { total += 1 }
        }
    }
    return total
}

@MainActor
private func bannerBar(
    _ banner: TabDetailStyle.Banner, pixel: Int = 0, pixelText: Bool = false, icon: Bool = false,
    border: Bool = true
) throws -> NSBitmapImageRep {
    var style = TabBarStyle()
    style.background = ThemeColor(hex: "#000000")
    style.lines = [.title, .directory]
    style.showWithSingleTab = true
    style.pixel = pixel
    style.pixelText = pixelText
    // Opaque: the default inactive title is faded, and a faded colour over
    // black is one more colour to count.
    style.inactiveForeground = ThemeColor(hex: "#ffffff")
    style.details[.directory] = TabDetailStyle(
        color: ThemeColor(hex: "#ffffff"), banner: banner,
        background: ThemeColor(hex: "#0000ff"), borderColor: border ? ThemeColor(hex: "#00ff00") : nil,
        icon: icon
    )
    let view = TabBarView()
    view.style = style
    view.tabs = [TabBarView.Tab(title: "t", isActive: false, details: [.directory: "~/src"])]
    view.frame = CGRect(x: 0, y: 0, width: 300, height: view.thickness)
    return try #require(render(view))
}

@MainActor
@Test func aBannerSitsBehindItsLine() throws {
    let blue: (NSColor) -> Bool = { $0.blueComponent > 0.8 && $0.redComponent < 0.2 && $0.greenComponent < 0.2 }
    let green: (NSColor) -> Bool = { $0.greenComponent > 0.8 && $0.redComponent < 0.2 && $0.blueComponent < 0.2 }
    #expect(count(try bannerBar(.none), where: blue) == 0)
    #expect(count(try bannerBar(.plate), where: blue) > 100, "a plate is filled")
    #expect(count(try bannerBar(.plate), where: green) > 20, "and edged")
    #expect(count(try bannerBar(.ribbon), where: blue) > 100)
    #expect(count(try bannerBar(.ribbon), where: green) > 20)
    // A sign's tube is its border colour, and it is lit: a halo of it.
    let sign = try bannerBar(.sign)
    #expect(count(sign, where: green) > 20)
}

@MainActor
@Test func aPillIsACapsuleBehindItsLine() throws {
    let blue: (NSColor) -> Bool = { $0.blueComponent > 0.8 && $0.redComponent < 0.2 && $0.greenComponent < 0.2 }
    let pill = try bannerBar(.pill, border: false)
    #expect(count(pill, where: blue) > 100, "a pill is filled")
    // Its ends are round: the blue in its first column is shorter than in
    // its middle, where a plate's would be the same height.
    let columns = (0..<pill.pixelsWide).map { x in
        (0..<pill.pixelsHigh).filter { y in pill.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map(blue) ?? false }.count
    }
    let filled = columns.indices.filter { columns[$0] > 0 }
    let first = try #require(filled.first)
    let last = try #require(filled.last)
    #expect(columns[first] < columns[(first + last) / 2])
}

@MainActor
@Test func aLineIconIsDrawnInTheLinesColour() throws {
    // White on the blue banner: the text, and with an icon, the glyph too.
    // The glyph is drawn a little faded, so it reads under the text.
    let white: (NSColor) -> Bool = { $0.redComponent > 0.7 && $0.greenComponent > 0.7 && $0.blueComponent > 0.9 }
    let plain = try bannerBar(.pill, pixel: 2, border: false)
    let marked = try bannerBar(.pill, pixel: 2, icon: true, border: false)
    #expect(count(marked, where: white) > count(plain, where: white) + 20)
    // Every glyph is whole pixels of a five-row grid, so a pixel-art bar can
    // lay it on its lattice.
    for line in TabLine.allCases where line != .title {
        let glyph = TabBarView.icon(for: line)
        #expect(!glyph.isEmpty && glyph.count <= 5, "\(line) has a glyph")
        #expect(Set(glyph.map(\.count)).count == 1, "\(line)'s rows are one width")
    }
}

@MainActor
@Test func aBannerMakesRoomForItself() {
    var style = TabBarStyle()
    style.lines = [.title, .directory]
    let view = TabBarView()
    view.style = style
    let plain = view.contentHeight
    style.details[.directory] = TabDetailStyle(banner: .plate)
    view.style = style
    #expect(view.contentHeight > plain)
}

@MainActor
@Test func aPixelArtBarIsDrawnWithoutSmoothing() throws {
    // Antialiasing blends an edge with what is behind it, which makes new
    // colours; pixel art has only the ones the theme named. Counted rather
    // than compared, since colour management shifts each named one a little.
    func colours(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(
                    UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8
                        | UInt32(c.blueComponent * 255))
            }
        }
        return seen.count
    }
    // Background, plate, edge, text, and the plus's one faded ink.
    #expect(colours(try bannerBar(.ribbon, pixel: 2, pixelText: true)) == 5)
    #expect(colours(try bannerBar(.ribbon, pixel: 0)) > 10, "a smooth one's edges and text blend")
}

@MainActor
@Test func aPixelArtBarLettersItsTextSharplyUnlessAskedNotTo() throws {
    // The same banner, the same words: drawn over the bar at full
    // resolution, the text's edges blend into what is behind them; aliased
    // into the bar's 1x bitmap they are blocks of the text colour alone.
    func colours(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(
                    UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8
                        | UInt32(c.blueComponent * 255))
            }
        }
        return seen.count
    }
    let blocky = colours(try bannerBar(.plate, pixel: 2, pixelText: true))
    let sharp = colours(try bannerBar(.plate, pixel: 2))
    #expect(blocky == 5, "background, plate, edge, text and the plus")
    #expect(sharp > blocky + 4, "antialiased text brings its own blends")
}

@MainActor
@Test func rowsHangBelowATabAndAChildIsIndented() throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    style.tabSize = 32
    style.pixelMarks = true
    let view = bar(style: style, size: CGSize(width: 200, height: 400))
    let plain = try #require(view.frame(ofTab: 0))
    view.tabs = [
        TabBarView.Tab(
            title: "agent", isActive: true, mood: .working,
            rows: [.init(.subagent, name: "Explore", mood: .working), .init(.pane, name: "npm run dev", mood: .idle)]),
        TabBarView.Tab(title: "child", isActive: false, depth: 1),
    ]
    let rep = try #require(render(view))
    let parent = try #require(view.frame(ofTab: 0))
    let child = try #require(view.frame(ofTab: 1))
    #expect(parent.height > plain.height, "each row adds to the tab")
    #expect(child.minX == parent.minX + TabBarView.childIndent, "a child sits in under its opener")
    #expect(view.tabIndex(at: CGPoint(x: 100, y: parent.maxY - 4)) == 0, "a row is part of its tab")
    _ = rep

    // More rows than the limit: the last says how many more.
    let many = (0..<7).map { TabBarView.Row(.subagent, name: "agent \($0)", mood: .working) }
    view.tabs = [TabBarView.Tab(title: "busy", isActive: true, rows: many)]
    #expect(view.shownRows(view.tabs[0]).count == TabBarView.rowLimit)
    #expect(view.shownRows(view.tabs[0]).last?.name == "4 more")
}

@MainActor
@Test func aPixelBadgeKeepsItsShapeInWholePixels() {
    var badge = BadgeStyle(shape: .ring, size: 7)
    #expect(TabBarView.pixelGlyph(for: badge) == [".xx.", "x..x", "x..x", ".xx."])
    badge.size = 4
    #expect(TabBarView.pixelGlyph(for: badge) == ["xx", "xx"], "a small one is a block")
    #expect(TabBarView.pixelCross != TabBarView.pixelGlyph(for: badge), "a failure is its own shape")
}

@MainActor
@Test func scheduledJobsAreListedUnderTheTabsDownASideOnly() throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    let view = bar(style: style, size: CGSize(width: 200, height: 500))
    view.jobs = [
        .init(name: "triage", label: "in 23h"),
        .init(name: "sweep", label: "running", mood: .working, progress: 0.5),
        .init(name: "nightly", label: "paused", paused: true),
    ]
    var picked: [String?] = []
    view.onSelectJob = { picked.append($0) }
    let rep = try #require(render(view))
    if let folder = ProcessInfo.processInfo.environment["SCRY_SHOTS"] {
        try rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("sidebar-jobs.png"))
    }

    let lastTab = try #require(view.frame(ofTab: 2))
    let triage = try #require(view.frame(ofJob: "triage"))
    let nightly = try #require(view.frame(ofJob: "nightly"))
    #expect(triage.minY > lastTab.maxY, "under the tabs")
    #expect(nightly.minY > triage.maxY, "in the scheduler's order")
    #expect(view.tabIndex(at: CGPoint(x: triage.midX, y: triage.midY)) == nil)

    // A click on a job's line is the job's, not a tab's.
    var selected: [Int] = []
    view.onSelect = { selected.append($0) }
    let event = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: view.convert(CGPoint(x: triage.midX, y: triage.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1))
    view.mouseDown(with: event)
    #expect(picked == ["triage"])
    #expect(selected.isEmpty)

    // Across the top there is no room: the side panel has them.
    style.position = .top
    style.size = 30
    view.style = style
    #expect(view.frame(ofJob: "triage") == nil)
}

@MainActor
@Test func moreJobsThanTheLimitAreCountedOnTheLastLine() throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    let view = bar(style: style, size: CGSize(width: 200, height: 700))
    view.jobs = (1...9).map { .init(name: "job-\($0)", label: "in 1h") }
    #expect(view.frame(ofJob: "job-5") != nil)
    #expect(view.frame(ofJob: "job-6") == nil)
    #expect(view.frame(ofJob: nil) != nil, "the rest counted")
}

@MainActor
@Test func aSidebarsFootHasWhatsNewHelpAndSettings() throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    let view = bar(style: style, size: CGSize(width: 200, height: 500))
    view.hasChangelog = true
    var hovers: [Bool] = []
    var help = 0
    var settings = 0
    var shown = 0
    view.onHoverChangelog = { hovers.append($0) }
    view.onOpenHelp = { help += 1 }
    view.onOpenSettings = { settings += 1 }
    view.onShowChangelog = { shown += 1 }
    let rep = try #require(render(view))
    if let folder = ProcessInfo.processInfo.environment["SCRY_SHOTS"] {
        try rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("sidebar-footer.png"))
    }

    let footer = try #require(view.layoutFooter())
    let changelog = try #require(footer.changelog)
    let lastTab = try #require(view.frame(ofTab: 2))
    #expect(changelog.minY > lastTab.maxY, "at the foot, under the tabs")
    #expect(footer.settings.maxY <= view.bounds.maxY)
    #expect(footer.help.minX > changelog.maxX)
    #expect(footer.settings.minX >= footer.help.maxX, "the gear at the trailing end")

    // Resting on the present says so, and leaving it says so once.
    view.hover(at: CGPoint(x: changelog.midX, y: changelog.midY))
    view.hover(at: CGPoint(x: changelog.midX + 1, y: changelog.midY))
    view.hover(at: CGPoint(x: footer.settings.midX, y: footer.settings.midY))
    #expect(hovers == [true, false])

    // A question mark alone does not say where it goes; its tooltip does.
    #expect(view.toolTip == nil)
    view.hover(at: CGPoint(x: footer.help.midX, y: footer.help.midY))
    #expect(view.toolTip == "Help on GitHub")
    view.hover(at: nil)
    #expect(view.toolTip == nil)

    func click(_ point: CGPoint) throws {
        view.mouseDown(
            with: try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }
    try click(CGPoint(x: footer.help.midX, y: footer.help.midY))
    #expect(help == 1)
    #expect(settings == 0)
    try click(CGPoint(x: footer.settings.midX, y: footer.settings.midY))
    try click(CGPoint(x: changelog.midX, y: changelog.midY))
    #expect(settings == 1)
    #expect(shown == 1)

    // With no changelog only the buttons are there; across the top, nothing.
    view.hasChangelog = false
    #expect(view.layoutFooter()?.changelog == nil)
    style.position = .top
    style.size = 30
    view.style = style
    #expect(view.layoutFooter() == nil)
}

/// The foot's buttons are symbols, so neither a narrow bar nor the squares
/// beside the tabs' names leave one without room.
@MainActor
@Test(arguments: [100, 160, 220])
func theFootsButtonsNeverOverlap(width: Int) throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = width
    let view = bar(style: style, size: CGSize(width: width, height: 500))
    view.hasChangelog = true
    view.tabs = [
        TabBarView.Tab(
            title: "one", isActive: true,
            agents: Array(repeating: .init(mark: AgentMark(colour: .systemTeal)), count: 4))
    ]
    let footer = try #require(view.layoutFooter())
    let present = try #require(footer.changelog)
    #expect(view.bounds.contains(present))
    #expect(present.size == footer.help.size)
    #expect(present.maxX <= footer.help.minX)
    #expect(footer.help.maxX <= footer.settings.minX)
}

@MainActor
@Test(arguments: [TabBarStyle.Position.left, .top, .bottom])
func thePlusOpensATabAndSelectsNone(_ position: TabBarStyle.Position) throws {
    var style = TabBarStyle()
    style.position = position
    style.size = position == .left ? 200 : 30
    let view = bar(
        style: style, size: position == .left ? CGSize(width: 200, height: 500) : CGSize(width: 600, height: 30))
    view.jobs = [.init(name: "triage", label: "in 1h")]
    view.hasChangelog = true
    var opened = 0
    var selected: [Int] = []
    view.onNewTab = { opened += 1 }
    view.onSelect = { selected.append($0) }
    _ = try #require(render(view))

    let tabs = try (0..<3).map { try #require(view.frame(ofTab: $0)) }
    let plus = try #require(view.layoutNewTab(after: tabs))
    #expect(view.bounds.contains(plus))
    #expect(tabs.allSatisfy { !$0.intersects(plus) })
    if position == .left {
        #expect(plus.minY >= tabs[2].maxY, "where the next tab goes")
        #expect(try #require(view.frame(ofJob: "triage")).minY > plus.maxY, "the jobs below it")
    } else {
        #expect(plus.minX >= tabs[2].maxX, "at the trailing end")
    }

    let centre = CGPoint(x: plus.midX, y: plus.midY)
    view.hover(at: centre)
    #expect(view.hoveringNewTab)
    view.mouseDown(
        with: try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: view.convert(centre, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    #expect(opened == 1)
    #expect(selected.isEmpty)
    #expect(!view.hoveringNewTab)
}

@MainActor
@Test func thePlusNeverLiesOverTheFootOfAFullSidebar() throws {
    var style = TabBarStyle()
    style.position = .left
    style.size = 200
    let view = bar(
        style: style, titles: (1...30).map { "tab \($0)" }, size: CGSize(width: 200, height: 300))
    let tabs = try (0..<30).map { try #require(view.frame(ofTab: $0)) }
    #expect(view.layoutNewTab(after: tabs) == nil)
}

// MARK: - Expanded tabs

@MainActor
private func sidebar(_ tabs: [TabBarView.Tab], height: CGFloat = 400) -> TabBarView {
    var style = TabBarStyle()
    style.position = .left
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 220, height: height)
    view.tabs = tabs
    return view
}

private func details(_ count: Int) -> [TabBarView.Detail] {
    (0..<count).map { .init(.pane, "pane \($0)", trailing: "working · 8s", mood: .working) }
}

@MainActor
private func click(_ view: TabBarView, _ point: CGPoint) throws {
    view.mouseDown(
        with: try #require(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
}

@MainActor
@Test func theChevronExpandsATabWithoutSelectingIt() throws {
    let view = sidebar([
        .init(title: "one", isActive: true, canExpand: true), .init(title: "two", isActive: false, canExpand: true),
    ])
    _ = render(view)
    var expanded: [Int] = []
    var selected: [Int] = []
    var closed: [Int] = []
    view.onToggleExpanded = { expanded.append($0) }
    view.onSelect = { selected.append($0) }
    view.onClose = { closed.append($0) }

    let second = try #require(view.frame(ofTab: 1))
    let chevron = view.expandRect(in: second)
    #expect(!chevron.intersects(view.closeRect(in: second)), "two buttons, side by side")
    try click(view, CGPoint(x: chevron.midX, y: chevron.midY))
    #expect(expanded == [1])
    #expect(selected.isEmpty && closed.isEmpty)

    try click(view, CGPoint(x: second.minX + 60, y: second.midY))
    #expect(selected == [1], "the rest of the tab still selects it")
}

@MainActor
@Test func aTabThatCannotExpandHasNoChevron() throws {
    let view = sidebar([.init(title: "one", isActive: true), .init(title: "two", isActive: false)])
    _ = render(view)
    var expanded = 0
    var selected: [Int] = []
    view.onToggleExpanded = { _ in expanded += 1 }
    view.onSelect = { selected.append($0) }
    let chevron = view.expandRect(in: try #require(view.frame(ofTab: 1)))
    try click(view, CGPoint(x: chevron.midX, y: chevron.midY))
    #expect(expanded == 0)
    #expect(selected == [1])
}

@MainActor
@Test func anExpandedTabGrowsBelowItsNameAndKeepsItsWidth() throws {
    func frames(_ expansion: [TabBarView.Detail]?) throws -> [CGRect] {
        let view = sidebar([
            .init(title: "one", isActive: true, canExpand: true, expansion: expansion),
            .init(title: "two", isActive: false, canExpand: true),
        ])
        _ = render(view)
        return try (0..<2).map { try #require(view.frame(ofTab: $0)) }
    }
    let shut = try frames(nil)
    let two = try frames(details(2))
    let four = try frames(details(4))
    #expect(two[0].height > shut[0].height)
    #expect(four[0].height > two[0].height)
    #expect(two[0].width == shut[0].width)
    #expect(two[1].minY > shut[1].minY, "the next tab moves down")
    #expect(two[1].height == shut[1].height)
}

@MainActor
@Test func expandedTabsStayAboveTheFootOfAShortSidebar() throws {
    // Every tab open, with far more to say than there is room for.
    let view = sidebar(
        (0..<4).map { .init(title: "tab \($0)", isActive: $0 == 3, canExpand: true, expansion: details(12)) },
        height: 320)
    _ = render(view)
    let frames = try (0..<4).map { try #require(view.frame(ofTab: $0)) }
    #expect(frames.allSatisfy { $0.maxY <= view.bounds.maxY })
    #expect(frames[3].height > frames[0].height, "the tab in front is given the room first")
}

@MainActor
@Test func everyExpandedTabSaysWhatItHadNoRoomFor() throws {
    let view = sidebar(
        (0..<5).map { .init(title: "tab \($0)", isActive: $0 == 0, canExpand: true, expansion: details(8)) },
        height: 460)
    let shown = view.shownDetails(in: view.bounds.insetBy(dx: 0, dy: 20))
    #expect(shown[0].count == 8, "the tab in front has room for all of its own")
    for (index, lines) in shown.enumerated().dropFirst() {
        let last = try #require(lines.last, "tab \(index) says nothing")
        #expect(lines.count == 8 || last.kind == .note && last.text.hasSuffix("more"), "tab \(index)")
    }
    #expect(shown.last?.last?.kind == .note, "there is not room for every tab's")
}

@MainActor
@Test func aBarOfNamesCentresEachNameWithItsMark() throws {
    // At the tab's edge, a mark reads as belonging to the tab before it.
    var style = TabBarStyle()
    style.position = .left
    style = style.placed(at: .top)
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 600, height: 30)
    view.fallbackBackground = .black
    view.fallbackForeground = .white
    view.tabs = [
        .init(
            title: "ferry", isActive: false,
            agents: [.init(mark: AgentMark(colour: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), mood: .working)])
    ]
    let image = try #require(render(view))
    let scale = CGFloat(image.pixelsWide) / view.bounds.width
    var red: [Int] = []
    var white: [Int] = []
    for x in 0..<image.pixelsWide {
        let colour = image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB)
        guard let colour, colour.redComponent > 0.3 else { continue }
        if colour.greenComponent < 0.2 { red.append(x) } else { white.append(x) }
    }
    let first = CGFloat(try #require(red.first)) / scale
    let last = try #require(red.last)
    let name = try #require(white.first { $0 > last })
    #expect(CGFloat(name - last) / scale < 16, "and the name starts just after it")
    #expect(first > 200 && first < 300, "the square is beside the name, not at the edge: \(first)")
}

/// A sidebar with one tab, whose one agent stands as given, and nothing on
/// it that moves but the light and the creature.
@MainActor
private func litBar(
    _ mood: PaneAttention.Mood, lit: Bool = true, at time: TimeInterval = 100, still: Bool = false
) -> TabBarView {
    var style = TabBarStyle()
    style.position = .left
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 220, height: 60)
    view.fallbackBackground = .black
    view.fallbackForeground = .white
    view.now = { time }
    view.reducesMotion = { still }
    view.tabs = [
        .init(
            title: "ferry", isActive: false,
            agents: [.init(mark: AgentMark(colour: .systemTeal, emblem: 0), mood: mood)], isLit: lit)
    ]
    return view
}

@MainActor
@Test func aLitTabMovesWhileItsAgentWorksOrWaitsAndIsStillOtherwise() throws {
    func frames(_ mood: PaneAttention.Mood, still: Bool = false) throws -> Bool {
        let a = try #require(render(litBar(mood, at: 100, still: still))?.tiffRepresentation)
        let b = try #require(render(litBar(mood, at: 100.7, still: still))?.tiffRepresentation)
        return a != b
    }
    #expect(try frames(.working))
    #expect(try frames(.waiting))
    for mood in [PaneAttention.Mood.idle, .done, .failed] { #expect(try !frames(mood), "\(mood)") }
    #expect(try !frames(.working, still: true), "nothing moves under reduced motion")
    #expect(try !frames(.waiting, still: true))
}

@MainActor
@Test func aWaitingAgentLightsItsWholeTabAndOneAtRestOnlyItsStart() throws {
    /// How far across the tab the light reaches, in points, just under its
    /// top edge, clear of the words.
    func reach(_ mood: PaneAttention.Mood, lit: Bool = true) throws -> CGFloat {
        let view = litBar(mood, lit: lit, still: true)
        let image = try #require(render(view))
        let frame = try #require(view.frame(ofTab: 0))
        let scale = CGFloat(image.pixelsWide) / view.bounds.width
        let y = Int((frame.minY + 5) * scale)
        let across = (0..<image.pixelsWide).last { x in
            guard let colour = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return max(colour.redComponent, colour.greenComponent, colour.blueComponent) > 0.05
        }
        return CGFloat(across ?? 0) / scale
    }
    let rest = try reach(.idle)
    let working = try reach(.working)
    let waiting = try reach(.waiting)
    #expect(rest > 20 && rest < 120, "\(rest)")
    #expect(working > rest + 30, "\(working)")
    #expect(waiting > working + 30, "\(waiting)")
    #expect(try reach(.waiting, lit: false) == 0)
}

@MainActor
@Test func theBarsTimerRunsOnlyWhileAnAgentWorksOrWaits() {
    let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 220, height: 60), styleMask: [], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    func interval(_ mood: PaneAttention.Mood, still: Bool = false) -> TimeInterval? {
        let view = litBar(mood, still: still)
        window.contentView = view
        defer { window.contentView = nil }
        return view.motionInterval
    }
    #expect(interval(.working) == 0.1)
    #expect(interval(.waiting) == 0.25, "one can wait all night, so it takes fewer frames")
    #expect(interval(.waiting, still: true) == nil)
    for mood in [PaneAttention.Mood.idle, .done, .failed] { #expect(interval(mood) == nil, "\(mood)") }
}

@MainActor
@Test func aTrailGoesUnderTheNameAndMovesNothingAcross() throws {
    var style = TabBarStyle()
    style.position = .left
    let view = bar(style: style, titles: ["ferry", "atlas"], size: CGSize(width: 220, height: 400))
    let before = try (0..<2).map { try #require(view.frame(ofTab: $0)) }
    view.tabs = [
        .init(title: "ferry", isActive: true, trail: [.init(working: 4), .init(working: 1, waiting: 2)]),
        .init(title: "atlas", isActive: false),
    ]
    let after = try (0..<2).map { try #require(view.frame(ofTab: $0)) }
    #expect(after[0].height > before[0].height)
    #expect(after[0].width == before[0].width)
    #expect(after[1].height == before[1].height)

    view.style = style.placed(at: .top)
    view.frame = CGRect(x: 0, y: 0, width: 600, height: 30)
    #expect(try #require(view.frame(ofTab: 0)).height <= 30, "a bar along the top is one line")
}

/// The colour of a lit tab near its leading edge, under its top edge.
@MainActor
private func light(_ mood: PaneAttention.Mood) throws -> NSColor {
    let view = litBar(mood, still: true)
    let image = try #require(render(view))
    let frame = try #require(view.frame(ofTab: 0))
    let scale = CGFloat(image.pixelsWide) / view.bounds.width
    return try #require(
        image.colorAt(x: Int((frame.minX + 60) * scale), y: Int((frame.minY + 5) * scale))?.usingColorSpace(.sRGB))
}

@MainActor
@Test func aLitTabsColourIsItsStatesOnceATurnIsOver() throws {
    // The agent is teal, which has more blue than red; these are the states'.
    let done = try light(.done)
    #expect(done.greenComponent > done.blueComponent * 1.3, "green for a reply: \(done)")
    let waiting = try light(.waiting)
    #expect(waiting.redComponent > waiting.blueComponent * 1.5, "\(waiting)")
    let failed = try light(.failed)
    #expect(failed.redComponent > failed.greenComponent * 1.5, "\(failed)")
}

@MainActor
@Test func acrossTheTopARestingLightStopsBeforeTheCreature() throws {
    var style = TabBarStyle()
    style.position = .left
    style = style.placed(at: .top)
    let view = TabBarView()
    view.style = style
    view.frame = CGRect(x: 0, y: 0, width: 600, height: 30)
    view.fallbackBackground = .black
    view.fallbackForeground = .white
    view.reducesMotion = { true }
    func brightest(_ agents: [TabBarView.Agent], lit: Bool) throws -> [CGFloat] {
        view.tabs = [.init(title: "ferry", isActive: false, agents: agents, isLit: lit)]
        let image = try #require(render(view))
        let frame = try #require(view.frame(ofTab: 0))
        let scale = CGFloat(image.pixelsWide) / view.bounds.width
        // Under the top edge, clear of the creature and the name.
        return (0..<image.pixelsWide).map { x in
            let c = image.colorAt(x: x, y: Int((frame.minY + 2) * scale))?.usingColorSpace(.sRGB)
            return max(c?.redComponent ?? 0, c?.greenComponent ?? 0, c?.blueComponent ?? 0)
        }
    }
    let agent = TabBarView.Agent(mark: AgentMark(colour: .systemTeal, emblem: 0), mood: .idle)
    let row = try brightest([agent], lit: true)
    let scale = CGFloat(row.count) / view.bounds.width
    let end = CGFloat(try #require(row.lastIndex { $0 > 0.04 })) / scale
    #expect(end > 100, "the light is there: \(end)")
    // Where the creature starts, from the same bar unlit.
    let image = try {
        view.tabs = [.init(title: "ferry", isActive: false, agents: [agent])]
        return try #require(render(view))
    }()
    let creature = (0..<image.pixelsWide).first { x in
        (0..<image.pixelsHigh).contains { y in
            (image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)?.blueComponent ?? 0) > 0.3
        }
    }
    #expect(end < CGFloat(try #require(creature)) / scale, "\(end)")
}
