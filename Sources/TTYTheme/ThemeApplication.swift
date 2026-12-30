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

    /// Whether this reads as a light page or a dark one, from its background
    /// by perceived lightness -- the answer programs in it are given.
    public var page: ThemeAppearance {
        let lightness =
            0.299 * Double(background.red) + 0.587 * Double(background.green) + 0.114 * Double(background.blue)
        return lightness > 127.5 ? .light : .dark
    }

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
    /// Find's matches, and the one Find Next is on.
    public var search = SearchColors()
    public var ansi: [ThemeColor]
    /// Derive palette entries 16-255 from `ansi` and the default colours,
    /// so programs that use the 256-colour cube match the theme too.
    public var paletteGenerate: Bool

    // Typography.
    public var fontFamily: String?
    public var fontSize: Double
    public var pixel: PixelMode

    // Chrome and effects.
    public var padding: Int
    public var dividerColor: ThemeColor?
    public var dividerThickness: Int
    public var focusBorderColor: ThemeColor?
    /// The ring around a pane that needs the user, and how thick. A width of
    /// zero is how a theme turns it off.
    public var attentionBorderColor: ThemeColor?
    public var attentionBorderWidth: Double
    public var focusBorderWidth: Double
    public var unfocusedDim: Double
    /// Dimming of the focused pane, almost always zero. Separate so that a
    /// theme dimming every pane can still say what the focused one does.
    public var focusedDim: Double
    public var tabs: TabBarStyle
    /// What is painted under the grid.
    public var surface: SurfaceStyle
    /// Bursts of particles by trigger. Empty, unless a theme asks.
    public var particles: [ParticleTrigger: ParticleStyle]
    /// Sprites by where they live. Empty, unless a theme asks.
    public var sprites: [SpriteAnchor: SpriteStyle]
    /// Ornaments by the chrome they decorate. Empty, unless a theme asks.
    public var ornaments: [OrnamentAnchor: OrnamentStyle]
    /// The `.sprite` file whose parts redraw the app's small drawings
    /// (`IconPart`); nil draws every one as built in.
    public var icons: String?
    /// The user's own state marks, over the icon sheet's: a setting, not
    /// something a stylesheet says.
    public private(set) var symbols = StatusSymbolChoice()

    /// Whether an agent is marked with a creature of its own, or a plain
    /// square: a setting too.
    public var agentEmblems = true

    /// Draws state marks from `symbols`. They are pixel art, so a tab bar
    /// with smooth marks draws its marks as pixels too.
    public mutating func use(_ symbols: StatusSymbolChoice) {
        self.symbols = symbols
        if symbols != StatusSymbolChoice() { tabs.pixelMarks = true }
    }

    /// What a clicked sprite speaks in.
    public var bubble: BubbleStyle
    public var effectsEnabled: Bool
    public var minimumContrast: Double
    public var recencyStrength: Double
    public var recencyDecay: Double
    public var roles: [CellRole: RoleStyle]

    /// What a theme that sets nothing resolves to. The app's fallback before
    /// any theme is applied, so even the defaults come from here.
    public static let defaults = ResolvedTheme(defaultsNamed: "Default")

    /// Everything at its default, as a theme that sets nothing resolves to.
    init(defaultsNamed name: String) {
        self.name = name
        background = ThemeColor(red: 0, green: 0, blue: 0)
        foreground = ThemeColor(red: 0xC8, green: 0xC8, blue: 0xC8)
        cursor = nil
        cursorText = nil
        selectionBackground = nil
        selectionForeground = nil
        ansi = Self.defaultAnsi
        paletteGenerate = true
        fontFamily = nil
        fontSize = 13
        pixel = .off
        padding = 8
        dividerColor = nil
        dividerThickness = 1
        focusBorderColor = nil
        attentionBorderColor = ThemeColor(hex: "#ff9500")
        attentionBorderWidth = 2
        focusBorderWidth = 1
        unfocusedDim = 0
        focusedDim = 0
        tabs = TabBarStyle()
        surface = SurfaceStyle()
        particles = [:]
        sprites = [:]
        ornaments = [:]
        icons = nil
        bubble = BubbleStyle()
        effectsEnabled = false
        minimumContrast = 1
        recencyStrength = 0
        recencyDecay = 12
        roles = [:]
    }

    /// The sixteen ANSI colours a theme starts from: eight normal, then eight
    /// bright. Programs address these by index, so a theme changes what `red`
    /// *means* rather than overriding anything a program chose.
    public static let defaultAnsi: [ThemeColor] = [
        "#000000", "#cc0000", "#4e9a06", "#c4a000",
        "#3465a4", "#75507b", "#06989a", "#d3d7cf",
        "#555753", "#ef2929", "#8ae234", "#fce94f",
        "#729fcf", "#ad7fa8", "#34e2e2", "#eeeeec",
    ].compactMap(ThemeColor.init(hex:))
}

/// How Find marks what it found. Unlike a selection these are never an
/// inversion: a match has to stand out from text that may itself be inverse,
/// and the current match from the rest.
public struct SearchColors: Equatable, Sendable {
    public var matchBackground = ThemeColor(red: 0xFF, green: 0xD8, blue: 0x66)
    public var matchForeground = ThemeColor(red: 0x1A, green: 0x1A, blue: 0x1A)
    public var selectedBackground = ThemeColor(red: 0xFF, green: 0x8C, blue: 0x2E)
    public var selectedForeground = ThemeColor(red: 0x1A, green: 0x1A, blue: 0x1A)

    public init() {}
}
