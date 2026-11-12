import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

@Test func aPathUnderHomeStartsAtTilde() {
    let segments = DirectoryPath.segments(of: "/Users/me/Projects/spritty", home: "/Users/me")
    #expect(segments.map(\.title) == ["~", "Projects", "spritty"])
    #expect(segments.map(\.path) == ["/Users/me", "/Users/me/Projects", "/Users/me/Projects/spritty"])
}

@Test func aPathOutsideHomeStartsAtTheRoot() {
    let segments = DirectoryPath.segments(of: "/usr/local/bin/", home: "/Users/me")
    #expect(segments.map(\.title) == ["/", "usr", "local", "bin"])
    #expect(segments.last?.path == "/usr/local/bin")
    // A neighbour of home whose name starts the same is not under it.
    #expect(DirectoryPath.segments(of: "/Users/meg", home: "/Users/me").first?.title == "/")
}

@Test func folderNamesAreCleanedBeforeTheyAreShown() {
    // OSC 7 is program text: a direction override would make a name read
    // as something else.
    let segments = DirectoryPath.segments(of: "/tmp/\u{202E}gnp.exe", home: "/Users/me")
    #expect(segments.last?.title == "gnp.exe")
    #expect(segments.last?.path == "/tmp/\u{202E}gnp.exe", "the Finder still gets the real folder")
}

@Test func theFrontOfAPathFoldsAwayFirst() {
    let widths: [CGFloat] = [10, 50, 50, 30]
    #expect(DirectoryPath.folded(widths: widths, separator: 10, ellipsis: 8, fitting: 200) == 0)
    // From the third: 50 + 30 + a separator, plus the ellipsis and its own.
    #expect(DirectoryPath.folded(widths: widths, separator: 10, ellipsis: 8, fitting: 108) == 2)
    #expect(DirectoryPath.folded(widths: widths, separator: 10, ellipsis: 8, fitting: 100) == 3)
    #expect(
        DirectoryPath.folded(widths: widths, separator: 10, ellipsis: 8, fitting: 5) == 3,
        "the last folder always stays")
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
@Test func aDirectoryBarTakesItsRoomFromThePane() throws {
    let container = try makeContainer()
    defer { for leaf in container.tree.leaves { container.view(for: leaf)?.session.terminate() } }
    container.splitFocused(axis: .horizontal)
    container.layoutSubtreeIfNeeded()
    let before = container.tree.leaves.compactMap { container.view(for: $0)?.frame }

    container.directoryBar = .top
    let bars = container.visibleDirectoryBars.sorted { $0.frame.minX < $1.frame.minX }
    #expect(bars.count == 2, "one bar per pane")
    for (leaf, (old, bar)) in zip(container.tree.leaves, zip(before, bars)) {
        let pane = try #require(container.view(for: leaf)).frame
        #expect(pane.height == old.height - DirectoryBarView.height, "the grid loses the bar's height")
        #expect(bar.frame.maxY == pane.minY && bar.frame.width == pane.width, "the bar sits on the pane")
        #expect(!bar.frame.intersects(pane), "and covers none of it")
    }

    container.directoryBar = .bottom
    for leaf in container.tree.leaves {
        let pane = try #require(container.view(for: leaf)).frame
        #expect(container.visibleDirectoryBars.contains { $0.frame.minY == pane.maxY })
    }

    container.directoryBar = .off
    #expect(container.visibleDirectoryBars.isEmpty)
    #expect(container.tree.leaves.compactMap { container.view(for: $0)?.frame } == before)
}

@MainActor
@Test func aDirectoryBarShowsWhereItsPaneIs() throws {
    let container = try makeContainer()
    defer { for leaf in container.tree.leaves { container.view(for: leaf)?.session.terminate() } }
    container.directoryBar = .top
    let bar = try #require(container.visibleDirectoryBars.first as? DirectoryBarView)
    let expected = try #require(container.focusedView?.currentDirectory)
    #expect(bar.path == expected)

    // A pane split later gets a bar of its own, already filled in.
    container.splitFocused(axis: .vertical)
    container.layoutSubtreeIfNeeded()
    let bars = container.visibleDirectoryBars.compactMap { $0 as? DirectoryBarView }
    #expect(bars.count == 2 && bars.allSatisfy { $0.path != nil })
}
