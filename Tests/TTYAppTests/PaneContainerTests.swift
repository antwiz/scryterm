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
@Test func aNewContainerHasOneFocusedPane() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    #expect(container.paneCount == 1)
    #expect(container.focusedView != nil)
    #expect(container.tree.contains(container.focused))
}

@MainActor
@Test func splittingAddsAPaneAndFocusesIt() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    let original = container.focused
    #expect(container.splitFocused(axis: .horizontal))
    #expect(container.paneCount == 2)
    // Focus follows the new pane: you split because you want to type in the
    // new one.
    #expect(container.focused != original)
    #expect(container.view(for: original) != nil, "the original pane survives")
}

@MainActor
@Test func panesGetDisjointFramesThatFillTheContainer() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    container.splitFocused(axis: .horizontal)
    container.splitFocused(axis: .vertical)
    container.layoutSubtreeIfNeeded()

    let frames = container.tree.leaves.compactMap { container.view(for: $0)?.frame }
    #expect(frames.count == 3)
    for (index, frame) in frames.enumerated() {
        #expect(frame.width > 0 && frame.height > 0)
        for other in frames[(index + 1)...] {
            #expect(!frame.intersects(other), "panes should not overlap")
        }
    }
    // Everything but the dividers between them.
    #expect(frames.reduce(CGRect.null) { $0.union($1) } == container.bounds)
    let covered = frames.reduce(0) { $0 + $1.width * $1.height }
    #expect(covered > container.bounds.width * container.bounds.height * 0.97)
}

@MainActor
@Test func closingCollapsesTheSplit() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    let first = container.focused
    container.splitFocused(axis: .horizontal)
    let second = container.focused
    #expect(container.paneCount == 2)

    container.close(second)
    #expect(container.paneCount == 1)
    #expect(container.view(for: second) == nil, "the closed pane's view is gone")
    #expect(container.focused == first, "focus falls back to what is left")
}

@MainActor
@Test func closingTheLastPaneReportsEmpty() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    var emptied = false
    container.onEmpty = { emptied = true }
    container.closeFocused()
    // There is no empty tree, so the window is what goes away.
    #expect(emptied)
}

@MainActor
@Test func aProgramExitingClosesItsPane() async throws {
    let container = try makeContainer()
    defer { teardown(container) }

    // The new pane runs a command that ends on its own.
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let size = PtySize(
        columns: 30, rows: 6,
        cellWidthPx: glyphs.glyphs.metrics.cellWidth,
        cellHeightPx: glyphs.glyphs.metrics.cellHeight)
    let shortLived = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "exit 0"]),
        size: size
    )
    let view = try TerminalView(
        session: shortLived, glyphs: glyphs, options: TerminalRenderer.Options()
    )

    // Splice it in the way splitFocused would, then let it exit.
    let container2 = PaneContainerView(first: view) { _ in
        try TerminalView(
            session: try TerminalSession(
                .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", "sleep 30"]),
                size: size
            ),
            glyphs: glyphs, options: TerminalRenderer.Options()
        )
    }
    var emptied = false
    container2.onEmpty = { emptied = true }

    let deadline = Date().addingTimeInterval(5)
    while !emptied, Date() < deadline {
        try? await Task.sleep(for: .milliseconds(30))
    }
    #expect(emptied, "a program ending should take its pane with it")
}

@MainActor
@Test func focusMovesBetweenPanes() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    let left = container.focused
    container.splitFocused(axis: .horizontal)
    let right = container.focused
    container.layoutSubtreeIfNeeded()

    #expect(container.moveFocus(.left))
    #expect(container.focused == left)
    #expect(container.moveFocus(.right))
    #expect(container.focused == right)
    // And it stops at the edge rather than wrapping.
    #expect(!container.moveFocus(.right))
}

@MainActor
@Test func cyclingWrapsThroughEveryPane() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    container.splitFocused(axis: .horizontal)
    container.splitFocused(axis: .horizontal)
    #expect(container.paneCount == 3)

    let start = container.focused
    var seen: Set<PaneContainerView.PaneID> = [start]
    for _ in 0..<2 {
        container.cycleFocus()
        seen.insert(container.focused)
    }
    #expect(seen.count == 3, "cycling should reach every pane")

    container.cycleFocus()
    #expect(container.focused == start, "and then wrap")
}

@MainActor
@Test func unfocusedPanesDimByTheThemesAmount() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    container.apply(try stylesheet("pane { opacity: 0.6; } pane:focused { opacity: 1; }"))

    let first = container.focused
    container.splitFocused(axis: .horizontal)

    let focused = try #require(container.focusedView)
    let other = try #require(container.view(for: first))
    #expect(focused.alphaValue == 1)
    #expect(abs(other.alphaValue - 0.6) < 0.001)
}

@MainActor
@Test func aThemeReachesPanesOpenedAfterIt() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    container.apply(try stylesheet("terminal { padding: 19; }"))

    container.splitFocused(axis: .horizontal)
    let fresh = try #require(container.focusedView)
    #expect(fresh.renderer.options.padding == 19, "a new pane should inherit the theme")
}

@MainActor
@Test func resizingThroughTheContainerMovesPanes() throws {
    let container = try makeContainer()
    defer { teardown(container) }

    let first = container.focused
    container.splitFocused(axis: .horizontal)
    container.layoutSubtreeIfNeeded()

    let before = try #require(container.view(for: first)?.frame.width)
    container.tree = container.tree.resizing(splitAt: 0, to: 0.8)
    container.layoutSubtreeIfNeeded()
    let after = try #require(container.view(for: first)?.frame.width)
    #expect(after > before)
}

@MainActor
@Test func theFocusedPaneTakesItsOwnOpacity() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(
        try stylesheet(
            """
            pane { opacity: 0.5; }
            pane:focused { opacity: 0.9; }
            """))

    let first = container.focused
    container.splitFocused(axis: .horizontal)

    let focused = try #require(container.focusedView)
    let other = try #require(container.view(for: first))
    #expect(abs(focused.alphaValue - 0.9) < 0.001)
    #expect(abs(other.alphaValue - 0.5) < 0.001)
}

@MainActor
@Test func aFocusRingFollowsFocusOnceThereIsMoreThanOnePane() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet("pane:focused { border-color: #ff2a6d; }"))

    // One pane: nothing to tell apart, so no ring around the window.
    #expect(container.visibleFocusRing == nil)

    let first = container.focused
    container.splitFocused(axis: .horizontal)
    let ring = try #require(container.visibleFocusRing)
    #expect(ring.frame == container.focusedView?.frame)
    // Topmost, or the pane that the split just added would cover it.
    #expect(container.subviews.last === ring)

    container.focus(first)
    #expect(ring.frame == container.view(for: first)?.frame)

    container.closeFocused()
    #expect(container.visibleFocusRing == nil)
}

@MainActor
@Test func aFocusRingDoesNotTakeClicks() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet("pane:focused { border-color: #ff2a6d; }"))
    container.splitFocused(axis: .horizontal)

    let focused = try #require(container.focusedView)
    let hit = container.hitTest(NSPoint(x: focused.frame.midX, y: focused.frame.midY))
    #expect(hit.map { $0 === focused || $0.isDescendant(of: focused) } == true)
}

@MainActor
@Test func withoutABorderColourThereIsNoRing() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet("pane { opacity: 0.7; }"))
    container.splitFocused(axis: .horizontal)
    #expect(container.visibleFocusRing == nil)
}

// MARK: - Shared glyphs

@MainActor
private func atlases(_ container: PaneContainerView) -> [GlyphAtlas] {
    container.tree.leaves.compactMap { container.view(for: $0)?.renderer.atlas }
}

@MainActor
@Test func panesWithOneTypographyShareOneAtlas() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet(#"terminal { font-family: "Menlo"; font-size: 15; }"#))
    container.splitFocused(axis: .horizontal)
    container.splitFocused(axis: .vertical)

    let all = atlases(container)
    #expect(all.count == 3)
    #expect(all.allSatisfy { $0 === all[0] }, "every pane draws the same glyphs")
}

@MainActor
@Test func aThemeThatKeepsTheTypographyKeepsTheAtlas() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet(#"terminal { font-family: "Menlo"; font-size: 15; }"#))
    let before = try #require(container.focusedView?.renderer.atlas)

    // Colours, padding and effects decide nothing about a glyph's pixels.
    container.apply(
        try stylesheet(
            #"""
            terminal { font-family: "Menlo"; font-size: 15; background: #102030; padding: 20; }
            """#))
    #expect(container.focusedView?.renderer.atlas === before)
}

@MainActor
@Test func aNewTypographyMovesEveryPaneAndReleasesTheOldAtlas() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet(#"terminal { font-family: "Menlo"; font-size: 15; }"#))
    container.splitFocused(axis: .horizontal)

    weak let old = atlases(container).first
    #expect(old != nil)

    container.apply(try stylesheet(#"terminal { font-family: "Menlo"; font-size: 17; }"#))
    let all = atlases(container)
    #expect(all.count == 2)
    #expect(all.allSatisfy { $0 === all[0] })
    #expect(all[0] !== old)
    // Nothing draws with it any more, so it is not kept around.
    #expect(old == nil)
}

// MARK: - Attention

@MainActor
@Test func anAlertInAPaneYouAreNotInRingsIt() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    let quiet = try #require(container.view(for: first))

    #expect(container.attentionRing(for: first) == nil)
    quiet.receive([.bell], visible: false)
    let ring = try #require(container.attentionRing(for: first))
    #expect(ring.frame == quiet.frame)
    #expect(container.attentionLevel == .alert)
    #expect(container.attentionSummary == "Bell")
    // Over every pane, one split off later included.
    container.splitFocused(axis: .vertical)
    let height = try #require(container.subviews.firstIndex(of: ring))
    let panes = container.subviews.indices.filter { container.subviews[$0] is TerminalView }
    #expect(panes.count == 3)
    #expect(panes.allSatisfy { $0 < height })
}

@MainActor
@Test func theFocusedPaneNeverGetsAnAttentionRing() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.splitFocused(axis: .horizontal)
    let focused = try #require(container.focusedView)
    focused.receive([.bell], visible: false)
    #expect(container.attentionRing(for: container.focused) == nil)
}

@MainActor
@Test func lookingAtAPaneTakesItsRingAway() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    let quiet = try #require(container.view(for: first))
    quiet.receive([.notification(title: "", body: "done")], visible: false)
    #expect(container.attentionRing(for: first) != nil)

    container.focus(first)
    #expect(container.attentionRing(for: first) == nil, "focus alone removes the ring")
    quiet.markAttentionSeen()
    #expect(container.attentionLevel == .none)
}

@MainActor
@Test func theLatestAlertIsTheMostRecentOne() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    let second = container.focused
    container.splitFocused(axis: .vertical)

    try #require(container.view(for: first)).receive([.bell], visible: false)
    try #require(container.view(for: second))
        .receive([.notification(title: "build", body: "failed")], visible: false)
    #expect(container.latestAlert?.pane == second)
    #expect(container.attentionSummary == "build: failed")
}

@MainActor
@Test func aThemeColoursTheAttentionRing() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet("pane:attention { border-color: #00ff00; }"))
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    try #require(container.view(for: first)).receive([.bell], visible: false)
    let ring = try #require(container.attentionRing(for: first) as? FocusRingView)
    let color = try #require(ring.color.usingColorSpace(.sRGB))
    #expect(color.greenComponent > 0.9 && color.redComponent < 0.1)
}

@MainActor
@Test func progressReachesTheContainer() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    try #require(container.focusedView).receive([.progress(.value(30))], visible: true)
    #expect(container.attentionProgress == .fraction(0.3))
}

@MainActor
@Test func ringWidthsComeFromTheTheme() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(
        try stylesheet(
            """
            pane:focused { border-color: #ffffff; border-width: 3; }
            pane:attention { border-width: 5; }
            """))
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    try #require(container.view(for: first)).receive([.bell], visible: false)
    let attention = try #require(container.attentionRing(for: first) as? FocusRingView)
    #expect(attention.lineWidth == 5)
    let focus = try #require(container.visibleFocusRing as? FocusRingView)
    #expect(focus.lineWidth == 3)
}

@MainActor
@Test func aZeroWidthTurnsTheAttentionRingOff() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(try stylesheet("pane:attention { border-width: 0; }"))
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    try #require(container.view(for: first)).receive([.bell], visible: false)
    #expect(container.attentionRing(for: first) == nil)
    #expect(container.attentionLevel == .alert, "the pane still needs you; only the ring is gone")
}

@MainActor
@Test func aNewThemeRestylesARingAlreadyOnScreen() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    let first = container.focused
    container.splitFocused(axis: .horizontal)
    try #require(container.view(for: first)).receive([.bell], visible: false)
    container.apply(try stylesheet("pane:attention { border-color: #00ff00; border-width: 4; }"))
    let ring = try #require(container.attentionRing(for: first) as? FocusRingView)
    #expect(ring.lineWidth == 4)
    let color = try #require(ring.color.usingColorSpace(.sRGB))
    #expect(color.greenComponent > 0.9)
}

// MARK: - Particles

@MainActor
@Test func aBellBurstsWhenTheThemeHasBellParticles() throws {
    let container = try makeContainer()
    defer { teardown(container) }
    let view = try #require(container.focusedView)
    view.receive([.bell], visible: true)
    #expect(view.renderer.liveParticles == 0, "no theme particles, no burst")

    container.apply(try stylesheet("particles.bell { count: 12; lifetime: 2; }"))
    let themed = try #require(container.focusedView)
    // No frame has been drawn -- there is no window -- and the burst must
    // still find the cursor: a hidden tab's panes draw nothing either.
    themed.receive([.bell], visible: true)
    #expect(themed.renderer.liveParticles == 12)
    #expect(themed.renderer.particlesAnimating)
}

@Test func theBridgeCarriesParticlesToTheRenderer() throws {
    let theme = try stylesheet("particles.typing { count: 3; color: #ff0000; shape: dot; }")
    let emitter = try #require(ThemeBridge.rendererOptions(for: theme).particles[.typing])
    #expect(emitter.count == 3)
    #expect(emitter.colors == [SIMD4(255, 0, 0, 255)])
    #expect(emitter.shape == .dot)
}

@MainActor
@Test func aPanesSpriteFollowsItWhenTheContainerResizes() throws {
    // A sprite covers its pane; one left at the old size put a corner
    // sprite past the edge of a pane a tab bar had narrowed.
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try "colors\n  k #ff0000\nanimation idle\n  k\n"
        .write(to: folder.appendingPathComponent("s.sprite"), atomically: true, encoding: .utf8)
    try #"sprite.pane { source: "s.sprite"; animation: idle; }"#
        .write(to: folder.appendingPathComponent("t.css"), atomically: true, encoding: .utf8)
    let theme = ResolvedTheme(try Cascade.load(contentsOf: folder.appendingPathComponent("t.css").path))

    let container = try makeContainer()
    defer { teardown(container) }
    container.apply(theme)
    container.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
    let sprite = try #require(container.firstSprite)
    #expect(sprite.frame == container.focusedView?.frame)
    #expect(sprite.frame.width == 500)
}
