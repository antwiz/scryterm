import AppKit
import Foundation
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

@Test func aPathUnderHomeStartsAtTilde() {
    let segments = DirectoryPath.segments(of: "/Users/me/Projects/scry", home: "/Users/me")
    #expect(segments.map(\.title) == ["~", "Projects", "scry"])
    #expect(segments.map(\.path) == ["/Users/me", "/Users/me/Projects", "/Users/me/Projects/scry"])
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

// MARK: - Split buttons

@MainActor
private func inWindow(_ container: PaneContainerView) -> NSWindow {
    let window = NSWindow(
        contentRect: container.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = container
    container.layoutSubtreeIfNeeded()
    return window
}

/// Presses and lets go where `button` is on screen, through whatever view
/// is there to take it.
@MainActor
private func click(_ button: SplitButton, in window: NSWindow, releasingAt offset: CGFloat = 0) throws {
    let content = try #require(window.contentView)
    let centre = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
    let superview = try #require(content.superview)
    let target = try #require(content.hitTest(superview.convert(centre, from: nil)))
    #expect(target === button, "nothing lies over the button")
    for (type, dy) in [(NSEvent.EventType.leftMouseDown, CGFloat(0)), (.leftMouseUp, offset)] {
        let event = try #require(
            NSEvent.mouseEvent(
                with: type, location: CGPoint(x: centre.x, y: centre.y + dy), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { target.mouseDown(with: event) } else { target.mouseUp(with: event) }
    }
}

@MainActor
@Test func aSplitButtonSplitsThePaneItIsOn() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.directoryBar = .top
    let window = inWindow(container)
    container.splitFocused(axis: .horizontal)
    let left = try #require(container.tree.leaves.first.flatMap { container.view(for: $0) })
    let right = try #require(container.focusedView)
    #expect(left !== right, "the new pane has focus")
    let whole = left.frame

    var splits = 0
    container.onSplit = { splits += 1 }
    let bar = try #require(
        container.visibleDirectoryBars.compactMap { $0 as? DirectoryBarView }.min { $0.frame.minX < $1.frame.minX })
    try click(bar.splitButtons[1], in: window)

    #expect(container.paneCount == 3)
    #expect(splits == 1, "the window hears of it")
    let made = try #require(container.focusedView)
    #expect(made !== left && made !== right)
    #expect(made.frame.minX == left.frame.minX && made.frame.minY > left.frame.maxY, "under the pane clicked")
    #expect(left.frame.height < whole.height && right.frame.minX > left.frame.maxX)

    try click(bar.splitButtons[0], in: window)
    #expect(container.paneCount == 4)
    let beside = try #require(container.focusedView)
    #expect(beside.frame.minY == left.frame.minY && beside.frame.minX > left.frame.maxX, "beside it")
}

@MainActor
@Test func lettingGoOffASplitButtonSplitsNothing() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.directoryBar = .top
    let window = inWindow(container)
    let bar = try #require(container.visibleDirectoryBars.first as? DirectoryBarView)
    try click(bar.splitButtons[0], in: window, releasingAt: -60)
    #expect(container.paneCount == 1)
}

@MainActor
@Test func splitButtonsHaveNamesAndAPressForVoiceOver() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.directoryBar = .top
    let bar = try #require(container.visibleDirectoryBars.first as? DirectoryBarView)
    #expect(bar.splitButtons.map { $0.accessibilityLabel() } == ["Split Right", "Split Down"])
    #expect(bar.splitButtons.allSatisfy { $0.accessibilityRole() == .button })
    #expect(bar.splitButtons[0].accessibilityPerformPress())
    #expect(container.paneCount == 2)
}

@MainActor
@Test func aNarrowBarKeepsItsRoomForThePath() throws {
    let bar = DirectoryBarView(frame: CGRect(x: 0, y: 0, width: 400, height: DirectoryBarView.height))
    #expect(bar.splitButtons.allSatisfy { !$0.isHidden && bar.bounds.contains($0.frame) })
    bar.setFrameSize(NSSize(width: DirectoryBarView.leastWidthForButtons - 1, height: DirectoryBarView.height))
    #expect(bar.splitButtons.allSatisfy { $0.isHidden })
}

/// Buttons, a branch, a worktree and other agents' squares all want the
/// bar's right end; in a narrow pane they used to be drawn over the folder.
@MainActor
@Test(arguments: [false, true]) func nothingInABarIsDrawnOverTheFolder(crowded: Bool) throws {
    let bar = DirectoryBarView(frame: CGRect(x: 0, y: 0, width: 600, height: DirectoryBarView.height))
    let overlap = DirectoryBarView.OverlapMark(
        agents: [AgentMark(colour: .systemOrange, emblem: 0)], files: 2, warn: .systemOrange, words: "")
    bar.show(
        path: "/srv/projects/ferry", branch: "main", theme: nil, focused: true, ci: .done,
        worktree: crowded ? "rate-limits" : nil, overlap: crowded ? overlap : nil)

    var widthsWithoutBranch: [CGFloat] = []
    for width in stride(from: CGFloat(100), through: 600, by: 1) {
        bar.setFrameSize(NSSize(width: width, height: DirectoryBarView.height))
        let image = try #require(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
        bar.cacheDisplay(in: bar.bounds, to: image)

        // In a sliver of a pane the warning about a shared file is all
        // that fits; anywhere else the folder is there.
        guard let folder = bar.hitAreas.last else {
            #expect(crowded && width < 180, "no folder at \(width)")
            continue
        }
        #expect(folder.segment.title == "ferry")
        // A hit area reaches 5 points past the text on each side.
        let end = folder.rect.maxX - 5
        #expect(end <= bar.bounds.maxX)
        #expect(folder.rect.width - 10 >= 8, "no width is no limit, and the name runs on at \(width)")
        if let branch = bar.branchRect {
            #expect(end < branch.minX, "the folder runs into the branch at \(width)")
        } else {
            widthsWithoutBranch.append(width)
        }
        for button in bar.splitButtons where !button.isHidden {
            #expect(end < button.frame.minX, "the folder runs into a button at \(width)")
            #expect((bar.branchRect?.maxX ?? 0) < button.frame.minX)
        }
    }
    #expect(!widthsWithoutBranch.isEmpty, "the branch is what goes")
    #expect(bar.branchRect != nil, "and is there when there is room")
}
