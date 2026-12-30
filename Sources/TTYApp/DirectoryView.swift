import AppKit
import TTYAttention
import TTYChanges
import TTYTheme

/// Keeps the changes panel's tree read: the repository or the pane's folder,
/// and whichever folders under it are open.
///
/// Folders are read off the main thread, so a slow disk or a network mount
/// never stalls typing, and re-read only when FSEvents says their names
/// changed. Nothing is watched while the panel is closed.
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

    /// Shows `root` -- the repository when the pane is in one, else the
    /// pane's folder -- with `here`, the pane's folder, opened inside it.
    func follow(root directory: String?, here: String? = nil) {
        let root = directory.map(real)
        let here = here.map(real)
        let moved = here != self.here
        self.here = here
        if root != tree?.root {
            if let tree {
                if earlier.count > 16 { earlier.removeAll() }
                var kept = tree
                kept.prune()
                earlier[tree.root] = kept
            }
            tree = root.map { earlier.removeValue(forKey: $0) ?? DirectoryTree(root: $0) }
            watcher?.stop()
            watcher = nil
            if let here, tree != nil { _ = tree!.reveal([here], including: true) }
            onUpdate?()
            guard let tree else { return }
            if isActive {
                watch()
                read(tree.visibleFolders)
            }
        } else if moved, let here, tree != nil {
            // The shell moved within the tree: open the way to it.
            reveal([here], including: true)
        }
    }

    /// Where the pane is, as a real path.
    private(set) var here: String?

    /// Opens the folders down to each path, except where the user closed
    /// one, and reads those not read yet.
    func reveal(_ paths: [String], including: Bool = false) {
        guard tree != nil, !paths.isEmpty else { return }
        let before = tree!.expanded
        var unread = Set(tree!.reveal(paths, including: including))
        // A file or folder an agent just made may be newer than the
        // listing of the folder it is in; FSEvents would say so in a
        // moment, but the change is here now, so read that folder again.
        for path in paths {
            var child = path
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count >= tree!.root.count, folder.hasPrefix(tree!.root) {
                if let listing = tree!.listings[folder], !listing.unreadable, listing.omitted == 0,
                    !listing.entries.contains(where: { $0.path == child })
                {
                    unread.insert(folder)
                }
                child = folder
                folder = (folder as NSString).deletingLastPathComponent
            }
        }
        if tree!.expanded != before { onUpdate?() }
        if isActive { read(Array(unread)) }
    }

    /// Files deleted but not committed, by folder.
    func setGhosts(_ ghosts: [String: [DirectoryEntry]]) {
        guard tree != nil, tree!.ghosts != ghosts else { return }
        tree!.ghosts = ghosts
        onUpdate?()
    }

    private func real(_ directory: String) -> String {
        if let known = realPaths[directory] { return known }
        if realPaths.count > 64 { realPaths.removeAll() }
        // FSEvents speaks real paths, so folders are keyed by them.
        let real = RepositoryWatcher.realPath(directory)
        realPaths[directory] = real
        return real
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
        // A folder opened before its parent was read becomes visible only
        // now; read whatever came into view.
        if let tree { read(tree.visibleFolders.filter { tree.listings[$0] == nil }) }
        if changed { onUpdate?() }
    }
}

/// What lights the panel tree's rows: the repository's changes, which
/// agent made them, and the agents running now.
struct DirectoryLight: Equatable {
    struct Agent: Equatable {
        var mark: AgentMark
        var colour: NSColor { mark.colour }
        /// Its program's sign, for an agent marked by colour alone.
        var glyph: String
        /// Mid-turn -- working, or waiting on the user -- which is when it
        /// shows where it is. At rest it shows nothing.
        var present: Bool
        var working: Bool
    }

    /// The repository's real path; the history's paths are relative to it.
    var root: String
    var history: ChangeHistory
    var trails: AgentTrails
    /// By roster serial.
    var agents: [Int: Agent]

    func relative(_ path: String) -> String? {
        path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : nil
    }

    func absolute(_ path: String) -> String { root + "/" + path }
}

/// The changes panel's tree: the repository, or the pane's folder outside
/// one, as it is on disk, with git's changes laid over it -- each changed
/// file's mark and counts, its row lit where it is being written, and each
/// agent's mark on the row it wrote last. Folders open in place; a click
/// on a changed file shows its diff, a double click opens a file, and the
/// context menu reveals, copies or types a path into the pane.
///
/// It is a viewer, not a file manager, and moves, renames and deletes
/// nothing.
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
    /// The entry the view starts at, so it stays put when a folder above it
    /// is listed or opened: rows arrive whenever a listing does.
    private var topPath: String?
    private var wheel: CGFloat = 0
    private var rows: [(rect: CGRect, entry: DirectoryEntry)] = []
    private var tracking: NSTrackingArea?
    private var pressed: (entry: DirectoryEntry, at: CGPoint)?

    /// The changes and agents lighting the rows. Set on every re-read of
    /// the changes and on the beat; unchanged, it costs nothing.
    var light: DirectoryLight? {
        didSet {
            guard light != oldValue else { return }
            if light?.history != oldValue?.history || light?.root != oldValue?.root { showChanges() }
            needsDisplay = true
            startGlowIfNeeded()
        }
    }
    /// Asked to show a changed file's diff.
    var onOpenDiff: ((FileChange) -> Void)?
    /// Asked to open a file in the editor; true when it did.
    var onOpenFile: ((URL) -> Bool)?
    /// The newest change the tree has already scrolled to.
    private var followed: Date?
    /// The tree stops following the agent for a while after the user
    /// scrolls it: they are looking at something.
    private var lastScroll = Date.distantPast
    /// The time drawing uses; fixed by a capture.
    var now: () -> Date = Date.init
    private var glowTimer: Timer?
    /// Where each agent's mark is gliding, in rows, by serial.
    private var glides: [Int: Glide] = [:]

    private struct Glide {
        var from: CGFloat
        var to: CGFloat
        var start: Date

        static let duration: TimeInterval = 0.35

        func position(at date: Date) -> CGFloat {
            let t = min(1, max(0, date.timeIntervalSince(start) / Self.duration))
            return from + (to - from) * CGFloat(1 - pow(1 - t, 3))
        }

        func moving(at date: Date) -> Bool { date.timeIntervalSince(start) < Self.duration }
    }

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
        set {
            controller.isActive = newValue
            if newValue { startGlowIfNeeded() } else { stopGlow() }
        }
    }

    // MARK: - Glow

    /// Runs while a row is fading or a mark is gliding, and not otherwise.
    private var animating: Bool {
        let date = now()
        return (light?.history.glowEnds() ?? .distantPast) > date || glides.values.contains { $0.moving(at: date) }
    }

    private func startGlowIfNeeded() {
        guard glowTimer == nil, isActive, window != nil, !isHiddenOrHasHiddenAncestor, animating else { return }
        let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsDisplay = true
                if !self.animating { self.stopGlow() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        glowTimer = timer
    }

    private func stopGlow() {
        glowTimer?.invalidate()
        glowTimer = nil
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopGlow() } else { startGlowIfNeeded() }
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        needsDisplay = true
    }

    /// Shows `root` with the pane's folder, `here`, opened inside it.
    func follow(root: String?, here: String?) {
        controller.follow(root: root, here: here)
    }

    /// Selects a file, by its real path, and brings its row into view.
    func show(_ path: String) {
        controller.reveal([path])
        selected = path
        topPath = nil
        if let index = controller.tree?.rows.firstIndex(where: {
            if case .entry(let entry, _) = $0 { entry.path == path } else { false }
        }) {
            firstRow = max(0, index - Int(listArea.height / rowHeight) / 3)
            lastScroll = Date()
        }
        needsDisplay = true
    }

    /// The folder shown, for tests and the title.
    var root: String? { controller.tree?.root }

    private var lastRoot: String?

    private func changed() {
        if controller.tree?.root != lastRoot {
            lastRoot = controller.tree?.root
            firstRow = 0
            topPath = nil
            selected = nil
            showChanges()
        }
        needsDisplay = true
    }

    /// Opens the folders holding a change and lists the deleted files, as
    /// the changes come in. A folder the user closed stays closed.
    private func showChanges() {
        guard let light, let root = controller.tree?.root else { return }
        let files = light.history.files.map { (light.absolute($0.path), $0) }.filter { $0.0.hasPrefix(root + "/") }
        var ghosts: [String: [DirectoryEntry]] = [:]
        for (path, file) in files where file.status == .deleted {
            let name = (path as NSString).lastPathComponent
            ghosts[(path as NSString).deletingLastPathComponent, default: []].append(
                DirectoryEntry(name: name, path: path, isDirectory: false, isHidden: name.hasPrefix(".")))
        }
        controller.setGhosts(ghosts)
        controller.reveal(files.map(\.0))
    }

    /// Changed files by absolute path, for drawing and clicks.
    private var changedFiles: [String: FileChange] {
        guard let light else { return [:] }
        return Dictionary(
            light.history.files.map { (light.absolute($0.path), $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Layout

    private let pad: CGFloat = 14
    private let rowHeight: CGFloat = 22
    private let indentStep: CGFloat = 12

    private var listArea: CGRect {
        CGRect(x: pad, y: 4, width: bounds.width - pad * 2, height: max(0, bounds.height - 8))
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
        rows = []

        guard let tree = controller.tree else {
            drawEmpty("No folder to show", p)
            return
        }
        guard let listing = tree.listings[tree.root] else { return }
        if listing.unreadable { return drawEmpty("This folder can’t be read", p) }
        if listing.entries.isEmpty { return drawEmpty("Empty folder", p) }

        let all = tree.rows
        let area = listArea
        let fitting = max(1, Int(area.height / rowHeight))
        let date = now()
        let changes = changedFiles
        func row(of path: String) -> Int? {
            all.firstIndex { if case .entry(let e, _) = $0 { e.path == path } else { false } }
        }
        if let topPath, let top = row(of: topPath) { firstRow = top }
        // Follow the agent: bring the file changed last into view, unless
        // the user scrolled lately.
        if let light, let newest = light.history.changedAt.max(by: { $0.value < $1.value }),
            newest.value != followed
        {
            let path = light.absolute(newest.key)
            if date.timeIntervalSince(lastScroll) <= 4 {
                followed = newest.value
            } else if let index = row(of: path) {
                followed = newest.value
                if index < firstRow || index >= firstRow + fitting { firstRow = index - fitting / 3 }
            } else if tree.closedByUser.contains(where: { path.hasPrefix($0 + "/") }) {
                // Inside a folder the user closed, the folder lights up instead.
                followed = newest.value
            }
            // Otherwise its folder is not listed yet, which a new file's
            // often is not: follow it once the listing arrives.
        }
        firstRow = min(max(0, firstRow), max(0, all.count - fitting))
        if case .entry(let top, _) = all.dropFirst(firstRow).first { topPath = top.path } else { topPath = nil }
        let lit = Lighting(light, tree: tree, rows: all, palette: p, at: date)
        for (offset, row) in all.dropFirst(firstRow).prefix(fitting).enumerated() {
            let index = firstRow + offset
            let rect = CGRect(
                x: area.minX, y: area.minY + CGFloat(offset) * rowHeight, width: area.width, height: rowHeight)
            switch row {
            case .entry(let entry, let depth):
                rows.append((rect, entry))
                let open = tree.isExpanded(entry.path)
                drawRow(
                    entry, depth: depth, open: open, in: rect,
                    glow: open && entry.isDirectory ? nil : lit.glow[entry.path],
                    tint: lit.tint[entry.path], change: changes[entry.path], held: lit.held[entry.path],
                    contested: open && entry.isDirectory ? [] : lit.contested[entry.path] ?? [],
                    reserve: CGFloat(lit.marks[index] ?? 0) * Self.markStep, p)
            case .more(let count, let depth):
                let x = rect.minX + indent(depth, rect) + 14
                text(
                    "\(count.formatted()) more", font(11), p.ink(0.38), at: CGPoint(x: x, y: rect.minY + 3.5),
                    width: rect.maxX - x)
            }
        }

        drawPaths(lit, in: area, p)
        drawMarks(lit, in: area, fitting: fitting, p)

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

    private func drawEmpty(_ line: String, _ p: Palette) {
        let label = font(11.5)
        let width = min(
            ceil(NSAttributedString(string: line, attributes: [.font: label]).size().width), bounds.width - pad * 2)
        text(line, label, p.ink(0.45), at: CGPoint(x: bounds.midX - width / 2, y: 40), width: width)
    }

    private func indent(_ depth: Int, _ rect: CGRect) -> CGFloat {
        min(CGFloat(depth) * indentStep, rect.width * 0.5)
    }

    typealias Palette = ChangesView.Palette

    private func drawRow(
        _ entry: DirectoryEntry, depth: Int, open: Bool, in rect: CGRect, glow: Lighting.Glow?, tint: NSColor?,
        change: FileChange?, held: Int?, contested: [AgentMark], reserve: CGFloat, _ p: Palette
    ) {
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
            p.ink(entry.isHidden ? 0.25 : held == nil ? 0.45 : 0.6).setStroke()
            chevron.stroke()
        } else if let change {
            // A changed file's mark says how: a dot for an edit, a plus for
            // a new file, a dash for a deleted one, coloured by whether it
            // grew, shrank or was rewritten.
            Self.drawStatus(change.status, at: CGPoint(x: x0 + 4.5, y: mid), colour: p.colour(for: change))
        } else {
            p.ink(entry.isHidden ? 0.12 : 0.22).setFill()
            NSBezierPath(ovalIn: CGRect(x: x0 + 3.5, y: mid - 1, width: 2, height: 2)).fill()
        }

        // Counts at the right: lines added and removed for a file, files
        // changed inside for a folder.
        var right = rect.maxX - reserve
        let numbers = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        var counts: [(String, NSColor)] = []
        if let change {
            if change.isBinary {
                counts = [("bin", p.ink(0.4))]
            } else {
                if change.added > 0 { counts.append(("+\(change.added)", p.added)) }
                if change.removed > 0 { counts.append(("−\(change.removed)", p.removed)) }
            }
        } else if let held, entry.isDirectory {
            counts = [("\(held)", p.ink(0.42))]
        }
        for (label, colour) in counts.reversed() {
            let string = NSAttributedString(string: label, attributes: [.font: numbers, .foregroundColor: colour])
            let width = ceil(string.size().width)
            right -= width
            string.draw(at: CGPoint(x: right, y: rect.minY + 5))
            right -= 5
        }

        // A file more than one agent has changed: the waiting dot, and a
        // square for each of them. A closed folder carries it for the files
        // it hides.
        if !contested.isEmpty {
            for agent in contested.prefix(4).reversed() {
                right -= agent.art == nil ? 7 : agent.size.width
                agent.draw(x: right, midY: mid, square: 7)
                right -= 2
            }
            right -= 9
            p.mixed.setFill()
            NSBezierPath(ovalIn: CGRect(x: right, y: mid - 3.5, width: 7, height: 7)).fill()
            right -= 5
        }

        // A file being written lights its row; a closed folder lights for
        // the files it hides.
        let end = right - 2
        var span: ClosedRange<CGFloat>?
        if let glow {
            let fillRect = CGRect(x: x0 - 3, y: rect.minY + 1, width: max(0, end - (x0 - 3)), height: rect.height - 2)
            RowLight.fill(
                fillRect, colour: glow.colour, fill: glow.fill, sweep: glow.sweep, glow: glow.strength,
                seed: entry.path, at: now(), ink: p.ink)
            span = fillRect.minX...RowWave(rect: fillRect, fill: glow.fill, time: 0).base
        }

        let deleted = change?.status == .deleted
        let alpha: CGFloat =
            deleted ? 0.45 : entry.isHidden ? 0.4 : entry.isDirectory ? 0.85 : change != nil ? 0.92 : 0.7
        let nameX = x0 + 14
        let nameFont = font(11.5, entry.isDirectory || change != nil ? .medium : .regular)
        let name = Untrusted.text(entry.name, limit: 120)
        let origin = CGPoint(x: nameX, y: rect.minY + 3.5)
        // A folder on an agent's way to its file takes the agent's colour.
        let colour = tint.map { $0.blended(withFraction: 0.3, of: p.ink) ?? $0 } ?? p.ink(alpha)
        let shown = text(
            name, nameFont, colour, at: origin, width: max(0, end - nameX), truncation: .byTruncatingMiddle)
        if deleted {
            p.ink(0.4).setFill()
            CGRect(x: nameX, y: mid, width: shown, height: 1).fill()
        }
        if let glow {
            RowLight.name(
                at: origin, width: shown, font: nameFont, colour: glow.colour, fill: glow.fill, sweep: glow.sweep,
                glow: glow.strength, ink: p.ink, span: span
            ) { self.text(name, nameFont, .white, at: origin, width: shown + 0.5, truncation: .byTruncatingMiddle) }
        }
    }

    static func drawStatus(_ status: FileChange.Status, at mark: CGPoint, colour: NSColor) {
        colour.setFill()
        colour.setStroke()
        switch status {
        case .modified:
            NSBezierPath(ovalIn: CGRect(x: mark.x - 3, y: mark.y - 3, width: 6, height: 6)).fill()
        case .added, .untracked:
            let plus = NSBezierPath()
            plus.lineWidth = 1.6
            plus.lineCapStyle = .round
            plus.move(to: CGPoint(x: mark.x - 3, y: mark.y))
            plus.line(to: CGPoint(x: mark.x + 3, y: mark.y))
            plus.move(to: CGPoint(x: mark.x, y: mark.y - 3))
            plus.line(to: CGPoint(x: mark.x, y: mark.y + 3))
            plus.stroke()
        case .deleted:
            NSBezierPath(
                roundedRect: CGRect(x: mark.x - 3.5, y: mark.y - 0.8, width: 7, height: 1.6), xRadius: 0.8, yRadius: 0.8
            ).fill()
        }
    }

    // MARK: - Agents

    /// How far apart two agents' marks on one row sit.
    static let markStep: CGFloat = 25

    /// A line in each agent's colour down the indent guides, from the top
    /// of the tree to the file it wrote last, so the folders on the way
    /// light too. It stops at a closed folder, which stands in for the
    /// file, as the folder's own light does.
    private func drawPaths(_ lit: Lighting, in area: CGRect, _ p: Palette) {
        guard !lit.paths.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: area.insetBy(dx: -pad, dy: 0))
        func middle(_ row: Int) -> CGFloat { area.minY + (CGFloat(row - firstRow) + 0.5) * rowHeight }
        for (lane, path) in lit.paths.enumerated() {
            let line = NSBezierPath()
            line.lineWidth = 2
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            // Two agents down the same folders would draw one line; the
            // second walks beside the first.
            let shift = CGFloat(lane % 3) * 3
            for (from, to) in zip(path.steps, path.steps.dropFirst()) {
                let x = area.minX + indent(from.depth, area) + 4 + shift
                let elbow = area.minX + indent(to.depth, area) + 1
                guard elbow > x else { continue }
                line.move(to: CGPoint(x: x, y: middle(from.row) + 6))
                line.line(to: CGPoint(x: x, y: middle(to.row)))
                line.line(to: CGPoint(x: elbow, y: middle(to.row)))
            }
            path.colour.withAlphaComponent(path.working ? 0.9 : 0.45).setStroke()
            line.stroke()
        }
        context.restoreGState()
    }

    /// Each agent's mark at the right of the row it wrote last, gliding to
    /// the next as it moves on: a collaborator's cursor in the tree.
    private func drawMarks(_ lit: Lighting, in area: CGRect, fitting: Int, _ p: Palette) {
        let date = now()
        glides = glides.filter { serial, _ in lit.marksBySerial[serial] != nil }
        var moved = false
        for mark in lit.markList {
            let target = CGFloat(mark.row)
            var glide = glides[mark.serial] ?? Glide(from: target, to: target, start: .distantPast)
            if glide.to != target {
                glide = Glide(from: glide.position(at: date), to: target, start: date)
                moved = true
            }
            glides[mark.serial] = glide
            let position = glide.position(at: date)
            guard position >= CGFloat(firstRow) - 0.5, position < CGFloat(firstRow + fitting) - 0.5 else { continue }
            let y = area.minY + (position - CGFloat(firstRow)) * rowHeight + 3
            let chip = CGRect(
                x: area.maxX - 22 - CGFloat(mark.slot) * Self.markStep, y: y, width: 22, height: rowHeight - 6)
            // A ring of the panel's own colour, so a mark gliding over a
            // name stays a mark.
            (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
            NSBezierPath(roundedRect: chip.insetBy(dx: -1.5, dy: -1.5), xRadius: 5.5, yRadius: 5.5).fill()
            mark.colour.withAlphaComponent(mark.working ? 0.95 : 0.45).setFill()
            NSBezierPath(roundedRect: chip, xRadius: 4, yRadius: 4).fill()
            // The creature its tab wears, cut out of its colour.
            if let art = mark.mark.art {
                p.paper.setFill()
                let size = mark.mark.size
                AgentMark.fill(art, at: CGPoint(x: chip.midX - size.width / 2, y: chip.midY - size.height / 2))
                continue
            }
            // One character reads at the row's size; a two-character
            // mark like Codex's prompt is set smaller to fit.
            let glyphFont =
                mark.glyph.count > 1
                ? NSFont.monospacedSystemFont(ofSize: 9.5, weight: .bold) : NSFont.systemFont(ofSize: 12, weight: .bold)
            let glyph = NSAttributedString(
                string: mark.glyph, attributes: [.font: glyphFont, .foregroundColor: p.paper])
            let size = glyph.size()
            glyph.draw(at: CGPoint(x: chip.midX - size.width / 2, y: chip.midY - size.height / 2))
        }
        if moved { startGlowIfNeeded() }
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
            if let entry, let change = changedFiles[entry.path], let light {
                toolTip = ChangesView.describe(change, history: light.history)
            } else {
                toolTip = entry.map { Untrusted.text(TabDetails.abbreviate($0.path), limit: 300) }
            }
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
        let change = changedFiles[entry.path]
        switch (entry.isDirectory, event.clickCount) {
        case (true, 1): controller.toggle(entry.path)
        // A changed file shows what changed; double click opens it.
        case (false, 1): if let change { onOpenDiff?(change) }
        case (false, 2): if change?.status != .deleted { open(entry) }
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
        topPath = nil
        lastScroll = now()
        needsDisplay = true
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        guard let entry = entry(at: convert(event.locationInWindow, from: nil)) else { return nil }
        selected = entry.path
        needsDisplay = true
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            menu.addItem(MenuAction.item(title, perform: action))
        }
        if let change = changedFiles[entry.path], onOpenDiff != nil {
            add("Show Changes") { [weak self] in self?.onOpenDiff?(change) }
        }
        if !entry.isDirectory, changedFiles[entry.path]?.status != .deleted {
            add("Open") { [weak self] in self?.open(entry) }
        }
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

    /// A double click opens the file in the editor beside the panes. One
    /// the editor cannot show goes to its app, unless that app would run
    /// it -- a script, an executable, an app -- which is shown in the
    /// Finder instead, as a link to one is.
    private func open(_ entry: DirectoryEntry) {
        let url = URL(fileURLWithPath: entry.path)
        if onOpenFile?(url) == true { return }
        switch Links.opening(url) {
        case .open: NSWorkspace.shared.open(url)
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

/// What one frame of the panel's tree lights, worked out once per draw:
/// each lit row's colour and reach, the folders on each agent's way to its
/// file, and where each agent's mark sits.
@MainActor
struct Lighting {
    struct Glow {
        var colour: NSColor
        var strength: CGFloat
        var fill: CGFloat
        var sweep: CGFloat?
    }

    struct Step {
        var row: Int
        var depth: Int
    }

    struct Path {
        var colour: NSColor
        var working: Bool
        var steps: [Step]
    }

    struct Mark {
        var serial: Int
        var row: Int
        /// Which mark on its row this is, counted from the right.
        var slot: Int
        var mark: AgentMark
        var colour: NSColor { mark.colour }
        var glyph: String
        var working: Bool
    }

    /// By absolute path.
    private(set) var glow: [String: Glow] = [:]
    private(set) var tint: [String: NSColor] = [:]
    /// How many changed files each folder holds, glowing or not.
    private(set) var held: [String: Int] = [:]
    /// How many marks sit on each row, by row index.
    private(set) var marks: [Int: Int] = [:]
    private(set) var markList: [Mark] = []
    private(set) var marksBySerial: [Int: Int] = [:]
    private(set) var paths: [Path] = []
    /// The agents that have each changed a file nobody has
    /// committed, for the file and every folder above it.
    private(set) var contested: [String: [AgentMark]] = [:]

    init(
        _ light: DirectoryLight?, tree: DirectoryTree, rows: [DirectoryTree.Row], palette p: ChangesView.Palette,
        at date: Date
    ) {
        guard let light else { return }
        let root = tree.root

        func colour(of path: String) -> NSColor {
            light.trails.agent(of: path).flatMap { light.agents[$0]?.colour } ?? p.accent
        }

        for file in light.history.files {
            let path = light.absolute(file.path)
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > root.count, folder.hasPrefix(root + "/") {
                held[folder, default: 0] += 1
                folder = (folder as NSString).deletingLastPathComponent
            }
        }

        for (file, serials) in light.trails.contested.sorted(by: { $0.key < $1.key }) {
            let agents = serials.compactMap { light.agents[$0]?.mark }
            var path = light.absolute(file)
            guard agents.count > 1 else { continue }
            while path.count > root.count, path.hasPrefix(root + "/") {
                contested[path, default: []] += agents.filter { contested[path]?.contains($0) != true }
                path = (path as NSString).deletingLastPathComponent
            }
        }

        // Rows lit by writes: a file its own light, a closed folder the
        // brightest of those it hides, at full reach.
        for file in light.history.files {
            let strength = CGFloat(light.history.recency(of: file.path, at: date))
            guard strength > 0 else { continue }
            let path = light.absolute(file.path)
            guard path.hasPrefix(root + "/") else { continue }
            let tone = colour(of: file.path)
            glow[path] = Glow(
                colour: tone, strength: strength, fill: CGFloat(light.history.fill(of: file, at: date)),
                sweep: light.history.filling(file.path, at: date).map { CGFloat($0) })
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > root.count, folder.hasPrefix(root + "/") {
                if (glow[folder]?.strength ?? 0) < strength {
                    glow[folder] = Glow(colour: tone, strength: strength, fill: 1, sweep: nil)
                }
                folder = (folder as NSString).deletingLastPathComponent
            }
        }

        var index: [String: (row: Int, depth: Int)] = [:]
        for (row, entry) in rows.enumerated() {
            if case .entry(let entry, let depth) = entry { index[entry.path] = (row, depth) }
        }

        for serial in light.agents.keys.sorted() {
            guard let agent = light.agents[serial], agent.present,
                let written = light.trails.latest[serial]
            else { continue }
            let path = light.absolute(written)
            guard path.hasPrefix(root + "/") else { continue }
            // Down from the top of the tree, as far as the rows go: to the
            // file, or the closed folder hiding it.
            var steps: [Step] = []
            var walked = root
            for part in path.dropFirst(root.count + 1).split(separator: "/") {
                walked += "/" + part
                guard let found = index[walked] else { break }
                steps.append(Step(row: found.row, depth: found.depth))
            }
            guard let last = steps.last else { continue }
            for step in steps.dropLast() {
                if case .entry(let entry, _) = rows[step.row] { tint[entry.path] = agent.colour }
            }
            paths.append(Path(colour: agent.colour, working: agent.working, steps: steps))
            let slot = marks[last.row, default: 0]
            marks[last.row] = slot + 1
            marksBySerial[serial] = last.row
            markList.append(
                Mark(
                    serial: serial, row: last.row, slot: slot, mark: agent.mark, glyph: agent.glyph,
                    working: agent.working))
        }
    }

    /// The newest write still glowing by an agent mid-turn, under `root`,
    /// relative to it: what the viewer's header names.
    static func latest(_ light: DirectoryLight?, under root: String, at date: Date) -> (
        path: String, colour: NSColor
    )? {
        guard let light else { return nil }
        let newest = light.trails.writes
            .compactMap { path, write -> (String, Date, NSColor)? in
                guard let serial = write.agent, let agent = light.agents[serial], agent.present,
                    light.history.recency(of: path, at: date) > 0
                else { return nil }
                return (path, write.at, agent.colour)
            }
            .max { ($0.1, $0.0) < ($1.1, $1.0) }
        guard let (path, _, colour) = newest else { return nil }
        let absolute = light.absolute(path)
        guard absolute.hasPrefix(root + "/") else { return nil }
        return (String(absolute.dropFirst(root.count + 1)), colour)
    }
}
