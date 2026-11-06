import TTYTheme

/// Cmd-plus and Cmd-minus: a font size laid over whatever the theme and the
/// settings chose, for the session only.
///
/// A step rather than a size, so reloading or switching the theme keeps the
/// zoom relative to the new theme's own size instead of pinning one number.
/// Nothing is saved: a size to keep belongs in `font-size`.
public struct FontZoom: Equatable, Sendable {
    public private(set) var steps = 0

    /// Points per step. Whole points, so text stays on the pixel grid.
    static let step = 1.0
    static let smallest = 6.0
    static let largest = 72.0

    public init() {}

    public var isZoomed: Bool { steps != 0 }

    public mutating func bigger(than theme: ResolvedTheme) {
        if size(for: theme, steps: steps + 1) > size(for: theme, steps: steps) { steps += 1 }
    }

    public mutating func smaller(than theme: ResolvedTheme) {
        if size(for: theme, steps: steps - 1) < size(for: theme, steps: steps) { steps -= 1 }
    }

    public mutating func reset() { steps = 0 }

    /// `theme` at the zoomed size.
    public func applied(to theme: ResolvedTheme) -> ResolvedTheme {
        guard isZoomed else { return theme }
        var zoomed = theme
        zoomed.fontSize = size(for: theme, steps: steps)
        return zoomed
    }

    // Clamped, so a step past either end changes nothing and is not counted:
    // otherwise five presses past the smallest size would take five back.
    private func size(for theme: ResolvedTheme, steps: Int) -> Double {
        min(max(theme.fontSize + Double(steps) * Self.step, Self.smallest), Self.largest)
    }
}
