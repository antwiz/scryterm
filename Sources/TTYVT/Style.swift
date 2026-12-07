import GhosttyVt

/// Names for the attributes `GhosttyStyle` packs into one flags word. The
/// header's masks are cast macros, which do not reach Swift, so the bits are
/// written out here; `styleFlagsMatchTheLibrary` checks each against what the
/// library sets.
extension GhosttyStyle {
    public var isBold: Bool { flags & (1 << 0) != 0 }
    public var isItalic: Bool { flags & (1 << 1) != 0 }
    public var isFaint: Bool { flags & (1 << 2) != 0 }
    public var isBlinking: Bool { flags & (1 << 3) != 0 }
    public var isInverse: Bool { flags & (1 << 4) != 0 }
    public var isInvisible: Bool { flags & (1 << 5) != 0 }
    public var isStruckThrough: Bool { flags & (1 << 6) != 0 }
    public var isOverlined: Bool { flags & (1 << 7) != 0 }

    /// Which underline, as a `GhosttySgrUnderline` value; 0 is none.
    public var underlineStyle: Int { Int((flags >> 8) & 0x7) }
}

extension GhosttyStyleColor {
    /// The colour when it was given as RGB, rather than from the palette or
    /// not at all.
    public var rgb: GhosttyColorRgb? {
        UInt32(tag) == UInt32(GHOSTTY_STYLE_COLOR_RGB.rawValue) ? value.rgb : nil
    }
}
