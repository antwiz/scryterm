import TTYRender
import TTYTheme
import Testing

@testable import TTYApp

@Test func theSurfaceReachesTheRenderer() throws {
    let theme = try stylesheet(
        """
        terminal { texture: paper; texture-strength: 0.5; vignette: 0.25; vignette-color: #402010; }
        """)
    let surface = ThemeBridge.rendererOptions(for: theme).surface
    #expect(surface.texture == .paper)
    #expect(surface.strength == 0.5)
    #expect(surface.vignette == 0.25)
    #expect(surface.vignetteColor == SIMD4(0x40, 0x20, 0x10, 255))
}

@Test func noSurfaceMeansAnInactiveOne() throws {
    #expect(!ThemeBridge.rendererOptions(for: try stylesheet("")).surface.isActive)
}
