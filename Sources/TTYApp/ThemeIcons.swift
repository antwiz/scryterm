import AppKit
import TTYTheme

/// A theme's icon sheet, ready to draw from: the parts it redraws, each as
/// the rows of keys it was written with, and its palette.
///
/// Drawing goes through `PixelArt.draw` like the built-in art, from the keys
/// rather than a rasterized image, because some keys have a role the app
/// colours (`IconPart.roles`): a server's lights, a commit's body, a mark's
/// state. A part the sheet lacks comes back nil and the caller draws its
/// built-in, so a sheet redraws as much or as little as it likes. A set of
/// status symbols the user chose goes over the sheet's marks.
@MainActor
struct ThemeIcons {
    /// Each part's frames.
    private let parts: [IconPart: [[String]]]
    private let palette: [Character: NSColor]

    init?(_ theme: ResolvedTheme) { self.init(theme.icons, symbols: theme.symbols) }

    init?(_ path: String?, symbols: StatusSymbolChoice = .init()) {
        var parts: [IconPart: [[String]]] = [:]
        let sheet = path.flatMap { SpriteSheets.load($0)?.sheet }
        for (name, animation) in sheet?.animations ?? [:] {
            guard let part = IconPart(rawValue: name), !animation.rows.isEmpty else { continue }
            // Too large for its room, it would overlap its row or its
            // neighbour's lane; the built-in is drawn instead.
            let most = part.maxSize
            guard animation.width <= most.width, animation.height <= most.height else {
                NSLog("icons \(path ?? ""): '\(name)' is larger than \(most.width)x\(most.height)")
                continue
            }
            parts[part] = animation.rows
        }
        for part in StatusSymbols.parts {
            if let frames = symbols.frames(part) { parts[part] = frames }
        }
        guard !parts.isEmpty else { return nil }
        self.parts = parts
        palette = (sheet?.colors ?? [:]).mapValues {
            NSColor(
                srgbRed: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 1)
        }
    }

    private func frames(_ part: IconPart) -> [[String]]? {
        parts[part] ?? part.fallback.flatMap { parts[$0] }
    }

    /// Whether the sheet draws `part` itself, or through its fallback.
    func has(_ part: IconPart) -> Bool { frames(part) != nil }

    /// Whether the sheet draws `part` itself, not through its fallback.
    func drawsOwn(_ part: IconPart) -> Bool { parts[part] != nil }

    /// A part's rows: its first frame, or for a stepped part the frame
    /// `fraction` of the way through its frames.
    func rows(_ part: IconPart, fraction: Double = 0) -> [String]? {
        guard let frames = frames(part) else { return nil }
        let count = frames.count
        let index = Int((fraction - fraction.rounded(.down)) * Double(count)) % count
        return frames[index]
    }

    /// A stepped part's rows at a step that counts up for ever, as a
    /// spinner's phase does.
    func rows(_ part: IconPart, step: Int) -> [String]? {
        guard let frames = frames(part) else { return nil }
        return frames[((step % frames.count) + frames.count) % frames.count]
    }

    /// Every frame of a part.
    func allFrames(_ part: IconPart) -> [[String]]? { frames(part) }

    /// The colours to draw a part with: the app's for the keys it colours,
    /// the sheet's for every other.
    func colours(_ part: IconPart, roles: [Character: NSColor]) -> [Character: NSColor] {
        var colours = palette
        for key in part.roles { colours[key] = roles[key] }
        return colours
    }

    /// A mark's colours: each tone key at its strength of `tint`.
    static func tones(_ tint: NSColor) -> [Character: NSColor] {
        IconPart.toneKeys.mapValues { tint.withAlphaComponent(tint.alphaComponent * CGFloat($0)) }
    }
}
