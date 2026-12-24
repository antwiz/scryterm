import AppKit
import TTYAttention
import TTYTheme

/// A section of the side panel in a window of its own.
///
/// It is the section itself, moved: the same view over the same source, so
/// nothing is read or polled twice. Closing the window puts it back in the
/// panel. It goes on following the terminal window it came from, and goes
/// when that window does.
@MainActor
final class SectionWindow: NSObject, NSWindowDelegate {
    let section: ChangesView.Section
    /// The section's own view, while it is here.
    let view: NSView
    let panel: SectionPanel
    private let content: SectionContentView
    private weak var owner: ChangesView?

    /// Whether any of it can be seen, which is the only time its source runs.
    private(set) var isShowing = true

    /// Where each section's window was last, so one opened again is where
    /// it was left. For as long as the app runs.
    private static var places: [ChangesView.Section: CGRect] = [:]

    init(_ section: ChangesView.Section, view: NSView, owner: ChangesView) {
        self.section = section
        self.view = view
        self.owner = owner
        let size =
            switch section {
            case .files: CGSize(width: 320, height: 520)
            case .changes, .history: CGSize(width: 380, height: 560)
            default: CGSize(width: 380, height: 360)
            }
        panel = SectionPanel(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        content = SectionContentView(view)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // Clicking a file or a build leaves the keyboard in the terminal.
        panel.becomesKeyOnlyIfNeeded = true
        panel.titlebarAppearsTransparent = true
        panel.collectionBehavior = .fullScreenAuxiliary
        panel.contentMinSize = CGSize(width: 220, height: 140)
        panel.terminal = owner.window
        panel.contentView = content
        panel.delegate = self
    }

    /// Opens it out of `start`, where the section was on screen, to a place
    /// beside its terminal window.
    func open(from start: CGRect?, theme: ResolvedTheme) {
        apply(theme)
        refresh()
        let end = place(from: start)
        guard let start, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(end, display: true)
            return panel.orderFront(nil)
        }
        panel.setFrame(start, display: true)
        panel.alphaValue = 0.4
        panel.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func place(from start: CGRect?) -> CGRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        if let last = Self.places[section], screens.contains(where: { $0.intersects(last) }) { return last }
        let terminal = panel.terminal?.frame ?? .zero
        let screen = (panel.terminal?.screen ?? NSScreen.main)?.visibleFrame ?? terminal
        var frame = panel.frame
        let others = CGFloat(max(0, (owner?.windows.count ?? 1) - 1))
        let gap: CGFloat = 12
        if terminal.maxX + gap + frame.width <= screen.maxX {
            frame.origin.x = terminal.maxX + gap
        } else if terminal.minX - gap - frame.width >= screen.minX {
            frame.origin.x = terminal.minX - gap - frame.width
        } else {
            // No room either side: over the panel, but plainly off it.
            frame.origin.x = (start?.minX ?? terminal.maxX - frame.width) - 40
        }
        // Each a title bar further down and in, so none hides another.
        frame.origin.x += 28 * others
        frame.origin.y = terminal.maxY - frame.height - 28 * others
        frame.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
        frame.origin.y = min(max(frame.minY, screen.minY), max(screen.minY, screen.maxY - frame.height))
        return frame
    }

    func bringForward() { panel.orderFront(nil) }

    func apply(_ theme: ResolvedTheme) {
        let palette = ChangesView.Palette(theme)
        content.palette = palette
        let paper = palette.panel.usingColorSpace(.sRGB) ?? .black
        panel.backgroundColor = paper
        let isDark = paper.redComponent * 0.3 + paper.greenComponent * 0.59 + paper.blueComponent * 0.11 < 0.5
        panel.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    /// The title, and under it what the section's header would have said:
    /// a window of its own must not hide that the build failed.
    func refresh() {
        guard let owner else { return }
        let title = owner.title(of: section)
        if panel.title != title { panel.title = title }
        let mark = owner.mark(of: section)
        let state: String? =
            switch mark.state {
            case .failed: "Failed"
            case .waiting: "Waiting"
            case .working: "Working"
            case .done, .idle: nil
            }
        let folder = (owner.controller.root ?? owner.files.root).map { ($0 as NSString).lastPathComponent }
        // A branch is often named as its folder is; once is enough.
        var words: [String] = []
        for case let word? in [
            folder.map({ Untrusted.text($0, limit: 60) }), owner.bodies[section]?.badge, state, mark.label,
        ] where !word.isEmpty && !words.contains(word) {
            words.append(word)
        }
        let subtitle = words.joined(separator: " · ")
        if panel.subtitle != subtitle { panel.subtitle = subtitle }
        content.empty = owner.hasContent(section) ? nil : section.nothing
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        let showing = panel.occlusionState.contains(.visible)
        guard showing != isShowing else { return }
        isShowing = showing
        owner?.syncSections()
    }

    func windowWillClose(_ notification: Notification) {
        Self.places[section] = panel.frame
        owner?.windowClosed(section)
    }
}

/// Never the main window, so the menus go on acting on the terminal.
final class SectionPanel: NSPanel {
    /// The window it was separated from.
    weak var terminal: NSWindow?

    override var canBecomeMain: Bool { false }

    /// Cmd-W closes what it is pressed in, not a pane in another window.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.charactersIgnoringModifiers == "w",
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The panel's page behind a section, and a line for one with nothing in it.
@MainActor
final class SectionContentView: NSView {
    private let section: NSView
    var palette = ChangesView.Palette(.defaults) { didSet { needsDisplay = true } }
    var empty: String? {
        didSet {
            guard empty != oldValue else { return }
            section.isHidden = empty != nil
            needsDisplay = true
        }
    }

    init(_ section: NSView) {
        self.section = section
        super.init(frame: .zero)
        addSubview(section)
        section.isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if section.superview === self { section.frame = bounds }
    }

    override func draw(_ dirtyRect: NSRect) {
        palette.panel.setFill()
        bounds.fill()
        guard let empty else { return }
        let text = NSAttributedString(
            string: empty,
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: palette.ink(0.5)])
        let size = text.size()
        text.draw(at: CGPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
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

    /// What its window says with nothing in it.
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

extension NSView {
    /// When a section answers the pointer. In the panel, while its window
    /// has the keyboard; in a window of its own, which never takes the
    /// keyboard, while the app is in front.
    var hoversWhile: NSTrackingArea.Options { window is SectionPanel ? .activeInActiveApp : .activeInKeyWindow }
}
