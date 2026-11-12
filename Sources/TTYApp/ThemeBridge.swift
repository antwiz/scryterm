import AppKit
import GhosttyVt
import TTYRender
import TTYSession
import TTYTheme
import TTYVT
import simd

/// Carries a resolved theme across into the things it configures.
///
/// The theme document knows nothing about Metal, CoreText or AppKit, and the
/// renderer knows nothing about themes. This is the one place that does both,
/// which is what keeps a theme parseable by a settings UI or a linter that has
/// no graphics stack at all.
public enum ThemeBridge {
    /// Builds the glyph provider a theme asks for.
    public static func glyphProvider(
        for theme: ResolvedTheme,
        displayScale: CGFloat
    ) throws -> (glyphs: any GlyphProvider, fonts: FontStack, scale: CGFloat) {
        try glyphProvider(
            family: theme.fontFamily, size: theme.fontSize, pixel: theme.pixel,
            displayScale: displayScale
        )
    }

    /// Builds the glyph provider for one typography.
    public static func glyphProvider(
        family: String?,
        size: Double,
        pixel: PixelMode,
        displayScale: CGFloat
    ) throws -> (glyphs: any GlyphProvider, fonts: FontStack, scale: CGFloat) {
        let fontScale = rasterScale(for: pixel, displayScale: displayScale)
        let fonts = FontStack(
            families: family.map { [$0] } ?? FontStack.defaultFamilies,
            pointSize: size,
            scale: fontScale
        )

        switch pixel {
        case .off:
            return (fonts, fonts, fontScale)
        case .threshold(let value, _):
            return (PixelizedFont(source: fonts, threshold: value), fonts, fontScale)
        case .bitmap(let path, _):
            return (try BitmapFont(bdf: path), fonts, fontScale)
        }
    }

    /// The scale glyphs are rasterized at. Pixel modes rasterize at 1x on
    /// purpose and are magnified afterwards, so they must not pre-scale for
    /// Retina -- which also means they look the same on every display.
    public static func rasterScale(for pixel: PixelMode, displayScale: CGFloat) -> CGFloat {
        if case .off = pixel { return displayScale }
        return 1
    }

    /// Renderer options for a theme.
    public static func rendererOptions(for theme: ResolvedTheme) -> TerminalRenderer.Options {
        var options = TerminalRenderer.Options()
        options.padding = theme.padding
        options.pixelScale = theme.pixel.scale
        options.minimumContrast = theme.minimumContrast
        options.effectsEnabled = theme.effectsEnabled
        options.glowStrength = Float(theme.recencyStrength)
        options.glowDecay = Float(theme.recencyDecay)
        options.roleStyles = roleStyles(for: theme)
        // The terminal has no slot for these, so unlike the palette they are
        // the renderer's to apply.
        options.selectionBackground = theme.selectionBackground.map(simd)
        options.selectionForeground = theme.selectionForeground.map(simd)
        options.cursorText = theme.cursorText.map(simd)
        options.searchMatch = .init(
            background: simd(theme.search.matchBackground), foreground: simd(theme.search.matchForeground)
        )
        options.searchSelected = .init(
            background: simd(theme.search.selectedBackground), foreground: simd(theme.search.selectedForeground)
        )

        options.surface.texture =
            switch theme.surface.texture {
            case .none: .none
            case .paper: .paper
            }
        options.surface.strength = Float(theme.surface.strength)
        options.surface.vignette = Float(theme.surface.vignette)
        options.surface.vignetteColor =
            theme.surface.vignetteColor.map(simd)
            ?? SIMD4(0, 0, 0, 255)

        for (trigger, style) in theme.particles {
            var emitter = TerminalRenderer.Options.ParticleEmitter()
            emitter.count = style.count
            emitter.colors = style.colors.map(simd)
            emitter.size = Float(style.size)
            emitter.lifetime = Float(style.lifetime)
            emitter.speed = Float(style.speed)
            emitter.spread = Float(style.spread)
            emitter.direction = Float(style.direction)
            emitter.gravity = Float(style.gravity)
            emitter.variation = Float(style.variation)
            emitter.shape =
                switch style.shape {
                case .square: .square
                case .dot: .dot
                case .spark: .spark
                case .star: .star
                case .ring: .ring
                case .glow: .glow
                }
            emitter.origin = style.origin == .line ? .line : .cursor
            emitter.drag = Float(style.drag)
            emitter.growth = Float(style.growth)
            emitter.flicker = Float(style.flicker)
            emitter.wobble = Float(style.wobble)
            emitter.additive = style.blend == .add
            emitter.pixel = Float(style.pixel)
            let key: TerminalRenderer.Options.ParticleTrigger =
                switch trigger {
                case .typing: .typing
                case .enter: .enter
                case .erase: .erase
                case .bell: .bell
                case .success: .success
                case .failure: .failure
                case .alert: .alert
                }
            options.particles[key] = emitter
        }
        return options
    }

    static func roleStyles(
        for theme: ResolvedTheme
    ) -> [CellEffects.Role: TerminalRenderer.Options.RoleStyle] {
        var styles: [CellEffects.Role: TerminalRenderer.Options.RoleStyle] = [:]
        for (role, style) in theme.roles {
            let target: CellEffects.Role =
                switch role {
                case .prompt: .prompt
                case .input: .input
                case .output: .output
                case .hyperlink: .hyperlink
                }
            styles[target] = TerminalRenderer.Options.RoleStyle(
                tint: style.tint.map(simd),
                background: style.background.map(simd),
                emphasis: style.emphasis,
                glow: Float(style.glow),
                bold: style.bold ?? false,
                underline: style.underline ?? false
            )
        }
        return styles
    }

    /// Applies a theme's colours to the terminal itself.
    ///
    /// Setting them on the terminal rather than overriding in the renderer is
    /// what makes a theme change what `red` *means*: a program asking for
    /// palette index 1 gets the theme's red, and every tool that colours its
    /// own output stays correct.
    public static func applyColors(_ theme: ResolvedTheme, to terminal: Terminal) {
        terminal.setDefaultColors(
            background: rgb(theme.background),
            foreground: rgb(theme.foreground),
            cursor: theme.cursor.map(rgb),
            palette: theme.ansi.map(rgb),
            generate: theme.paletteGenerate
        )
    }

    private static func rgb(_ color: ThemeColor) -> GhosttyColorRgb {
        GhosttyColorRgb(r: color.red, g: color.green, b: color.blue)
    }

    private static func simd(_ color: ThemeColor) -> SIMD4<UInt8> {
        SIMD4(color.red, color.green, color.blue, 255)
    }
}
