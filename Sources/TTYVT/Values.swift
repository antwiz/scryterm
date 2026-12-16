internal import GhosttyVt

// The values the wrapper hands out. Each is a Swift type converted from the C
// struct at the boundary, so no other module names a libghostty-vt type and a
// pin bump that moves one breaks this target alone. They are plain structs
// with stored properties: a module reading one gets a field, not a call.

/// A colour as the terminal holds it: eight bits a channel, no alpha.
public struct RGB: Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(_ value: GhosttyColorRgb) {
        self.init(r: value.r, g: value.g, b: value.b)
    }

    var c: GhosttyColorRgb { GhosttyColorRgb(r: r, g: g, b: b) }
}

/// How a cell was styled: the attributes and colours a program chose, before
/// the palette resolves them.
public struct CellStyle: Sendable, Equatable {
    /// A colour as a program gave it.
    public enum Color: Sendable, Equatable {
        /// An index into the 256-colour palette, looked up per frame.
        case palette(UInt8)
        case rgb(RGB)
    }

    public enum Underline: Sendable, Equatable {
        case single, double, curly, dotted, dashed
    }

    public var foreground: Color?
    public var background: Color?
    public var underlineColor: Color?
    public var underline: Underline?
    public var isBold: Bool
    public var isItalic: Bool
    public var isFaint: Bool
    public var isBlinking: Bool
    public var isInverse: Bool
    public var isInvisible: Bool
    public var isStruckThrough: Bool
    public var isOverlined: Bool

    init(_ style: GhosttyStyle) {
        foreground = Color(style.fg_color)
        background = Color(style.bg_color)
        underlineColor = Color(style.underline_color)
        // The header's flag masks are cast macros, which do not reach Swift,
        // so the bits are written out here; `styleFlagsMatchTheLibrary`
        // checks each against what the library sets.
        let flags = style.flags
        isBold = flags & (1 << 0) != 0
        isItalic = flags & (1 << 1) != 0
        isFaint = flags & (1 << 2) != 0
        isBlinking = flags & (1 << 3) != 0
        isInverse = flags & (1 << 4) != 0
        isInvisible = flags & (1 << 5) != 0
        isStruckThrough = flags & (1 << 6) != 0
        isOverlined = flags & (1 << 7) != 0
        underline =
            switch GhosttySgrUnderline(rawValue: UInt32((flags >> 8) & 0x7)) {
            case GHOSTTY_SGR_UNDERLINE_SINGLE: .single
            case GHOSTTY_SGR_UNDERLINE_DOUBLE: .double
            case GHOSTTY_SGR_UNDERLINE_CURLY: .curly
            case GHOSTTY_SGR_UNDERLINE_DOTTED: .dotted
            case GHOSTTY_SGR_UNDERLINE_DASHED: .dashed
            default: nil
            }
    }
}

extension CellStyle.Color {
    init?(_ color: GhosttyStyleColor) {
        // The tag is a byte in the struct, not the enum type.
        switch UInt32(color.tag) {
        case GHOSTTY_STYLE_COLOR_PALETTE.rawValue: self = .palette(color.value.palette)
        case GHOSTTY_STYLE_COLOR_RGB.rawValue: self = .rgb(RGB(color.value.rgb))
        default: return nil
        }
    }

    /// The colour when it was given as RGB, rather than from the palette.
    public var rgb: RGB? {
        if case .rgb(let rgb) = self { return rgb }
        return nil
    }
}

extension RenderState {
    /// The frame's default colours and its 256-colour palette.
    public struct Colors: Sendable {
        public var background: RGB
        public var foreground: RGB
        /// The cursor's colour, when the theme or a program set one.
        public var cursor: RGB?
        /// Always 256 entries.
        public var palette: [RGB]

        init(_ value: GhosttyRenderStateColors) {
            background = RGB(value.background)
            foreground = RGB(value.foreground)
            cursor = value.cursor_has_value ? RGB(value.cursor) : nil
            palette = withUnsafeBytes(of: value.palette) { bytes in
                bytes.bindMemory(to: GhosttyColorRgb.self).map(RGB.init)
            }
        }
    }

    /// Where the cursor is and how it looks.
    public struct Cursor: Sendable, Equatable {
        public enum Shape: Sendable, Equatable {
            case block, blockHollow, bar, underline
        }

        public var shape: Shape
        public var isVisible: Bool
        public var isBlinking: Bool
        /// The program is reading a password: echo is off at a prompt.
        public var isPasswordInput: Bool
        /// The cursor's cell in the viewport, or nil when it is outside it --
        /// scrolled back past, say.
        public var column: Int?
        public var row: Int?
        /// The cursor sits on the tail of a wide character, whose glyph
        /// belongs to the cell before.
        public var isOnWideTail: Bool

        init(_ value: GhosttyRenderStateCursor) {
            shape =
                switch value.visual_style {
                case GHOSTTY_CURSOR_STYLE_BAR: .bar
                case GHOSTTY_CURSOR_STYLE_UNDERLINE: .underline
                case GHOSTTY_CURSOR_STYLE_BLOCK_HOLLOW: .blockHollow
                default: .block
                }
            isVisible = value.visible
            isBlinking = value.blinking
            isPasswordInput = value.password_input
            column = value.viewport_has_value ? Int(value.viewport_x) : nil
            row = value.viewport_has_value ? Int(value.viewport_y) : nil
            isOnWideTail = value.wide_tail
        }
    }

    /// Identity that follows a row's content as the screen scrolls. A
    /// zeroed id is never a row.
    public struct RowID: Hashable, Sendable {
        public let low: UInt64
        public let high: UInt64

        public init(low: UInt64, high: UInt64) {
            self.low = low
            self.high = high
        }

        init(_ value: GhosttyRenderStateRowId) {
            self.init(low: value.bits.0, high: value.bits.1)
        }

        public var isValid: Bool { low != 0 || high != 0 }
    }
}
