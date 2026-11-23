import AppKit
import TTYAttention
import TTYTheme

/// A section of the side panel below the tree: CI, Running, Containers.
///
/// The panel owns the column -- headers, order, who gets how much height --
/// and a body owns its content and its source. Two switches, kept apart
/// because they cost different amounts:
///
/// - `isActive`: the panel is on screen. A body may do its cheap
///   detection (is there a CI here, does an engine answer), which decides
///   whether its section is drawn at all.
/// - `isExpanded`: its section is open. Only then does it fetch, poll or
///   stream; a collapsed section keeps nothing running but detection.
@MainActor
protocol PanelBody: AnyObject {
    var view: NSView { get }
    /// The section's name in its header.
    var title: String { get }
    /// A word after the title -- the CI system, the container engine --
    /// already through `Untrusted.text` where it came from outside.
    var badge: String? { get }
    /// A section with nothing to say is not drawn at all.
    var hasContent: Bool { get }
    /// The height it wants when open. The panel caps it.
    var preferredHeight: CGFloat { get }
    /// What its header shows, open or collapsed: collapsing hides detail,
    /// never status.
    var mark: SectionMark { get }
    var isActive: Bool { get set }
    var isExpanded: Bool { get set }
    /// Asks the panel to lay out and redraw: content, mark or height moved.
    var onChange: (() -> Void)? { get set }
    func apply(_ theme: ResolvedTheme)
    /// The focused pane's directory, and the repository it is in.
    func follow(directory: String?, repository: String?)
}

/// What a section's header carries at its right edge, from the shared
/// state vocabulary: a state mark, a short label, an agent's swatch or the
/// bar of lines added against removed.
struct SectionMark: Equatable {
    var state: PaneAttention.Mood = .idle
    var label: String?
    var swatch: NSColor?
    var bar: (added: Int, removed: Int)?

    static let none = SectionMark()

    static func == (a: SectionMark, b: SectionMark) -> Bool {
        a.state == b.state && a.label == b.label && a.swatch == b.swatch
            && a.bar?.added == b.bar?.added && a.bar?.removed == b.bar?.removed
    }
}
