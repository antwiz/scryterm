import AppKit

/// Small pixel drawings for the side panel: a container as a shipping box,
/// a dev server as a server. Each is a map of characters, a palette, and an
/// art pixel snapped to whole device pixels so the drawing stays crisp.
enum PixelArt {
    /// A shipping box seen side on: corrugated ribs, a door at the right
    /// with its handles, and feet. A container, not anyone's logo.
    static let crate = [
        "aaaaaaaaaaaaaaaa",
        "adddddddddddddda",
        "acbcbcbcbcbeebea",
        "acbcbcbcbcbeebea",
        "acbcbcbcbcbeefea",
        "acbcbcbcbcbeefea",
        "acbcbcbcbcbeebea",
        "acbcbcbcbcbeebea",
        "abbbbbbbbbbbbbba",
        "aaaaaaaaaaaaaaaa",
        ".aa..........aa.",
    ]

    /// The same box half stacked: a container still starting.
    static let crateStarting: [String] = crate.enumerated().map { index, row in
        index < 5 ? String(row.map { "bcdef".contains($0) ? "." : $0 }) : row
    }

    /// A small server: a case with three bays, a light and a drive slot in
    /// each. The lights are drawn separately, in the server's state.
    static let tower = [
        "aaaaaaaaaaaa",
        "abbbbbbbbbba",
        "abccccccccba",
        "abc.cdddddba",
        "abccccccccba",
        "abbbbbbbbbba",
        "abccccccccba",
        "abc.cdddddba",
        "abccccccccba",
        "abbbbbbbbbba",
        "abccccccccba",
        "abc.cdddddba",
        "abccccccccba",
        "abbbbbbbbbba",
        "aaaaaaaaaaaa",
        ".aa......aa.",
    ]

    /// Where the tower's lights sit, in art pixels: one per bay.
    static let towerLights = [(3, 3), (3, 7), (3, 11)]

    enum Ramp { case blue, red, grey }

    /// The box's colours: the engine's blue while it runs, red while it
    /// fails, grey once stopped.
    static func crateColours(_ ramp: Ramp) -> [Character: NSColor] {
        func c(_ hex: UInt32) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        switch ramp {
        case .blue:
            return [
                "a": c(0x1e3a8a), "b": c(0x2563eb), "c": c(0x3b82f6), "d": c(0x93c5fd), "e": c(0x1d4ed8),
                "f": c(0xbfdbfe),
            ]
        case .red:
            return [
                "a": c(0x7f1d1d), "b": c(0xb91c1c), "c": c(0xef4444), "d": c(0xfca5a5), "e": c(0x991b1b),
                "f": c(0xfecaca),
            ]
        case .grey:
            return [
                "a": c(0x2a2738), "b": c(0x3a3550), "c": c(0x4a4660), "d": c(0x6a6680), "e": c(0x34304a),
                "f": c(0x7a7690),
            ]
        }
    }

    /// The server's case, in the theme's ink so it sits on any page.
    static func towerColours(ink: NSColor, paper: NSColor) -> [Character: NSColor] {
        func mix(_ fraction: CGFloat) -> NSColor { paper.blended(withFraction: fraction, of: ink) ?? ink }
        return ["a": mix(0.18), "b": mix(0.34), "c": mix(0.5), "d": mix(0.12)]
    }

    /// An art pixel as near `wanted` points as whole device pixels allow.
    static func pixel(_ wanted: CGFloat, scale: CGFloat) -> CGFloat {
        max(1, (wanted * scale).rounded()) / scale
    }

    static func size(of rows: [String], pixel: CGFloat) -> CGSize {
        CGSize(width: CGFloat(rows.map(\.count).max() ?? 0) * pixel, height: CGFloat(rows.count) * pixel)
    }

    static func draw(_ rows: [String], colours: [Character: NSColor], at origin: CGPoint, pixel: CGFloat) {
        for (y, row) in rows.enumerated() {
            for (x, character) in row.enumerated() {
                guard let colour = colours[character] else { continue }
                colour.setFill()
                CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel, width: pixel, height: pixel)
                    .fill()
            }
        }
    }
}
