import Foundation

// The value types a resolved theme is made of. A stylesheet is the only way
// to author one; these are what it resolves into, and what the app reads.

/// Where glyphs come from and how much they are magnified.
public enum PixelMode: Hashable, Sendable {
    /// Outline glyphs at full resolution.
    case off
    /// Threshold an installed font's coverage to one bit, then magnify by
    /// `scale`.
    case threshold(value: UInt8, scale: Int)
    /// Load a BDF bitmap font and magnify by `scale`.
    case bitmap(path: String, scale: Int)

    /// Magnification, which is 1 for outline glyphs.
    public var scale: Int {
        switch self {
        case .off: return 1
        case .threshold(_, let scale), .bitmap(_, let scale): return scale
        }
    }
}

/// What a theme paints under the grid: a texture over the background colour,
/// and an edge that darkens toward a colour.
///
/// Under, never over: text is drawn on top untouched, so a surface can make
/// the background read as paper without costing the text any legibility.
public struct SurfaceStyle: Equatable, Sendable {
    public enum Texture: String, Sendable {
        case none
        /// Mottled tone, fibres and grain, like a sheet of rag paper.
        case paper
    }

    public var texture: Texture = .none
    /// How much of the texture shows, 0-1.
    public var strength: Double = 1
    /// How far the edges darken, 0-1. Zero leaves them alone.
    public var vignette: Double = 0
    /// What the edges darken toward. Nil is black: plain shadow.
    public var vignetteColor: ThemeColor?

    public init(
        texture: Texture = .none,
        strength: Double = 1,
        vignette: Double = 0,
        vignetteColor: ThemeColor? = nil
    ) {
        self.texture = texture
        self.strength = strength
        self.vignette = vignette
        self.vignetteColor = vignetteColor
    }

    /// Whether there is anything to draw. An inactive surface costs the
    /// renderer nothing at all.
    public var isActive: Bool { texture != .none || vignette > 0 }
}

/// What a cell *means*, as distinct from how a program coloured it.
///
/// Roles come from OSC 133 shell integration and OSC 8 hyperlinks, so a theme
/// can style a prompt differently from command output without the shell
/// knowing anything about the theme. Without shell integration everything is
/// `output`, which is why `output` should stay unstyled in a theme meant to
/// look right everywhere. Each is a class on `cell` in a stylesheet.
public enum CellRole: String, CaseIterable, Sendable {
    case prompt
    case input
    case output
    case hyperlink
}

/// How a role modifies the cells that carry it.
public struct RoleStyle: Equatable, Sendable {
    /// Colour applied to text that has no explicit colour of its own.
    ///
    /// Deliberately not an override: a program that chose a colour meant it,
    /// and repainting it would break every tool that colours its own output.
    /// A theme decorates what the program left undecided.
    public var tint: ThemeColor?
    /// Background applied the same way.
    public var background: ThemeColor?
    /// How much the theme wants this role to stand out, 0-255. Reaches the
    /// shader as a per-cell attribute.
    public var emphasis: UInt8
    /// Constant glow, independent of the recency effect.
    public var glow: Double
    /// Tri-state: nil is "the theme said nothing", which a later sheet must be
    /// able to tell apart from an explicit `normal` or `none`.
    public var bold: Bool?
    public var underline: Bool?

    public init(
        tint: ThemeColor? = nil,
        background: ThemeColor? = nil,
        emphasis: UInt8 = 0,
        glow: Double = 0,
        bold: Bool? = nil,
        underline: Bool? = nil
    ) {
        self.tint = tint
        self.background = background
        self.emphasis = emphasis
        self.glow = glow
        self.bold = bold
        self.underline = underline
    }
}

/// The tab bar.
///
/// The first chrome with enough surface area to really be designed, so it
/// exposes shape and placement rather than only colour -- a theme should be
/// able to make this a row of neon pills along the bottom or a quiet column of
/// labels down the side, not just recolour one fixed widget.
public struct TabBarStyle: Equatable, Sendable {
    public enum Position: String, Sendable {
        case top, bottom, left, hidden
    }

    /// How the active tab is marked, on top of its background.
    public enum Indicator: String, Sendable {
        case none
        /// A line along the bar's inner edge.
        case underline
        /// The whole tab becomes a filled, rounded shape.
        case pill
        /// A pill plus an outer halo.
        case glow
    }

    public var position: Position = .top
    /// Height of a horizontal bar, or width of a vertical one, in points.
    public var size: Int = 28
    /// Height of each tab in a vertical bar, in points.
    ///
    /// Only meaningful when the bar runs down a side. A horizontal bar shares
    /// its width between tabs instead, and deriving a vertical tab's height
    /// from the bar's width gives 160pt-tall tabs.
    public var tabSize: Int = 30
    public var background: ThemeColor?
    /// Fill behind tabs that are not active. Nil leaves the bar showing.
    public var inactiveBackground: ThemeColor?
    public var activeBackground: ThemeColor?
    public var activeForeground: ThemeColor?
    public var inactiveForeground: ThemeColor?
    public var borderColor: ThemeColor?
    public var indicator: Indicator = .underline
    public var indicatorColor: ThemeColor?
    public var indicatorThickness: Int = 2
    public var cornerRadius: Int = 0
    /// Space between tabs.
    public var gap: Int = 1
    /// Space inside a tab, around its label.
    public var padding: Int = 10
    public var fontSize: Double = 11
    /// Whether to show the bar when there is only one tab. Off, because a
    /// terminal that was never tabbed needs no chrome.
    public var showWithSingleTab = false
    /// Longest a tab label may be before it is truncated.
    public var maxTitleLength: Int = 24
    /// A tab whose panes need the user: its badge, and its colours when it
    /// is not the active tab. Nil badge colours leave the choice to the app.
    public var attentionColor: ThemeColor?
    public var attentionBackground: ThemeColor?
    public var attentionForeground: ThemeColor?
    /// The quieter badge for a tab with new output.
    public var activityColor: ThemeColor?

    public init() {}

    /// Whether the bar runs down a side rather than across.
    public var isVertical: Bool { position == .left }
}
