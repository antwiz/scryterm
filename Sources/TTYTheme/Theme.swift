import Foundation

/// A terminal's entire appearance in one document.
///
/// One file, not two. Here the palette, the typography, the chrome and
/// the effect parameters are one thing, because to a person designing a look
/// they *are* one thing.
///
/// Themes are JSON so they can be shared, validated and edited with ordinary
/// tools. Everything but `name` has a default, so a minimal theme is a few
/// lines and a maximal one never needs a second file.
public struct Theme: Codable, Equatable, Sendable {
    public var name: String
    public var description: String?
    public var palette: Palette
    public var typography: Typography
    public var chrome: Chrome
    public var effects: Effects

    public init(
        name: String,
        description: String? = nil,
        palette: Palette = Palette(),
        typography: Typography = Typography(),
        chrome: Chrome = Chrome(),
        effects: Effects = Effects()
    ) {
        self.name = name
        self.description = description
        self.palette = palette
        self.typography = typography
        self.chrome = chrome
        self.effects = effects
    }

    private enum CodingKeys: String, CodingKey {
        case name, description, palette, typography, chrome, effects
    }

    // Synthesized Codable ignores a member's default and demands every key.
    // For a hand-authored document that is the wrong contract: a minimal
    // theme should be a name and the two or three things it actually changes.
    // Every struct here decodes with `decodeIfPresent` for that reason.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        palette = try container.decodeIfPresent(Palette.self, forKey: .palette) ?? Palette()
        typography =
            try container.decodeIfPresent(Typography.self, forKey: .typography) ?? Typography()
        chrome = try container.decodeIfPresent(Chrome.self, forKey: .chrome) ?? Chrome()
        effects = try container.decodeIfPresent(Effects.self, forKey: .effects) ?? Effects()
    }

    // MARK: - Palette

    /// The colours a program can address, plus the ones only the terminal
    /// chooses.
    public struct Palette: Codable, Equatable, Sendable {
        public var background: ThemeColor
        public var foreground: ThemeColor
        public var cursor: ThemeColor?
        /// Colour of the character underneath a block cursor.
        public var cursorText: ThemeColor?
        public var selectionBackground: ThemeColor?
        public var selectionForeground: ThemeColor?

        /// The sixteen ANSI colours: eight normal, then eight bright.
        ///
        /// Programs address these by index, so a theme changes what `red`
        /// *means* rather than overriding anything a program chose. That is
        /// the whole reason `ls --color` looks right in every theme.
        public var ansi: [ThemeColor]

        public init(
            background: ThemeColor = ThemeColor(red: 0, green: 0, blue: 0),
            foreground: ThemeColor = ThemeColor(red: 0xC8, green: 0xC8, blue: 0xC8),
            cursor: ThemeColor? = nil,
            cursorText: ThemeColor? = nil,
            selectionBackground: ThemeColor? = nil,
            selectionForeground: ThemeColor? = nil,
            ansi: [ThemeColor] = Palette.defaultAnsi
        ) {
            self.background = background
            self.foreground = foreground
            self.cursor = cursor
            self.cursorText = cursorText
            self.selectionBackground = selectionBackground
            self.selectionForeground = selectionForeground
            self.ansi = ansi
        }

        private enum CodingKeys: String, CodingKey {
            case background, foreground, cursor, cursorText
            case selectionBackground, selectionForeground, ansi
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let defaults = Palette()
            background = try container.decodeIfPresent(
                ThemeColor.self, forKey: .background) ?? defaults.background
            foreground = try container.decodeIfPresent(
                ThemeColor.self, forKey: .foreground) ?? defaults.foreground
            cursor = try container.decodeIfPresent(ThemeColor.self, forKey: .cursor)
            cursorText = try container.decodeIfPresent(ThemeColor.self, forKey: .cursorText)
            selectionBackground = try container.decodeIfPresent(
                ThemeColor.self, forKey: .selectionBackground)
            selectionForeground = try container.decodeIfPresent(
                ThemeColor.self, forKey: .selectionForeground)
            ansi = try container.decodeIfPresent(
                [ThemeColor].self, forKey: .ansi) ?? Palette.defaultAnsi
        }

        public static let defaultAnsi: [ThemeColor] = [
            "#000000", "#cc0000", "#4e9a06", "#c4a000",
            "#3465a4", "#75507b", "#06989a", "#d3d7cf",
            "#555753", "#ef2929", "#8ae234", "#fce94f",
            "#729fcf", "#ad7fa8", "#34e2e2", "#eeeeec",
        ].compactMap(ThemeColor.init(hex:))
    }

    // MARK: - Typography

    public struct Typography: Codable, Equatable, Sendable {
        /// Font family, or nil to use the system's default monospace.
        public var family: String?
        public var size: Double
        /// How glyphs are rendered. The default is outlines at full
        /// resolution; the others make a pixel-art terminal.
        public var pixel: Pixel

        public init(family: String? = nil, size: Double = 13, pixel: Pixel = .off) {
            self.family = family
            self.size = size
            self.pixel = pixel
        }

        private enum CodingKeys: String, CodingKey {
            case family, size, pixel
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            family = try container.decodeIfPresent(String.self, forKey: .family)
            size = try container.decodeIfPresent(Double.self, forKey: .size) ?? 13
            pixel = try container.decodeIfPresent(Pixel.self, forKey: .pixel) ?? .off
        }

        /// Where glyphs come from and how much they are magnified.
        public enum Pixel: Codable, Equatable, Sendable {
            /// Outline glyphs at full resolution.
            case off
            /// Threshold an installed font's coverage to one bit, then
            /// magnify by `scale`.
            case threshold(value: UInt8, scale: Int)
            /// Load a BDF bitmap font and magnify by `scale`.
            case bitmap(path: String, scale: Int)

            private enum CodingKeys: String, CodingKey {
                case mode, threshold, scale, path
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let mode = try container.decode(String.self, forKey: .mode)
                let scale = try container.decodeIfPresent(Int.self, forKey: .scale) ?? 2
                switch mode {
                case "off":
                    self = .off
                case "threshold":
                    let value = try container.decodeIfPresent(UInt8.self, forKey: .threshold) ?? 110
                    self = .threshold(value: value, scale: max(1, scale))
                case "bitmap":
                    let path = try container.decode(String.self, forKey: .path)
                    self = .bitmap(path: path, scale: max(1, scale))
                default:
                    throw DecodingError.dataCorruptedError(
                        forKey: .mode, in: container,
                        debugDescription: "'\(mode)' is not off, threshold or bitmap"
                    )
                }
            }

            public func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .off:
                    try container.encode("off", forKey: .mode)
                case .threshold(let value, let scale):
                    try container.encode("threshold", forKey: .mode)
                    try container.encode(value, forKey: .threshold)
                    try container.encode(scale, forKey: .scale)
                case .bitmap(let path, let scale):
                    try container.encode("bitmap", forKey: .mode)
                    try container.encode(path, forKey: .path)
                    try container.encode(scale, forKey: .scale)
                }
            }

            /// Magnification, which is 1 for outline glyphs.
            public var scale: Int {
                switch self {
                case .off: return 1
                case .threshold(_, let scale), .bitmap(_, let scale): return scale
                }
            }
        }
    }

    // MARK: - Chrome

    /// Everything outside the grid.
    public struct Chrome: Codable, Equatable, Sendable {
        /// Space between the grid and the surface edge, in points.
        public var padding: Int
        /// The line between split panes.
        public var dividerColor: ThemeColor?
        public var dividerThickness: Int
        /// Drawn around the pane that has focus, so it is obvious which one
        /// the keyboard is talking to.
        public var focusBorderColor: ThemeColor?
        /// How much unfocused panes fade, 0-1. Zero leaves them untouched.
        public var unfocusedDim: Double
        public var tabs: TabBar

        public init(
            padding: Int = 8,
            dividerColor: ThemeColor? = nil,
            dividerThickness: Int = 1,
            focusBorderColor: ThemeColor? = nil,
            unfocusedDim: Double = 0,
            tabs: TabBar = TabBar()
        ) {
            self.padding = padding
            self.dividerColor = dividerColor
            self.dividerThickness = dividerThickness
            self.focusBorderColor = focusBorderColor
            self.unfocusedDim = unfocusedDim
            self.tabs = tabs
        }

        private enum CodingKeys: String, CodingKey {
            case padding, dividerColor, dividerThickness, focusBorderColor
            case unfocusedDim, tabs
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            padding = try container.decodeIfPresent(Int.self, forKey: .padding) ?? 8
            dividerColor = try container.decodeIfPresent(
                ThemeColor.self, forKey: .dividerColor)
            dividerThickness = try container.decodeIfPresent(
                Int.self, forKey: .dividerThickness) ?? 1
            focusBorderColor = try container.decodeIfPresent(
                ThemeColor.self, forKey: .focusBorderColor)
            unfocusedDim = try container.decodeIfPresent(
                Double.self, forKey: .unfocusedDim) ?? 0
            tabs = try container.decodeIfPresent(TabBar.self, forKey: .tabs) ?? TabBar()
        }

        /// The tab bar.
        ///
        /// The first chrome with enough surface area to really be designed, so
        /// it exposes shape and placement rather than only colour -- a theme
        /// should be able to make this a row of neon pills along the bottom or
        /// a quiet column of labels down the side, not just recolour one
        /// fixed widget.
        public struct TabBar: Codable, Equatable, Sendable {
            public enum Position: String, Codable, Sendable {
                case top, bottom, left, hidden
            }

            /// How the active tab is marked, on top of its background.
            public enum Indicator: String, Codable, Sendable {
                case none
                /// A line along the bar's inner edge.
                case underline
                /// The whole tab becomes a filled, rounded shape.
                case pill
                /// A pill plus an outer halo.
                case glow
            }

            public var position: Position
            /// Height of a horizontal bar, or width of a vertical one, in points.
            public var size: Int
            /// Height of each tab in a vertical bar, in points.
            ///
            /// Only meaningful when the bar runs down a side. A horizontal bar
            /// shares its width between tabs instead, and deriving a vertical
            /// tab's height from the bar's width gives 160pt-tall tabs.
            public var tabSize: Int
            public var background: ThemeColor?
            /// Fill behind tabs that are not active. Nil leaves the bar showing.
            public var inactiveBackground: ThemeColor?
            public var activeBackground: ThemeColor?
            public var activeForeground: ThemeColor?
            public var inactiveForeground: ThemeColor?
            public var borderColor: ThemeColor?
            public var indicator: Indicator
            public var indicatorColor: ThemeColor?
            public var indicatorThickness: Int
            public var cornerRadius: Int
            /// Space between tabs.
            public var gap: Int
            /// Space inside a tab, around its label.
            public var padding: Int
            public var fontSize: Double
            /// Whether to show the bar when there is only one tab.
            public var showWithSingleTab: Bool
            /// Longest a tab label may be before it is truncated.
            public var maxTitleLength: Int

            public init(
                position: Position = .top,
                size: Int = 28,
                tabSize: Int = 30,
                background: ThemeColor? = nil,
                activeBackground: ThemeColor? = nil,
                activeForeground: ThemeColor? = nil,
                inactiveForeground: ThemeColor? = nil,
                borderColor: ThemeColor? = nil,
                indicator: Indicator = .underline,
                indicatorColor: ThemeColor? = nil,
                indicatorThickness: Int = 2,
                cornerRadius: Int = 0,
                gap: Int = 1,
                padding: Int = 10,
                fontSize: Double = 11,
                showWithSingleTab: Bool = false,
                maxTitleLength: Int = 24
            ) {
                self.position = position
                self.size = size
                self.tabSize = tabSize
                self.background = background
                self.inactiveBackground = nil
                self.activeBackground = activeBackground
                self.activeForeground = activeForeground
                self.inactiveForeground = inactiveForeground
                self.borderColor = borderColor
                self.indicator = indicator
                self.indicatorColor = indicatorColor
                self.indicatorThickness = indicatorThickness
                self.cornerRadius = cornerRadius
                self.gap = gap
                self.padding = padding
                self.fontSize = fontSize
                self.showWithSingleTab = showWithSingleTab
                self.maxTitleLength = maxTitleLength
            }

            private enum CodingKeys: String, CodingKey {
                case position, size, tabSize, background, activeBackground, activeForeground
                case inactiveForeground, borderColor, indicator, indicatorColor
                case indicatorThickness, cornerRadius, gap, padding, fontSize
                case showWithSingleTab, maxTitleLength
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let defaults = TabBar()
                position = try container.decodeIfPresent(
                    Position.self, forKey: .position) ?? defaults.position
                size = try container.decodeIfPresent(Int.self, forKey: .size) ?? defaults.size
                tabSize = try container.decodeIfPresent(
                    Int.self, forKey: .tabSize) ?? defaults.tabSize
                background = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .background)
                inactiveBackground = nil
                activeBackground = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .activeBackground)
                activeForeground = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .activeForeground)
                inactiveForeground = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .inactiveForeground)
                borderColor = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .borderColor)
                indicator = try container.decodeIfPresent(
                    Indicator.self, forKey: .indicator) ?? defaults.indicator
                indicatorColor = try container.decodeIfPresent(
                    ThemeColor.self, forKey: .indicatorColor)
                indicatorThickness = try container.decodeIfPresent(
                    Int.self, forKey: .indicatorThickness) ?? defaults.indicatorThickness
                cornerRadius = try container.decodeIfPresent(
                    Int.self, forKey: .cornerRadius) ?? defaults.cornerRadius
                gap = try container.decodeIfPresent(Int.self, forKey: .gap) ?? defaults.gap
                padding = try container.decodeIfPresent(
                    Int.self, forKey: .padding) ?? defaults.padding
                fontSize = try container.decodeIfPresent(
                    Double.self, forKey: .fontSize) ?? defaults.fontSize
                showWithSingleTab = try container.decodeIfPresent(
                    Bool.self, forKey: .showWithSingleTab) ?? defaults.showWithSingleTab
                maxTitleLength = try container.decodeIfPresent(
                    Int.self, forKey: .maxTitleLength) ?? defaults.maxTitleLength
            }

            /// Whether the bar runs down a side rather than across.
            public var isVertical: Bool { position == .left }
        }
    }

    // MARK: - Effects

    public struct Effects: Codable, Equatable, Sendable {
        /// Master switch for the per-cell effect attributes.
        public var enabled: Bool
        /// Minimum contrast between text and its background. 1 disables the
        /// adjustment; above that, unreadable colour pairs a program picked
        /// get pushed apart.
        public var minimumContrast: Double
        public var recency: Recency
        /// How each semantic role is styled.
        public var roles: [Role: RoleStyle]

        public init(
            enabled: Bool = false,
            minimumContrast: Double = 1,
            recency: Recency = Recency(),
            roles: [Role: RoleStyle] = [:]
        ) {
            self.enabled = enabled
            self.minimumContrast = minimumContrast
            self.recency = recency
            self.roles = roles
        }

        private enum CodingKeys: String, CodingKey {
            case enabled, minimumContrast, recency, roles
        }

        // Codable writes a dictionary as a JSON object only for String and Int
        // keys; any other key type becomes a flat array of alternating keys and
        // values. A theme is hand-authored, so `roles` has to read as an
        // object, which means coding it through [String: RoleStyle].
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
            minimumContrast =
                try container.decodeIfPresent(Double.self, forKey: .minimumContrast) ?? 1
            recency = try container.decodeIfPresent(Recency.self, forKey: .recency) ?? Recency()

            let named = try container.decodeIfPresent(
                [String: RoleStyle].self, forKey: .roles
            ) ?? [:]
            var roles: [Role: RoleStyle] = [:]
            for (key, style) in named {
                guard let role = Role(rawValue: key) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .roles, in: container,
                        debugDescription: "'\(key)' is not a role. Known roles: "
                            + Role.allCases.map(\.rawValue).joined(separator: ", ")
                    )
                }
                roles[role] = style
            }
            self.roles = roles
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(enabled, forKey: .enabled)
            try container.encode(minimumContrast, forKey: .minimumContrast)
            try container.encode(recency, forKey: .recency)
            var named: [String: RoleStyle] = [:]
            for (role, style) in roles { named[role.rawValue] = style }
            try container.encode(named, forKey: .roles)
        }

        /// The glow that follows freshly changed cells.
        public struct Recency: Codable, Equatable, Sendable {
            /// Multiplier; 0 disables it.
            public var strength: Double
            /// How fast it fades, in inverse seconds.
            public var decay: Double

            public init(strength: Double = 0, decay: Double = 12) {
                self.strength = strength
                self.decay = decay
            }

            private enum CodingKeys: String, CodingKey { case strength, decay }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                strength = try container.decodeIfPresent(
                    Double.self, forKey: .strength) ?? 0
                decay = try container.decodeIfPresent(Double.self, forKey: .decay) ?? 12
            }
        }
    }

    /// What a cell *means*, as distinct from how a program coloured it.
    ///
    /// Roles come from OSC 133 shell integration and OSC 8 hyperlinks, so a
    /// theme can style a prompt differently from command output without the
    /// shell knowing anything about the theme. Without shell integration
    /// everything is `output`, which is why `output` should stay unstyled in
    /// a theme meant to look right everywhere.
    public enum Role: String, Codable, CaseIterable, Sendable {
        case prompt
        case input
        case output
        case hyperlink
    }

    /// How a role modifies the cells that carry it.
    public struct RoleStyle: Codable, Equatable, Sendable {
        /// Colour applied to text that has no explicit colour of its own.
        ///
        /// Deliberately not an override: a program that chose a colour meant
        /// it, and repainting it would break every tool that colours its own
        /// output. A theme decorates what the program left undecided.
        public var tint: ThemeColor?
        /// Background applied the same way.
        public var background: ThemeColor?
        /// How much the theme wants this role to stand out, 0-255. Reaches
        /// the shader as a per-cell attribute.
        public var emphasis: UInt8
        /// Constant glow, independent of the recency effect.
        public var glow: Double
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

        private enum CodingKeys: String, CodingKey {
            case tint, background, emphasis, glow, bold, underline
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            tint = try container.decodeIfPresent(ThemeColor.self, forKey: .tint)
            background = try container.decodeIfPresent(ThemeColor.self, forKey: .background)
            emphasis = try container.decodeIfPresent(UInt8.self, forKey: .emphasis) ?? 0
            glow = try container.decodeIfPresent(Double.self, forKey: .glow) ?? 0
            bold = try container.decodeIfPresent(Bool.self, forKey: .bold)
            underline = try container.decodeIfPresent(Bool.self, forKey: .underline)
        }
    }
}

// MARK: - Loading

extension Theme {
    public enum LoadError: Error, CustomStringConvertible {
        case unreadable(String)
        case malformed(String, underlying: any Error)

        public var description: String {
            switch self {
            case .unreadable(let path):
                return "could not read theme at \(path)"
            case .malformed(let path, let underlying):
                return "\(path) is not a valid theme: \(underlying)"
            }
        }
    }

    public static func load(contentsOf path: String) throws -> Theme {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw LoadError.unreadable(path)
        }
        do {
            return try JSONDecoder().decode(Theme.self, from: data)
        } catch {
            throw LoadError.malformed(path, underlying: error)
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
