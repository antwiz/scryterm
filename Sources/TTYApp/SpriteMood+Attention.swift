import TTYAttention
import TTYTheme

extension SpriteMood {
    /// A theme's name for what attention calls a pane's mood. The two are
    /// kept apart because a theme depends on nothing, attention included.
    init(_ mood: PaneAttention.Mood) {
        self = SpriteMood(rawValue: mood.rawValue) ?? .idle
    }
}

extension PaneAttention.Progress {
    /// How far along, for a sprite that tracks it; nil when there is no
    /// fraction to show.
    var fraction: Double? {
        switch self {
        case .fraction(let value): value
        case .failed(let value), .paused(let value): value
        case .indeterminate: nil
        }
    }
}
