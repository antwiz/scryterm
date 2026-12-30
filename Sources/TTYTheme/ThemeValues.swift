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

/// A kind of line a tab can show.
public enum TabLine: String, CaseIterable, Sendable {
    case title
    /// The focused pane's working directory, shortened to ~.
    case directory
    /// The git branch of that directory.
    case branch
    /// The command running in the focused pane, when the shell says.
    case command
    /// Why the tab needs you, or what just finished.
    case status
    /// How many panes the tab holds, when more than one.
    case panes
}

/// How one line under a tab's title looks. Nil values follow the title,
/// smaller and fainter.
public struct TabDetailStyle: Equatable, Sendable {
    /// What a line sits on.
    public enum Banner: String, CaseIterable, Sendable {
        case none
        /// A small filled plate, an art pixel's chamfer at the corners.
        case plate
        /// A band with a notch cut into each end.
        case ribbon
        /// A neon sign: a lit tube around the text, which glows with it.
        case sign
        /// A capsule of soft colour: the quietest way to set a line apart.
        case pill
    }

    public var color: ThemeColor?
    public var activeColor: ThemeColor?
    public var fontSize: Double?
    public var fontFamily: String?
    public var bold: Bool
    public var banner: Banner
    /// A banner's fill; a sign's backing, if it has one.
    public var background: ThemeColor?
    public var activeBackground: ThemeColor?
    /// A plate's edge, or a sign's tube. A sign's tube defaults to its text.
    public var borderColor: ThemeColor?
    public var activeBorderColor: ThemeColor?
    /// Halo width in points: a sign's light, or a soft edge on the others.
    public var glow: Double?
    /// A small glyph before the text saying what kind of line it is -- a
    /// folder, a branch, a prompt -- so a line can say less in words.
    public var icon: Bool

    public init(
        color: ThemeColor? = nil, activeColor: ThemeColor? = nil,
        fontSize: Double? = nil, fontFamily: String? = nil, bold: Bool = false,
        banner: Banner = .none,
        background: ThemeColor? = nil, activeBackground: ThemeColor? = nil,
        borderColor: ThemeColor? = nil, activeBorderColor: ThemeColor? = nil,
        glow: Double? = nil, icon: Bool = false
    ) {
        self.color = color
        self.activeColor = activeColor
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.bold = bold
        self.banner = banner
        self.background = background
        self.activeBackground = activeBackground
        self.borderColor = borderColor
        self.activeBorderColor = activeBorderColor
        self.glow = glow
        self.icon = icon
    }
}

public struct TabColors: Equatable, Sendable {
    public var background: ThemeColor?
    public var foreground: ThemeColor?
    public init(background: ThemeColor? = nil, foreground: ThemeColor? = nil) {
        self.background = background
        self.foreground = foreground
    }
}

/// The mark on a tab saying what its panes are up to.
public struct BadgeStyle: Equatable, Sendable {
    public enum Shape: String, Sendable { case dot, ring, square, diamond, none }
    public enum Position: String, Sendable { case leading, trailing }

    public var shape: Shape
    /// Diameter, in points.
    public var size: Double
    /// Nil follows the tab's text, faded.
    public var color: ThemeColor?
    /// The stroke of a ring.
    public var borderWidth: Double
    /// A halo in the badge's colour, 0 for none.
    public var glow: Double
    public var position: Position

    public init(
        shape: Shape, size: Double, color: ThemeColor? = nil,
        borderWidth: Double = 1.5, glow: Double = 0, position: Position = .trailing
    ) {
        self.shape = shape
        self.size = size
        self.color = color
        self.borderWidth = borderWidth
        self.glow = glow
        self.position = position
    }
}

public struct BadgeStyles: Equatable, Sendable {
    /// Something needs the user. Loud by default: an alert nobody notices is
    /// no alert.
    public var attention = BadgeStyle(shape: .dot, size: 7, color: ThemeColor(hex: "#ff9500"))
    /// Something finished. Hollow: worth a look, not urgent.
    public var finished = BadgeStyle(shape: .ring, size: 7)
    /// New output. The quietest.
    public var activity = BadgeStyle(shape: .dot, size: 5)
    public init() {}
}

/// The bar along a tab's edge filled to how far its work is.
public struct ProgressStyle: Equatable, Sendable {
    /// Nil follows the active tab's indicator colour.
    public var color: ThemeColor?
    /// The unfilled track; nil draws none.
    public var background: ThemeColor?
    public var thickness: Double
    public var opacity: Double

    public init(
        color: ThemeColor? = nil, background: ThemeColor? = nil,
        thickness: Double = 2, opacity: Double = 1
    ) {
        self.color = color
        self.background = background
        self.thickness = thickness
        self.opacity = opacity
    }
}

public struct ProgressStyles: Equatable, Sendable {
    public var normal = ProgressStyle()
    public var failed = ProgressStyle(color: ThemeColor(hex: "#ff3b30"))
    public var paused = ProgressStyle(color: ThemeColor(hex: "#ffcc00"))
    /// Work with no percentage fills the whole bar faintly. It does not
    /// animate: an animation would need frames of its own, forever.
    public var indeterminate = ProgressStyle(opacity: 0.35)
    public init() {}
}

/// What sets off a burst of particles.
public enum ParticleTrigger: String, CaseIterable, Sendable {
    /// A keystroke that sent input, at the cursor.
    case typing
    /// Return. Without its own burst, a Return is typing like any key.
    case enter
    /// Backspace or delete, likewise.
    case erase
    /// BEL, at the cursor.
    case bell
    /// A shell command finished with status zero (OSC 133).
    case success
    /// A shell command finished with any other status.
    case failure
    /// A pane raised an alert: a notification, or a program blocked on you.
    case alert
}

/// One kind of burst. Sizes, speeds and gravity are in cell heights, so it
/// looks the same on any display and magnifies with the grid in pixel mode.
public struct ParticleStyle: Equatable, Sendable {
    public enum Shape: String, CaseIterable, Sendable { case square, dot, spark, star, ring, glow }
    /// The cursor's cell, or anywhere along its row.
    public enum Origin: String, CaseIterable, Sendable { case cursor, line }
    /// `add` makes light, which glows on a dark ground and smudges a light one.
    public enum Blend: String, CaseIterable, Sendable { case normal, add }

    public var count = 0
    /// Picked from at random; empty uses the cursor colour.
    public var colors: [ThemeColor] = []
    public var size = 0.15
    public var lifetime = 0.5
    public var speed = 4.0
    public var spread = 360.0
    /// Degrees: 0 right, 90 down, 270 up.
    public var direction = 270.0
    /// Negative rises, like embers.
    public var gravity = 0.0
    public var variation = 0.4
    public var shape = Shape.square
    public var origin = Origin.cursor
    /// Per second: how fast the birth velocity bleeds away.
    public var drag = 0.0
    /// Size change over a lifetime: -0.5 ends at half, 3 at four times.
    public var growth = -0.5
    /// How much of the opacity a flicker can take, 0-1.
    public var flicker = 0.0
    /// Cell heights either side of the path a particle sways.
    public var wobble = 0.0
    public var blend = Blend.normal
    /// Cell heights per art pixel; zero draws smooth. Set, a particle is
    /// hard-edged blocks that fade by dithering.
    public var pixel = 0.0

    public init() {}

    public var isActive: Bool { count > 0 && lifetime > 0 && size > 0 }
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
    /// Points per art pixel; zero draws smoothly. Set, the bar is pixel art:
    /// shapes on a shared lattice, glows in flat bands.
    public var pixel: Int = 0
    /// Whether a pixel-art bar's text is pixel art too: aliased at a bitmap
    /// pixel a point and enlarged. Off, text is drawn at the display's
    /// resolution over the bar, which is what keeps small labels legible.
    public var pixelText = false
    /// Whether state marks and agent squares are pixel art on a smooth
    /// bar: whole art pixels, snapped to the display's, with the text and
    /// plates left smooth. A pixel-art bar's marks are pixel art already.
    public var pixelMarks = false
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
    /// How far a pill or glow sits inside its tab, in points.
    public var indicatorInset: Double = 3
    /// The halo's blur radius; nil derives it from the thickness.
    public var indicatorGlow: Double?
    /// The halo's colour; nil is the indicator colour.
    public var indicatorGlowColor: ThemeColor?
    public var indicatorGlowOpacity: Double = 0.85
    public var cornerRadius: Int = 0
    /// Space between tabs.
    public var gap: Int = 1
    /// Space between the bar's edges and its tabs, so a highlighted tab
    /// sits inside the bar instead of running into its edges.
    public var barPadding: Int = 0
    /// Space inside a tab, around its label.
    public var padding: Int = 10
    public var fontSize: Double = 11
    /// Whether to show the bar when there is only one tab. Off, because a
    /// terminal that was never tabbed needs no chrome.
    public var showWithSingleTab = false
    /// Longest a tab label may be before it is truncated.
    public var maxTitleLength: Int = 24
    /// The bar's seam with the terminal, in points.
    public var borderWidth: Double = 1
    /// Tab labels' family; nil is the system font.
    public var fontFamily: String?
    public var bold = false
    public var activeBold = false
    /// Colours for an inactive tab whose panes need the user, finished
    /// something, or printed something. Nil keeps the plain tab's.
    public var attention = TabColors()
    public var finished = TabColors()
    public var activity = TabColors()
    public var badges = BadgeStyles()
    public var progress = ProgressStyles()
    /// What a tab shows, top to bottom.
    public var lines: [TabLine] = [.title]
    /// Points between lines.
    public var lineSpacing: Double = 2
    /// How each line below the title looks.
    public var details: [TabLine: TabDetailStyle] = [:]

    public init() {}

    /// Whether a tab's marks sit beside its name, centred with it, rather
    /// than at the tab's edge. Only in a bar the user put across: a theme
    /// that runs its bar that way has placed its own marks.
    public private(set) var groupsMarks = false

    /// Whether the bar runs down a side rather than across.
    public var isVertical: Bool { position == .left }

    /// This bar where the user wants it instead of where its theme put it.
    ///
    /// A theme sizes its bar for one direction, and a sidebar's width is no
    /// height, so a bar that turns takes a size for the way it now runs.
    /// Across, there is room for one line a tab: a bar the user puts there
    /// shows each tab's marks and name, whatever lines the theme lists.
    public func placed(at position: Position) -> TabBarStyle {
        var style = self
        style.position = position
        if style.isVertical {
            if !isVertical { style.size = Self.sidebarWidth }
        } else {
            if isVertical || self.position == .hidden { style.size = Self.barHeight }
            style.barPadding = min(barPadding, Self.widestBarPadding)
            style.lines = [.title]
            style.groupsMarks = true
        }
        return style
    }

    /// The size of a bar turned from the way its theme runs it, in points.
    static let sidebarWidth = 220
    static let barHeight = 28
    /// A sidebar's margin around its list is too much above and below a row.
    static let widestBarPadding = 4
}

/// Where a pixel-art ornament decorates the chrome.
public enum OrnamentAnchor: String, CaseIterable, Sendable {
    /// A frame around the window's content: corners, edges and centrepieces.
    case window
    /// Along each divider between panes; the divider grows to fit it.
    case divider
    /// Between neighbouring tabs; the gap grows to fit it.
    case tab
    /// Along the seam where the tab bar meets the panes.
    case tabbar
}

/// A pixel-art decoration for part of the chrome.
///
/// Its source is an ordinary `.sprite` file whose animations are the parts,
/// by name, each its first frame: `top-left`, `top`, `top-right`, `left`,
/// `right`, `bottom-left`, `bottom`, `bottom-right` and `top-center` and so
/// on for a frame; `horizontal`, `horizontal-start`, `horizontal-end`,
/// `horizontal-center` and their `vertical` counterparts for a rule. Edges
/// tile, corners and caps sit at the ends, a centrepiece in the middle; a
/// part the sheet lacks is left out. One format, one generator kit and one
/// previewer serve sprites and ornaments alike.
public struct OrnamentStyle: Equatable, Sendable {
    public var source: String
    /// Points per pixel, rounded to whole device pixels as a sprite's is.
    public var scale: Double = 1
    public var opacity: Double = 1
    /// Points in from the edges, for a window frame.
    public var inset: Double = 0

    public init(source: String) { self.source = source }
}

/// The thought cloud a sprite speaks in when clicked.
public struct BubbleStyle: Equatable, Sendable {
    public var background = ThemeColor(red: 250, green: 250, blue: 245)
    public var color = ThemeColor(red: 20, green: 20, blue: 24)
    public var borderColor = ThemeColor(red: 20, green: 20, blue: 24)
    /// Nil is the system font.
    public var fontFamily: String?
    public var fontSize: Double = 11
    /// Points per art pixel of the cloud; zero draws it smoothly. The words
    /// are always drawn sharp.
    public var pixel: Int = 2
    /// Seconds a line stays up.
    public var duration: Double = 4
    /// The widest the cloud grows before its line wraps, in points.
    public var maxWidth: Double = 180

    public init() {}
}

/// Where a sprite lives.
public enum SpriteAnchor: String, CaseIterable, Sendable {
    /// Inside each tab, as a tracker of that tab's panes.
    case tab
    /// A corner of each pane.
    case pane
    /// The bottom edge of the window, for everything in it.
    case window
}

/// What a sprite is acting out: the state of what it watches.
public enum SpriteMood: String, CaseIterable, Sendable {
    case idle
    /// A command is running, or a program reports working or progress.
    case working
    /// A program is blocked on you.
    case waiting
    /// The last command succeeded, or a program reported done.
    case done
    /// The last command failed, or a program reported an error.
    case failed
}

/// One sprite: its sheet, where it sits, how it moves, and which animation
/// each mood plays.
public struct SpriteStyle: Equatable, Sendable {
    public enum Position: String, CaseIterable, Sendable {
        case topLeft = "top-left"
        case top
        case topRight = "top-right"
        case left, right
        case bottomLeft = "bottom-left"
        case bottom
        case bottomRight = "bottom-right"
    }

    /// How a sprite moves along its edge.
    public enum Track: String, CaseIterable, Sendable {
        case none
        /// Walks back and forth while its animation loops, facing its way.
        case pace
        /// Stands at the fraction of OSC 9;4 progress reported.
        case progress
    }

    public struct Act: Equatable, Sendable {
        /// Nil hides the sprite in this mood.
        public var animation: String?
        public var loop: Bool
        /// Seconds between plays of an animation that does not loop; zero
        /// plays it once and holds the last frame.
        public var rest: Double
        public init(animation: String? = nil, loop: Bool = false, rest: Double = 0) {
            self.animation = animation
            self.loop = loop
            self.rest = rest
        }
    }

    /// An absolute path to the `.sprite` file.
    public var source: String
    public var position: Position = .bottomRight
    /// Points per sprite pixel, `terminal { sprite-scale }` already applied.
    /// The view rounds it to whole device pixels, which is what keeps pixels
    /// square and crisp: on a Retina display 0.5 and 1.5 are as sharp as 1.
    public var scale: Double = 2
    /// Points from the edges it sits against.
    public var inset: Double = 4
    public var track: Track = .none
    /// Points per second, for `pace`.
    public var speed: Double = 24
    public var opacity: Double = 1
    /// Whether the sheet's particle bursts are thrown.
    public var particles = true
    public var acts: [SpriteMood: Act] = [:]

    public init(source: String) { self.source = source }
}
