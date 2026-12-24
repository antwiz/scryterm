import AppKit
import TTYTheme

/// A section of the side panel as a pane beside the terminals.
///
/// It is the section itself, moved: the same view over the same source, so
/// nothing is read or polled twice. Closing the pane puts it back in the
/// panel. It is a leaf of its tab's tree like any other, so it is dragged,
/// swapped and resized as they are, but it never has the keyboard.
@MainActor
final class SectionPane: NSView {
    /// A directory bar's, so the two line up across panes.
    static let headerHeight = DirectoryBarView.height

    let section: ChangesView.Section
    /// The section's own view, while it is here.
    let content: NSView
    /// The header was pressed at a point in the window and has begun to move.
    var onDrag: ((_ from: CGPoint) -> Void)?

    private weak var owner: ChangesView?
    private var press = DragPress()
    private var isOverClose = false { didSet { if isOverClose != oldValue { setNeedsDisplay(header) } } }
    private var tracking: NSTrackingArea?
    /// What the header last said, so a beat that changes nothing draws
    /// nothing.
    private var said: Header?
    private var empty: String? {
        didSet {
            guard empty != oldValue else { return }
            content.isHidden = empty != nil
            needsDisplay = true
        }
    }

    /// What a header says, compared to tell whether it has to be redrawn.
    private struct Header: Equatable {
        var badge: String?
        var folder: String?
        var mark: SectionMark
    }

    init(_ section: ChangesView.Section, content: NSView, owner: ChangesView) {
        self.section = section
        self.content = content
        self.owner = owner
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(content)
        content.isHidden = false
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(section.name)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    /// Whether it can be seen -- its tab is in front -- which is the only
    /// time its source runs.
    var isShowing: Bool { window != nil && !isHiddenOrHasHiddenAncestor }

    override func viewDidHide() {
        super.viewDidHide()
        owner?.syncSections()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        owner?.syncSections()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        owner?.syncSections()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard content.superview === self else { return }
        content.frame = CGRect(
            x: 0, y: Self.headerHeight, width: bounds.width, height: max(0, bounds.height - Self.headerHeight))
    }

    /// Re-reads what the header says and whether there is anything under it.
    func refresh() {
        guard let owner else { return }
        let now = Header(
            badge: owner.bodies[section]?.badge, folder: owner.folderName(for: section), mark: owner.mark(of: section))
        if now != said {
            said = now
            setNeedsDisplay(header)
        }
        empty = owner.hasContent(section) ? nil : section.nothing
    }

    var header: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight) }
    var closeButton: CGRect { owner?.separateButton(in: header) ?? .zero }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let palette = ChangesView.Palette(owner.themeStorage ?? .defaults)
        palette.panel.setFill()
        bounds.fill()
        owner.drawSectionHeader(section, in: header, palette, as: .pane(isOverClose: isOverClose))
        guard let empty else { return }
        let text = NSAttributedString(
            string: empty,
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.ink(0.5)])
        let size = text.size()
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
    }

    // MARK: - Mouse

    // A press the section has no use for arrives here as well, so each of
    // these asks whether it was on the header.

    override func mouseDown(with event: NSEvent) {
        guard header.contains(convert(event.locationInWindow, from: nil)) else { return }
        press.down(event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let start = press.begins(event) { onDrag?(start) }
    }

    override func mouseUp(with event: NSEvent) {
        guard press.up(), closeButton.contains(convert(event.locationInWindow, from: nil)) else { return }
        putBack()
    }

    /// Closes the pane, which puts the section back in the panel.
    func putBack() { owner?.putBack(section) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: header, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        isOverClose = closeButton.contains(convert(event.locationInWindow, from: nil))
        toolTip = isOverClose ? "Return \(section.name) to the side panel" : nil
    }

    override func mouseExited(with event: NSEvent) {
        isOverClose = false
        toolTip = nil
    }
}

extension ChangesView.Section {
    /// What the menus call it.
    public var name: String {
        switch self {
        case .files: "Files"
        case .worktrees: "Worktrees"
        case .ci: "CI"
        case .running: "Running"
        case .containers: "Containers"
        case .jobs: "Scheduled"
        case .history: "History"
        case .changes: "Changes"
        }
    }

    /// What its pane says with nothing in it.
    var nothing: String {
        switch self {
        case .files: "No folder"
        case .worktrees: "No linked worktrees"
        case .ci: "No CI for this folder"
        case .running: "No servers running"
        case .containers: "No containers"
        case .jobs: "No scheduled jobs"
        case .history: "No commits"
        case .changes: "Not in a repository"
        }
    }
}
