import AppKit
import Foundation
import Testing
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
@testable import TTYApp

@MainActor
private func makeHost(script: String = "sleep 30") throws -> TabbedPaneHost {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let size = PtySize(
        columns: 30, rows: 6,
        cellWidthPx: fonts.metrics.cellWidth,
        cellHeightPx: fonts.metrics.cellHeight
    )

    func terminal() throws -> TerminalView {
        let session = try TerminalSession(
            .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script]),
            size: size
        )
        return try TerminalView(
            session: session, glyphs: fonts, fonts: fonts,
            pointSize: 13, options: TerminalRenderer.Options()
        )
    }

    func panes() throws -> PaneContainerView {
        PaneContainerView(first: try terminal()) { _ in try terminal() }
    }

    let host = TabbedPaneHost(first: try panes(), makeTab: panes)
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

    host.closeTab(at: 1)
    #expect(host.tabCount == 2)
    #expect(host.activePanes != nil, "something is still active")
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

    host.selectNext()
    let second = host.activePanes
    host.selectNext()
    host.selectNext()
    #expect(host.activePanes !== second)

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

    host.apply(Theme(name: "Plain").resolved())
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
        (Theme.Chrome.TabBar.Position.top, "top"),
        (.bottom, "bottom"),
        (.left, "left"),
    ] {
        var theme = Theme(name: "Bar")
        theme.chrome.tabs.position = position
        theme.chrome.tabs.size = 40
        host.apply(theme.resolved())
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

@MainActor
@Test func aHiddenBarGivesTheWholeWindowToTheContent() throws {
    let host = try makeHost()
    defer { teardown(host) }
    host.newTab()

    var theme = Theme(name: "None")
    theme.chrome.tabs.position = .hidden
    host.apply(theme.resolved())
    host.layoutSubtreeIfNeeded()

    #expect(host.activePanes?.frame == host.bounds)
}

@MainActor
@Test func aThemeReachesTabsOpenedAfterIt() throws {
    let host = try makeHost()
    defer { teardown(host) }

    var theme = Theme(name: "Later")
    theme.chrome.padding = 17
    host.apply(theme.resolved())

    host.newTab()
    let fresh = try #require(host.activePanes?.focusedView)
    #expect(fresh.renderer.options.padding == 17)
}
