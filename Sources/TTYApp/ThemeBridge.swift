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
        // Pixel modes rasterize at 1x on purpose and are magnified afterwards,
        // so they must not pre-scale for Retina.
        let isPixel = theme.pixel.scale > 1 || {
            if case .off = theme.pixel { return false }
            return true
        }()
        let fontScale: CGFloat = isPixel ? 1 : displayScale

        let fonts = FontStack(
            families: theme.fontFamily.map { [$0] } ?? FontStack.defaultFamilies,
            pointSize: theme.fontSize,
            scale: fontScale
        )

        switch theme.pixel {
        case .off:
            return (fonts, fonts, fontScale)
        case .threshold(let value, _):
            return (PixelizedFont(source: fonts, threshold: value), fonts, fontScale)
        case .bitmap(let path, _):
            return (try BitmapFont(bdf: path), fonts, fontScale)
        }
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
        return options
    }

    static func roleStyles(
        for theme: ResolvedTheme
    ) -> [CellEffects.Role: TerminalRenderer.Options.RoleStyle] {
        var styles: [CellEffects.Role: TerminalRenderer.Options.RoleStyle] = [:]
        for (role, style) in theme.roles {
            let target: CellEffects.Role = switch role {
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
            palette: theme.ansi.map(rgb)
        )
    }

    private static func rgb(_ color: ThemeColor) -> GhosttyColorRgb {
        GhosttyColorRgb(r: color.red, g: color.green, b: color.blue)
    }

    private static func simd(_ color: ThemeColor) -> SIMD4<UInt8> {
        SIMD4(color.red, color.green, color.blue, 255)
    }
}
