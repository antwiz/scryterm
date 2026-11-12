import TTYTheme
import Testing

@testable import TTYApp

private func theme(size: Double) -> ResolvedTheme {
    var theme = ResolvedTheme.defaults
    theme.fontSize = size
    return theme
}

@Test func zoomIsAStepOverTheThemesOwnSize() {
    var zoom = FontZoom()
    zoom.bigger(than: theme(size: 13))
    zoom.bigger(than: theme(size: 13))
    #expect(zoom.applied(to: theme(size: 13)).fontSize == 15)
    // Relative, so a theme with another size keeps the same two steps.
    #expect(zoom.applied(to: theme(size: 20)).fontSize == 22)
}

@Test func anUnzoomedThemeIsLeftAlone() {
    let zoom = FontZoom()
    #expect(zoom.applied(to: theme(size: 13)) == theme(size: 13))
}

@Test func stepsPastTheSmallestSizeAreNotCounted() {
    // Otherwise five presses below the floor would take five presses back.
    var zoom = FontZoom()
    for _ in 0..<10 { zoom.smaller(than: theme(size: 8)) }
    #expect(zoom.applied(to: theme(size: 8)).fontSize == 6)
    zoom.bigger(than: theme(size: 8))
    #expect(zoom.applied(to: theme(size: 8)).fontSize == 7)
}

@Test func resetGoesBackToTheThemesSize() {
    var zoom = FontZoom()
    zoom.bigger(than: theme(size: 13))
    zoom.reset()
    #expect(!zoom.isZoomed)
    #expect(zoom.applied(to: theme(size: 13)).fontSize == 13)
}
