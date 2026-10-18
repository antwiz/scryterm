import AppKit
import TTYRender
import TTYTheme

/// Glyphs for one typography at one scale, with the atlas and pipelines built
/// from them, shared by every pane that draws with them.
///
/// Every pane in a window draws the same glyphs, and an atlas is 8 MiB, so a
/// pane of its own cost a split 8 MiB of copies and a shader compile. Entries
/// are held weakly: when no pane uses a typography any more -- the theme
/// changed, the window closed -- its atlas goes with it.
@MainActor
public final class SharedGlyphs {
    /// What decides a glyph's pixels. Colours, padding and effects do not, so
    /// a theme change that touches only those keeps the atlas.
    public struct Typography: Hashable, Sendable {
        public var family: String?
        public var size: Double
        public var pixel: PixelMode

        public init(family: String?, size: Double, pixel: PixelMode = .off) {
            self.family = family
            self.size = size
            self.pixel = pixel
        }

        public init(_ theme: ResolvedTheme) {
            self.init(family: theme.fontFamily, size: theme.fontSize, pixel: theme.pixel)
        }
    }

    public let typography: Typography
    /// The scale glyphs were rasterized at: the display's for outlines, 1 for
    /// pixel modes, which magnify afterwards.
    public let scale: CGFloat
    public let glyphs: any GlyphProvider
    /// The CoreText stack behind ``glyphs``, which for a pixel mode is not the
    /// provider itself.
    public let fonts: FontStack
    public let resources: RenderResources

    private init(
        typography: Typography,
        scale: CGFloat,
        glyphs: any GlyphProvider,
        fonts: FontStack,
        resources: RenderResources
    ) {
        self.typography = typography
        self.scale = scale
        self.glyphs = glyphs
        self.fonts = fonts
        self.resources = resources
    }

    private struct Key: Hashable {
        let typography: Typography
        let scale: CGFloat
    }

    private struct Weak {
        weak var value: SharedGlyphs?
    }

    private static var live: [Key: Weak] = [:]

    /// The glyphs for `typography` on a display of `displayScale`, built only
    /// if no pane is using them already.
    public static func lookUp(
        _ typography: Typography, displayScale: CGFloat
    ) throws -> SharedGlyphs {
        let scale = ThemeBridge.rasterScale(for: typography.pixel, displayScale: displayScale)
        let key = Key(typography: typography, scale: scale)
        live = live.filter { $0.value.value != nil }
        if let existing = live[key]?.value { return existing }

        let built = try ThemeBridge.glyphProvider(
            family: typography.family, size: typography.size, pixel: typography.pixel,
            displayScale: displayScale
        )
        let shared = SharedGlyphs(
            typography: typography,
            scale: built.scale,
            glyphs: built.glyphs,
            fonts: built.fonts,
            resources: try RenderResources(glyphs: built.glyphs)
        )
        live[key] = Weak(value: shared)
        return shared
    }

    public static func lookUp(
        for theme: ResolvedTheme, displayScale: CGFloat
    ) throws -> SharedGlyphs {
        try lookUp(Typography(theme), displayScale: displayScale)
    }

    /// Typographies some pane still uses. For tests: a count that only grows
    /// is an atlas leak.
    static var liveCount: Int {
        live.values.filter { $0.value != nil }.count
    }
}
