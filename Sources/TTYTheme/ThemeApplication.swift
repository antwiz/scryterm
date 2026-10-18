import Foundation

/// The pieces a theme resolves into, in terms every consumer already speaks.
///
/// `TTYTheme` deliberately does not import the renderer, the font stack or
/// AppKit: a theme is a document, and keeping it free of them means it can be
/// parsed, validated and diffed by anything -- a settings UI, a linter, a
/// gallery -- without dragging Metal along. This struct is the seam, and the
/// app is what carries the values across.
public struct ResolvedTheme: Equatable, Sendable {
    public var name: String

    // Colours the terminal itself should adopt, so the render state reports
    // them and everything downstream needs no override.
    public var background: ThemeColor
    public var foreground: ThemeColor
    public var cursor: ThemeColor?
    /// The character under a block cursor. Nil inverts against the cursor.
    public var cursorText: ThemeColor?
    /// Nil leaves selection as an inversion of each cell's own colours.
    public var selectionBackground: ThemeColor?
    public var selectionForeground: ThemeColor?
    public var ansi: [ThemeColor]

    // Typography.
    public var fontFamily: String?
    public var fontSize: Double
    public var pixel: Theme.Typography.Pixel

    // Chrome and effects.
    public var padding: Int
    public var dividerColor: ThemeColor?
    public var dividerThickness: Int
    public var focusBorderColor: ThemeColor?
    public var unfocusedDim: Double
    /// Dimming of the focused pane, almost always zero. Separate so that a
    /// theme dimming every pane can still say what the focused one does.
    public var focusedDim: Double
    public var tabs: Theme.Chrome.TabBar
    public var effectsEnabled: Bool
    public var minimumContrast: Double
    public var recencyStrength: Double
    public var recencyDecay: Double
    public var roles: [Theme.Role: Theme.RoleStyle]

    /// Everything at its default, as a theme that sets nothing resolves to.
    init(defaultsNamed name: String) {
        self.init(Theme(name: name))
    }

    public init(_ theme: Theme) {
        name = theme.name
        background = theme.palette.background
        foreground = theme.palette.foreground
        cursor = theme.palette.cursor
        cursorText = theme.palette.cursorText
        selectionBackground = theme.palette.selectionBackground
        selectionForeground = theme.palette.selectionForeground
        // A short palette is padded rather than rejected: a theme that only
        // cares about the first eight colours should not have to spell out
        // the bright ones.
        var ansi = theme.palette.ansi
        if ansi.count < 16 {
            ansi += Theme.Palette.defaultAnsi.suffix(16 - ansi.count)
        }
        self.ansi = Array(ansi.prefix(16))

        fontFamily = theme.typography.family
        fontSize = theme.typography.size
        pixel = theme.typography.pixel

        padding = theme.chrome.padding
        dividerColor = theme.chrome.dividerColor
        dividerThickness = max(0, theme.chrome.dividerThickness)
        focusBorderColor = theme.chrome.focusBorderColor
        unfocusedDim = min(max(theme.chrome.unfocusedDim, 0), 1)
        focusedDim = 0
        tabs = theme.chrome.tabs
        effectsEnabled = theme.effects.enabled
        minimumContrast = theme.effects.minimumContrast
        recencyStrength = theme.effects.recency.strength
        recencyDecay = theme.effects.recency.decay
        roles = theme.effects.roles
    }
}

extension Theme {
    public func resolved() -> ResolvedTheme { ResolvedTheme(self) }
}
