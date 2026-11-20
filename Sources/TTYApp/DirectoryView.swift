import AppKit
import TTYAttention
import TTYChanges
import TTYTheme

/// Keeps the directory viewer's folders read: the focused pane's directory,
/// and whichever folders under it are open.
///
/// Folders are read off the main thread, so a slow disk or a network mount
/// never stalls typing, and re-read only when FSEvents says their names
/// changed. Nothing is watched while the viewer is closed.
@MainActor
final class DirectoryController {
    private(set) var tree: DirectoryTree?
    var onUpdate: (() -> Void)?

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                watch()
                // Whatever changed while closed went unwatched.
                if let tree { read(tree.visibleFolders) }
            } else {
                watcher?.stop()
                watcher = nil
            }
        }
    }

    private var watcher: DirectoryWatcher?
    private let queue = DispatchQueue(label: "scry.directory", qos: .userInitiated)
    /// Real paths by directory: a pane's directory is followed every beat.
    private var realPaths: [String: String] = [:]
    /// Trees left behind, so going back to a folder finds the ones the
    /// user opened in it still open.
    private var earlier: [String: DirectoryTree] = [:]

    func follow(directory: String?) {
        let root = directory.map { directory in
            if let known = realPaths[directory] { return known }
            if realPaths.count > 64 { realPaths.removeAll() }
            // FSEvents speaks real paths, so folders are keyed by them.
            let real = RepositoryWatcher.realPath(directory)
            realPaths[directory] = real
            return real
        }
        guard root != tree?.root else { return }
        if let tree {
            if earlier.count > 16 { earlier.removeAll() }
            var kept = tree
            kept.prune()
            earlier[tree.root] = kept
        }
        tree = root.map { earlier.removeValue(forKey: $0) ?? DirectoryTree(root: $0) }
        watcher?.stop()
        watcher = nil
        onUpdate?()
        guard let tree else { return }
        if isActive {
            watch()
            read(tree.visibleFolders)
        }
    }

    /// Opens or closes a folder, reading it if it has not been.
    func toggle(_ path: String) {
        guard tree != nil else { return }
        if tree!.toggle(path) { read([path]) }
        onUpdate?()
    }

    private func watch() {
        guard isActive, let root = tree?.root else { return }
        watcher = DirectoryWatcher.watch(root: root, queue: queue) { [weak self] change in
            Task { @MainActor in self?.changed(change) }
        }
    }

    private func changed(_ change: DirectoryWatcher.Change) {
        guard let tree else { return }
        let shown = tree.visibleFolders
        switch change {
        case .everything:
            read(shown)
        case .folders(let folders):
            read(shown.filter(folders.contains))
        }
    }

    private func read(_ folders: [String]) {
        guard let root = tree?.root, !folders.isEmpty else { return }
        queue.async { [weak self] in
            let listings = folders.map { ($0, DirectoryListing.read($0)) }
            Task { @MainActor in self?.finish(listings, root: root) }
        }
    }

    private func finish(_ listings: [(String, DirectoryListing)], root: String) {
        // The viewer moved to another folder while this one was read.
        guard tree?.root == root else { return }
        var changed = false
        for (path, listing) in listings where tree?.listings[path] != listing {
            tree?.set(listing, for: path)
            changed = true
        }
        if changed { onUpdate?() }
    }
}

/// A panel beside the panes listing the focused pane's directory as a file
/// tree: folders open in place, a double click opens a file, and the
/// context menu reveals, copies or types a path into the pane.
///
/// It follows the pane's directory as the shell moves, so it is always
/// "here"; it is a viewer, not a file manager, and moves, renames and
/// deletes nothing.
@MainActor
public final class DirectoryView: NSView, NSDraggingSource {
    public static let width: CGFloat = 260

    let controller = DirectoryController()

    /// Asked to type a path into the focused pane.
    public var onInsert: ((_ path: String) -> Void)?

    private var theme: ResolvedTheme?
    private var hovered: String?
    private var selected: String?
    private var firstRow = 0
    private var wheel: CGFloat = 0
    private var rows: [(rect: CGRect, entry: DirectoryEntry)] = []
    private var tracking: NSTrackingArea?
    private var pressed: (entry: DirectoryEntry, at: CGPoint)?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        controller.onUpdate = { [weak self] in self?.changed() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // In a titlebar-less window the panel would otherwise drag the window.
    public override var mouseDownCanMoveWindow: Bool { false }

    /// Whether the viewer is on screen, which is the only time it watches.
    var isActive: Bool {
        get { controller.isActive }
        set { controller.isActive = newValue }
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        needsDisplay = true
    }

    func follow(directory: String?) {
        controller.follow(directory: directory)
    }

    /// The folder shown, for tests and the title.
    var root: String? { controller.tree?.root }

    private var lastRoot: String?

    private func changed() {
        if controller.tree?.root != lastRoot {
            lastRoot = controller.tree?.root
            firstRow = 0
            selected = nil
        }
        needsDisplay = true
    }

    // MARK: - Layout

    private let pad: CGFloat = 14
    private let headerHeight: CGFloat = 46
    private let rowHeight: CGFloat = 22
    private let indentStep: CGFloat = 12

    private var listArea: CGRect {
        CGRect(
            x: pad, y: headerHeight + 6, width: bounds.width - pad * 2,
            height: max(0, bounds.height - headerHeight - 12))
    }

    // MARK: - Drawing

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }

    private func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        if let family = theme?.tabs.fontFamily,
            let font = NSFontManager.shared.font(
                withFamily: family, traits: weight >= .semibold ? .boldFontMask : [],
                weight: 5, size: size)
        {
            return font
        }
        return .systemFont(ofSize: size, weight: weight)
    }

    @discardableResult
    private func text(
        _ string: String, _ font: NSFont, _ colour: NSColor, at point: CGPoint, width: CGFloat,
        truncation: NSLineBreakMode = .byTruncatingTail
    ) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = truncation
        let attributed = NSAttributedString(
            string: string, attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: style])
        let size = attributed.size()
        let shown = max(0, min(ceil(size.width), width))
        attributed.draw(
            with: CGRect(x: point.x, y: point.y, width: shown + 1, height: ceil(size.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return shown
    }

    public override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        p.ink(0.10).setFill()
        CGRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        rows = []

        guard let tree = controller.tree else {
            drawEmpty("No folder to show", p)
            return
        }
        drawHeader(root: tree.root, p)
        guard let listing = tree.listings[tree.root] else { return }
        if listing.unreadable { return drawEmpty("This folder can’t be read", p) }
        if listing.entries.isEmpty { return drawEmpty("Empty folder", p) }

        let all = tree.rows
        let area = listArea
        let fitting = max(1, Int(area.height / rowHeight))
        firstRow = min(max(0, firstRow), max(0, all.count - fitting))
        for (offset, row) in all.dropFirst(firstRow).prefix(fitting).enumerated() {
            let rect = CGRect(
                x: area.minX, y: area.minY + CGFloat(offset) * rowHeight, width: area.width, height: rowHeight)
            switch row {
            case .entry(let entry, let depth):
                rows.append((rect, entry))
                drawRow(entry, depth: depth, open: tree.isExpanded(entry.path), in: rect, p)
            case .more(let count, let depth):
                let x = rect.minX + indent(depth, rect) + 14
                text(
                    "\(count.formatted()) more", font(11), p.ink(0.38), at: CGPoint(x: x, y: rect.minY + 3.5),
                    width: rect.maxX - x)
            }
        }

        if all.count > fitting {
            let track = CGRect(x: bounds.width - 5, y: area.minY, width: 2, height: CGFloat(fitting) * rowHeight)
            let thumbHeight = max(16, track.height * CGFloat(fitting) / CGFloat(all.count))
            let thumbY = track.minY + (track.height - thumbHeight) * CGFloat(firstRow) / CGFloat(all.count - fitting)
            p.ink(0.16).setFill()
            NSBezierPath(
                roundedRect: CGRect(x: track.minX, y: thumbY, width: track.width, height: thumbHeight),
                xRadius: 1, yRadius: 1
            ).fill()
        }
    }

    private func drawHeader(root: String, _ p: Palette) {
        let name = root == "/" ? "/" : (root as NSString).lastPathComponent
        text(
            Untrusted.text(name, limit: 80), font(12.5, .semibold), p.ink(0.92), at: CGPoint(x: pad, y: 9),
            width: bounds.width - pad * 2)
        let parent = (root as NSString).deletingLastPathComponent
        if root != "/" {
            text(
                Untrusted.text(TabDetails.abbreviate(parent), limit: 200), font(10.5), p.ink(0.45),
                at: CGPoint(x: pad, y: 26), width: bounds.width - pad * 2, truncation: .byTruncatingHead)
        }
        p.ink(0.08).setFill()
        CGRect(x: pad, y: headerHeight - 1, width: bounds.width - pad * 2, height: 1).fill()
    }

    private func drawEmpty(_ line: String, _ p: Palette) {
        let label = font(11.5)
        let width = min(
            ceil(NSAttributedString(string: line, attributes: [.font: label]).size().width), bounds.width - pad * 2)
        text(line, label, p.ink(0.45), at: CGPoint(x: bounds.midX - width / 2, y: headerHeight + 40), width: width)
    }

    private func indent(_ depth: Int, _ rect: CGRect) -> CGFloat {
        min(CGFloat(depth) * indentStep, rect.width * 0.5)
    }

    typealias Palette = ChangesView.Palette

    private func drawRow(_ entry: DirectoryEntry, depth: Int, open: Bool, in rect: CGRect, _ p: Palette) {
        if selected == entry.path {
            p.accent.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: 0.5), xRadius: 4, yRadius: 4).fill()
        } else if hovered == entry.path {
            p.ink(0.06).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: 0.5), xRadius: 4, yRadius: 4).fill()
        }
        let indent = indent(depth, rect)
        for level in 0..<depth where CGFloat(level) * indentStep < indent {
            p.ink(0.07).setFill()
            CGRect(x: rect.minX + CGFloat(level) * indentStep + 4, y: rect.minY, width: 1, height: rect.height).fill()
        }
        let x0 = rect.minX + indent
        let mid = rect.midY
        // The same marks as the changes panel's tree: a chevron for a
        // folder, turned down when open, and a faint dot for a file.
        if entry.isDirectory {
            let chevron = NSBezierPath()
            chevron.lineWidth = 1.3
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            if open {
                chevron.move(to: CGPoint(x: x0 + 1.5, y: mid - 1.5))
                chevron.line(to: CGPoint(x: x0 + 4.5, y: mid + 1.5))
                chevron.line(to: CGPoint(x: x0 + 7.5, y: mid - 1.5))
            } else {
                chevron.move(to: CGPoint(x: x0 + 3, y: mid - 3))
                chevron.line(to: CGPoint(x: x0 + 6, y: mid))
                chevron.line(to: CGPoint(x: x0 + 3, y: mid + 3))
            }
            p.ink(entry.isHidden ? 0.25 : 0.45).setStroke()
            chevron.stroke()
        } else {
            p.ink(entry.isHidden ? 0.12 : 0.22).setFill()
            NSBezierPath(ovalIn: CGRect(x: x0 + 3.5, y: mid - 1, width: 2, height: 2)).fill()
        }
        let alpha: CGFloat = entry.isHidden ? 0.4 : entry.isDirectory ? 0.85 : 0.75
        let nameX = x0 + 14
        text(
            Untrusted.text(entry.name, limit: 120), font(11.5, entry.isDirectory ? .medium : .regular),
            p.ink(alpha), at: CGPoint(x: nameX, y: rect.minY + 3.5), width: max(0, rect.maxX - nameX - 2),
            truncation: .byTruncatingMiddle)
    }

    // MARK: - Mouse

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    func entry(at point: CGPoint) -> DirectoryEntry? {
        rows.first { $0.rect.insetBy(dx: -6, dy: 0).contains(point) }?.entry
    }

    public override func mouseMoved(with event: NSEvent) {
        let entry = entry(at: convert(event.locationInWindow, from: nil))
        if entry?.path != hovered {
            hovered = entry?.path
            toolTip = entry.map { Untrusted.text(TabDetails.abbreviate($0.path), limit: 300) }
            needsDisplay = true
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            needsDisplay = true
        }
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let entry = entry(at: point) else {
            pressed = nil
            return
        }
        pressed = (entry, point)
        selected = entry.path
        needsDisplay = true
        switch (entry.isDirectory, event.clickCount) {
        case (true, 1): controller.toggle(entry.path)
        case (false, 2): open(entry)
        default: break
        }
    }

    public override func mouseDragged(with event: NSEvent) {
        // A row dragged out is its file, for the Finder or any app that
        // takes one.
        guard let pressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - pressed.at.x, point.y - pressed.at.y) > 4 else { return }
        self.pressed = nil
        let url = URL(fileURLWithPath: pressed.entry.path)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let label = NSImage(size: NSSize(width: 18, height: 18))
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = label.size
        item.setDraggingFrame(CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    public func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    public override func scrollWheel(with event: NSEvent) {
        wheel -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : rowHeight / 3)
        let steps = Int(wheel / rowHeight)
        guard steps != 0 else { return }
        wheel -= CGFloat(steps) * rowHeight
        firstRow += steps
        needsDisplay = true
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let entry = entry(at: convert(event.locationInWindow, from: nil)) else { return nil }
        selected = entry.path
        needsDisplay = true
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target
            item.representedObject = target
            menu.addItem(item)
        }
        if !entry.isDirectory { add("Open") { [weak self] in self?.open(entry) } }
        add("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
        }
        menu.addItem(.separator())
        add("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.path, forType: .string)
        }
        if onInsert != nil {
            add("Insert Path in Pane") { [weak self] in self?.onInsert?(entry.path) }
        }
        return menu
    }

    /// A double click opens the file in its app, unless that app would run
    /// it -- a script, an executable, an app -- which is shown in the
    /// Finder instead, as a link to one is.
    private func open(_ entry: DirectoryEntry) {
        let url = URL(fileURLWithPath: entry.path)
        switch Links.opening(url) {
        case .open: NSWorkspace.shared.open(url)
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

/// A menu item's action as a closure; the item holds it.
private final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
