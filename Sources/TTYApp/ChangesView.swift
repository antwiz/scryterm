import AppKit
import TTYAttention
import TTYChanges
import TTYTheme

/// A panel beside the panes that shows what has changed in the focused
/// pane's repository, as pictures rather than prose.
///
/// From the top: how much was added against removed, overall; a map of
/// the changed files, grouped by folder and sized by how much each
/// changed, with the ones changed just now glowing; each file with a
/// strip showing where in it the changes fell -- one tick for a surgical
/// fix, a wall for a rewrite; and the last half hour's bursts of writing.
///
/// It reads the repository, not an agent, so it shows any agent's work --
/// Claude Code, Codex, pi, a person -- with no setup. A click on a file
/// opens its diff in a new split.
@MainActor
public final class ChangesView: NSView {
    public static let width: CGFloat = 300

    let controller: ChangesController
    /// Set on a view that draws one section and nothing else: Changes, in
    /// a pane of its own over the panel's snapshot.
    private let only: Section?
    /// The sections that are panes of their own.
    var separated: [Section: SectionPane] = [:]
    /// Asked to place a section that has left the panel, with where it was
    /// in it and how it looked there, if it could be seen.
    var onSeparate: ((_ pane: SectionPane, _ from: CGRect?, _ picture: CGImage?) -> Void)?
    /// Asked to bring forward the tab a section's pane is in.
    var onReveal: ((SectionPane) -> Void)?
    /// Called when a section's pane has closed.
    var onPutBack: (() -> Void)?
    /// A section has begun to be dragged out by its header, from a point in
    /// the window.
    var onDragSection: ((Section, _ from: CGPoint) -> Void)?
    private var press = DragPress()
    private var pressedSection: Section?
    /// Asked to show a file's diff.
    public var onOpen: ((_ root: String, _ file: FileChange) -> Void)?

    private var theme: ResolvedTheme?
    private var branch: String?
    private var hovered: String?
    /// The first file the list shows; the wheel moves it a row at a time.
    private var firstRow = 0
    private var wheel: CGFloat = 0
    private var tiles: [Treemap.Tile] = []
    private var groups: [Treemap.Group] = []
    private var rows: [(rect: CGRect, file: FileChange)] = []

    /// Which section a command asked for: the tree (⌘B) or the map
    /// (⇧⌘E). Setting it opens that section; the others stay as they are.
    public enum Mode: Sendable { case tree, map }
    public var mode: Mode = .tree {
        didSet { expand(mode == .tree ? .files : .changes) }
    }

    /// The panel's sections, top to bottom. Files and Changes are drawn
    /// here; the rest are bodies installed by whoever owns their source.
    public enum Section: CaseIterable, Sendable {
        case files, worktrees, ci, running, containers, jobs, history, changes
    }
    /// Open sections. Several at once, so the tree and the build for the
    /// same commit sit together.
    /// The panel laid over the panes, its sections in three columns, all
    /// open: the git tree, the build and what runs, side by side.
    var isDashboard = false {
        didSet {
            guard isDashboard != oldValue else { return }
            syncSections()
            needsLayout = true
            needsDisplay = true
        }
    }
    var expanded: Set<Section> { expandedStorage }
    var expandedStorage: Set<Section> = [.files, .worktrees, .ci, .running, .containers, .jobs, .history]
    var bodies: [Section: PanelBody] { bodiesStorage }
    var bodiesStorage: [Section: PanelBody] = [:]
    var headerRects: [(rect: CGRect, section: Section)] { headerRectsStorage }
    var headerRectsStorage: [(rect: CGRect, section: Section)] = []
    /// Where the Changes section's map, list and activity are drawn.
    var changesBody: CGRect { changesBodyStorage }
    var changesBodyStorage: CGRect = .zero
    var spinnerPhaseStorage = 0
    var spinnerTimerStorage: Timer?
    // What the sections extension reads of the view's own state.
    var themeStorage: ResolvedTheme? { theme }
    var hoveredKey: String? { hovered }
    var headerHeightForSections: CGFloat { headerHeight }
    func startGlowIfNeededFromSections() { startGlowIfNeeded() }

    /// The tree: the repository, or the pane's folder outside one, as it
    /// is on disk, with each change marked and lit where it happened.
    let files = DirectoryView()
    private var glowTimer: Timer?
    private var tracking: NSTrackingArea?
    /// The time drawing uses; fixed by a capture so a screenshot is the same
    /// frame however long the capture took.
    var now: () -> Date = Date.init {
        didSet { files.now = now }
    }

    public override init(frame: NSRect) {
        controller = ChangesController()
        only = nil
        super.init(frame: frame)
        controller.onUpdate = { [weak self] in self?.changed() }
        // Squeezed to nothing by the sections under it, it must not draw on.
        files.clipsToBounds = true
        addSubview(files)
        files.onOpenDiff = { [weak self] file in
            guard let self, let root = self.controller.root else { return }
            self.onOpen?(root, file)
        }
    }

    private init(only section: Section, of controller: ChangesController) {
        self.controller = controller
        only = section
        super.init(frame: .zero)
        expandedStorage = [section]
    }

    /// The Changes section by itself, kept current by this view.
    func changesAlone() -> ChangesView {
        let alone = ChangesView(only: .changes, of: controller)
        alone.theme = theme
        alone.now = now
        alone.onOpen = { [weak self] root, file in self?.onOpen?(root, file) }
        return alone
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    /// Whether the panel is on screen. Then, or while a section that needs
    /// it is in a pane of its own, git runs and the tree watches the disk.
    var isActive = false {
        didSet {
            syncSections()
            if !isActive { stopGlow() }
        }
    }

    /// Called whenever the changes are re-read, so the tree's light can
    /// be rebuilt with who made them.
    var onChanges: (() -> Void)?

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        files.apply(theme)
        for body in bodies.values { body.apply(theme) }
        for pane in separated.values {
            if let changes = pane.content as? ChangesView { changes.apply(theme) }
            pane.needsDisplay = true
        }
        needsDisplay = true
    }

    /// Points the panel at a directory's repository; called on the beat and
    /// when focus moves, and cheap when nothing changed.
    func follow(directory: String?) {
        controller.follow(directory: directory)
        files.follow(root: controller.root ?? directory, here: directory)
        for body in bodies.values { body.follow(directory: directory, repository: controller.root) }
        let branch = controller.root.flatMap(BranchCache.read(from:))
        if branch != self.branch {
            self.branch = branch
            needsDisplay = true
        }
        refreshPanes()
    }

    private func changed() {
        let paths = Set(controller.history.files.map(\.path))
        if let hovered, !paths.contains(hovered) { self.hovered = nil }
        needsDisplay = true
        needsLayout = true
        if isActive || only != nil { startGlowIfNeeded() }
        if let alone = separated[.changes]?.content as? ChangesView { alone.changed() }
        refreshPanes()
        // History reads the same snapshot for what is not committed yet,
        // and hears from it that HEAD may have moved.
        if let history = bodies[.history] as? HistoryView {
            history.working = controller.history.files
            history.repositoryChanged()
        }
        onChanges?()
    }

    // MARK: - Glow

    /// A file changed just now glows and fades over a few seconds. The
    /// timer exists only while something is fading.
    private func startGlowIfNeeded() {
        guard glowTimer == nil, window != nil, !isHiddenOrHasHiddenAncestor, separated[.changes] == nil,
            isDashboard || expanded.contains(.changes),
            let ends = controller.history.glowEnds(), ends > now()
        else { return }
        let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.needsDisplay = true
                if (self.controller.history.glowEnds() ?? .distantPast) <= self.now() { self.stopGlow() }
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
        updateSpinner()
    }

    // MARK: - Colours

    struct Palette {
        var ink: NSColor
        var paper: NSColor
        var added: NSColor
        var removed: NSColor
        var mixed: NSColor
        var accent: NSColor
        /// One colour per agent, from the theme's palette so each holds up
        /// on its day page and its night one. Never its yellow, green or
        /// red: those mean waiting, done and failed, and an agent in one of
        /// them reads as a state. The rest are blends of the ones that are
        /// free.
        var agents: [NSColor]
        /// Whether agents are drawn as creatures.
        var emblems: Bool

        init(_ theme: ResolvedTheme) {
            func colour(_ c: ThemeColor) -> NSColor {
                NSColor(
                    srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
            }
            func slot(_ i: Int, _ fallback: NSColor) -> NSColor {
                theme.ansi.indices.contains(i) ? colour(theme.ansi[i]) : fallback
            }
            ink = colour(theme.foreground)
            paper = colour(theme.background)
            added = slot(10, .systemGreen)
            removed = slot(9, .systemRed)
            mixed = slot(11, .systemOrange)
            let base = (theme.focusBorderColor ?? theme.cursor).map(colour) ?? slot(12, .systemBlue)
            // "Changed just now" has to be seen at a glance, and a theme's
            // focus colour is often deliberately quiet.
            accent = base.blended(withFraction: 0.35, of: ink) ?? base
            let (teal, purple, blue) = (slot(6, .systemTeal), slot(5, .systemPurple), slot(4, .systemBlue))
            func between(_ a: NSColor, _ b: NSColor) -> NSColor { a.blended(withFraction: 0.5, of: b) ?? a }
            agents = [
                teal, purple, blue, between(purple, slot(1, .systemRed)), between(teal, blue), between(purple, blue),
            ]
            emblems = theme.agentEmblems
        }

        /// An agent's colour, by its roster slot; past the palette they
        /// repeat, which only a seventh agent at once would notice.
        func agent(_ slot: Int) -> NSColor { agents[slot % agents.count] }

        /// How an agent is marked, wherever it is.
        func mark(_ slot: Int) -> AgentMark {
            AgentMark(colour: agent(slot), emblem: emblems ? slot % AgentMark.emblems.count : nil)
        }

        /// Green for a file that only grew, red for one that only shrank,
        /// amber between: a rewrite reads as neither.
        func colour(for file: FileChange) -> NSColor {
            let f = CGFloat(file.removedFraction)
            if f <= 0.5 { return added.blended(withFraction: f * 2, of: mixed) ?? added }
            return mixed.blended(withFraction: (f - 0.5) * 2, of: removed) ?? removed
        }

        func ink(_ alpha: CGFloat) -> NSColor { ink.withAlphaComponent(alpha) }

        /// The side panel's page: the theme's, lifted a touch toward the text.
        var panel: NSColor { paper.blended(withFraction: 0.035, of: ink) ?? paper }
    }

    private var palette: Palette { Palette(theme ?? .defaults) }

    // MARK: - Layout

    private let pad: CGFloat = 14
    private let rowHeight: CGFloat = 32

    /// In a repository the header has the branch, the bar of what changed
    /// and where the agent is; outside one, the folder and its parent.
    private var inRepository: Bool { controller.root != nil }
    private var headerHeight: CGFloat { inRepository ? 70 : 48 }
    private var activityHeight: CGFloat { inRepository ? 46 : 0 }
    public override func layout() {
        super.layout()
        if only == nil { layoutSections() } else { changesBodyStorage = bounds }
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    struct Areas {
        var map: CGRect
        var list: CGRect
        var activity: CGRect
    }

    private func areas(fileCount: Int) -> Areas {
        Self.areas(in: changesBody, fileCount: fileCount, activity: activityHeight, pad: pad, rowHeight: rowHeight)
    }

    /// Below this a map's tiles are too small to name a file.
    static let minimumMapHeight: CGFloat = 60

    /// Splits the section between the map, the list and the activity strip.
    /// Every area stays inside the section and none overlaps another: a
    /// short section gives up the strip first, then squeezes the map, rather
    /// than drawing one over the other.
    static func areas(
        in section: CGRect, fileCount: Int, activity wanted: CGFloat, pad: CGFloat = 14, rowHeight: CGFloat = 32
    ) -> Areas {
        let needed = fileCount == 0 ? 0 : minimumMapHeight
        let activityHeight = section.height >= wanted + 16 + needed ? wanted : 0
        let body = CGRect(
            x: section.minX + pad, y: section.minY + 6, width: section.width - pad * 2,
            height: max(0, section.height - activityHeight - 10))
        // The map takes what it needs to read, up to a little under half;
        // the list gets the rest, and is the part that scrolls.
        let share = min(body.width * 0.85, body.height * 0.45)
        let mapHeight =
            fileCount == 0 ? 0 : min(max(min(share, body.height - rowHeight * 2), minimumMapHeight), body.height)
        let map = CGRect(x: body.minX, y: body.minY, width: body.width, height: mapHeight)
        let listTop = map.maxY + (mapHeight > 0 ? 12 : 0)
        let list = CGRect(x: body.minX, y: listTop, width: body.width, height: max(0, body.maxY - listTop))
        let activity = CGRect(
            x: section.minX + pad, y: section.maxY - activityHeight, width: section.width - pad * 2,
            height: activityHeight)
        return Areas(map: map, list: list, activity: activity)
    }

    // MARK: - Drawing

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

    private func mono(_ size: CGFloat) -> NSFont { .monospacedDigitSystemFont(ofSize: size, weight: .medium) }

    @discardableResult
    private func text(
        _ string: String, _ font: NSFont, _ colour: NSColor, at point: CGPoint,
        width: CGFloat = .greatestFiniteMagnitude, right: Bool = false,
        truncation: NSLineBreakMode = .byTruncatingTail
    ) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = truncation
        style.alignment = right ? .right : .left
        let attributed = NSAttributedString(
            string: string,
            attributes: [
                .font: font, .foregroundColor: colour, .paragraphStyle: style,
            ])
        let size = attributed.size()
        let shown = min(ceil(size.width), width)
        let x = right ? point.x - shown : point.x
        attributed.draw(
            with: CGRect(x: x, y: point.y, width: shown + 1, height: ceil(size.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return shown
    }

    private func width(of string: String, _ font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: string, attributes: [.font: font]).size().width)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let p = palette
        // The page, lifted a touch toward the text, and a hairline where it
        // meets the panes.
        p.panel.setFill()
        bounds.fill()
        let history = controller.history
        let files = history.ordered
        if only == nil {
            p.ink(0.10).setFill()
            CGRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
            drawHeader(files, p)
        }

        tiles = []
        groups = []
        rows = []
        for (rect, section) in headerRects { drawSectionHeader(section, in: rect, p) }
        guard inRepository, isDashboard || expanded.contains(.changes), changesBody.height > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        changesBody.clip()
        let areas = areas(fileCount: files.count)
        if controller.state != .ready || !history.hasBaseline {
            // Nothing to say until git has answered once.
        } else if files.isEmpty {
            drawEmpty(symbol: .check, line: "No changes since the last commit", p)
        } else {
            drawMap(files, in: areas.map, history: history, p)
            drawList(files, in: areas.list, history: history, p)
        }
        drawActivity(history, in: areas.activity, p)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawHeader(_ files: [FileChange], _ p: Palette) {
        defer {
            p.ink(0.08).setFill()
            CGRect(x: pad, y: headerHeight - 1, width: bounds.width - pad * 2, height: 1).fill()
        }
        guard inRepository else { return drawFolderHeader(p) }
        drawWhere(p)
        let name = controller.root.map { ($0 as NSString).lastPathComponent } ?? "Changes"
        let title = font(12.5, .semibold)
        var x = pad
        x += text(
            Untrusted.text(name, limit: 60), title, p.ink(0.92), at: CGPoint(x: x, y: 13),
            width: bounds.width * 0.5)
        if let branch {
            x += 10
            drawBranchGlyph(at: CGPoint(x: x + 3, y: 21), colour: p.ink(0.45))
            x += 11
            text(
                Untrusted.text(branch, limit: 60), font(11), p.ink(0.5), at: CGPoint(x: x, y: 14.5),
                width: max(0, bounds.width - x - pad - 56))
        }
        guard !files.isEmpty else { return }
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        let countFont = font(10.5)

        // Added against removed, as one bar: the shape of the whole change
        // before any file is read.
        let added = files.added
        let removed = files.removed
        let numbers = mono(10)
        let plus = "+\(added)"
        let minus = "−\(removed)"
        let numbersWidth = width(of: plus, numbers) + width(of: minus, numbers) + 8
        let countWidth = width(of: count, countFont)
        let bar = CGRect(x: pad, y: 39, width: bounds.width - pad * 2 - numbersWidth - countWidth - 20, height: 5)
        text(count, countFont, p.ink(0.45), at: CGPoint(x: bar.maxX + 10, y: 34.5))
        let total = max(1, added + removed)
        p.ink(0.08).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).addClip()
        let split = bar.width * CGFloat(added) / CGFloat(total)
        p.added.setFill()
        CGRect(x: bar.minX, y: bar.minY, width: split, height: bar.height).fill()
        p.removed.setFill()
        CGRect(x: bar.minX + split, y: bar.minY, width: bar.width - split, height: bar.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        let right = bounds.width - pad
        let minusWidth = text(minus, numbers, p.removed, at: CGPoint(x: right, y: 34.5), right: true)
        text(plus, numbers, p.added, at: CGPoint(x: right - minusWidth - 8, y: 34.5), right: true)
    }

    /// Outside a repository: the folder, and the one it is in.
    private func drawFolderHeader(_ p: Palette) {
        guard let root = files.root else {
            text("No folder to show", font(11.5), p.ink(0.45), at: CGPoint(x: pad, y: 15))
            return
        }
        let name = root == "/" ? "/" : (root as NSString).lastPathComponent
        text(
            Untrusted.text(name, limit: 80), font(12.5, .semibold), p.ink(0.92), at: CGPoint(x: pad, y: 9),
            width: bounds.width - pad * 2 - 4)
        if root != "/" {
            text(
                Untrusted.text(TabDetails.abbreviate((root as NSString).deletingLastPathComponent), limit: 200),
                font(10.5), p.ink(0.45), at: CGPoint(x: pad, y: 26), width: bounds.width - pad * 2,
                truncation: .byTruncatingHead)
        }
    }

    /// The header's last line: where the agent is writing while its write
    /// glows, in its colour, so no tab has to say; at rest, the pane's own
    /// folder within the repository.
    private func drawWhere(_ p: Palette) {
        guard let root = files.root else { return }
        let line = NSMutableAttributedString()
        func add(_ string: String, _ font: NSFont, _ colour: NSColor) {
            line.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour]))
        }
        if let latest = Lighting.latest(files.light, under: root, at: now()) {
            for folder in (latest.path as NSString).deletingLastPathComponent.split(separator: "/") {
                // The separators are ours; only the names are untrusted.
                add(Untrusted.text(String(folder), limit: 60) + " › ", font(10.5), p.ink(0.45))
            }
            add(
                Untrusted.text((latest.path as NSString).lastPathComponent, limit: 120), font(10.5, .semibold),
                latest.colour)
        } else if let here = files.controller.here, here.hasPrefix(root + "/") {
            let folders = here.dropFirst(root.count + 1).split(separator: "/")
            add("in ", font(10.5), p.ink(0.32))
            add(folders.map { Untrusted.text(String($0), limit: 60) }.joined(separator: " › "), font(10.5), p.ink(0.45))
        } else {
            return
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingHead
        line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
        line.draw(
            with: CGRect(x: pad, y: 50, width: bounds.width - pad * 2, height: 16),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private enum EmptySymbol { case folder, check, warning }

    private func drawEmpty(symbol: EmptySymbol, line: String, _ p: Palette) {
        let strip = areas(fileCount: 0).activity.height
        let centre = CGPoint(x: changesBody.midX, y: changesBody.minY + (changesBody.height - strip) * 0.4)
        let colour = symbol == .check ? p.added : p.ink(0.35)
        colour.setStroke()
        let path: NSBezierPath
        switch symbol {
        case .check:
            path = NSBezierPath(ovalIn: CGRect(x: centre.x - 16, y: centre.y - 16, width: 32, height: 32))
            path.move(to: CGPoint(x: centre.x - 7, y: centre.y + 0.5))
            path.line(to: CGPoint(x: centre.x - 2, y: centre.y + 5.5))
            path.line(to: CGPoint(x: centre.x + 7.5, y: centre.y - 5))
        case .folder:
            path = NSBezierPath()
            let left = centre.x - 15
            let top = centre.y - 11
            path.move(to: CGPoint(x: left, y: top + 2))
            path.line(to: CGPoint(x: left + 10, y: top + 2))
            path.line(to: CGPoint(x: left + 13, y: top + 5))
            path.line(to: CGPoint(x: left + 30, y: top + 5))
            path.line(to: CGPoint(x: left + 30, y: top + 22))
            path.line(to: CGPoint(x: left, y: top + 22))
            path.close()
        case .warning:
            path = NSBezierPath()
            path.move(to: CGPoint(x: centre.x, y: centre.y - 14))
            path.line(to: CGPoint(x: centre.x + 15, y: centre.y + 12))
            path.line(to: CGPoint(x: centre.x - 15, y: centre.y + 12))
            path.close()
            path.move(to: CGPoint(x: centre.x, y: centre.y - 4))
            path.line(to: CGPoint(x: centre.x, y: centre.y + 3))
        }
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
        let label = font(11.5)
        let shown = min(width(of: line, label), changesBody.width - pad * 2)
        text(line, label, p.ink(0.5), at: CGPoint(x: changesBody.midX - shown / 2, y: centre.y + 26), width: shown)
    }

    private func drawMap(_ files: [FileChange], in area: CGRect, history: ChangeHistory, _ p: Palette) {
        guard area.height > 0 else { return }
        let byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let layout = Treemap.layout(files, in: area, groupInset: 3, gap: 2, labelHeight: 14)
        groups = layout.groups
        tiles = layout.tiles
        let date = now()

        for group in layout.groups {
            p.ink(0.045).setFill()
            NSBezierPath(roundedRect: group.rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
            let inner = group.rect.insetBy(dx: 3, dy: 3)
            if inner.height > 14 * 2.5, inner.width > 48 {
                let name =
                    group.directory.isEmpty
                    ? (controller.root.map { ($0 as NSString).lastPathComponent } ?? "/")
                    : (group.directory as NSString).lastPathComponent
                text(
                    Untrusted.text(name, limit: 60), font(9.5, .medium), p.ink(0.45),
                    at: CGPoint(x: inner.minX + 3, y: inner.minY), width: inner.width - 6)
            }
        }

        for tile in layout.tiles {
            guard let file = byPath[tile.path], tile.rect.width >= 1, tile.rect.height >= 1 else { continue }
            let colour = p.colour(for: file)
            let glow = CGFloat(history.recency(of: file.path, at: date))
            let isHovered = hovered == file.path
            let radius = min(3, tile.rect.width / 4, tile.rect.height / 4)
            let shape = NSBezierPath(roundedRect: tile.rect, xRadius: radius, yRadius: radius)
            colour.withAlphaComponent(0.26 + 0.5 * glow + (isHovered ? 0.14 : 0)).setFill()
            shape.fill()

            if file.status == .deleted {
                // Hatched: there is nothing left of it to fill.
                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                colour.withAlphaComponent(0.45).setStroke()
                let hatch = NSBezierPath()
                hatch.lineWidth = 1
                var x = tile.rect.minX - tile.rect.height
                while x < tile.rect.maxX {
                    hatch.move(to: CGPoint(x: x, y: tile.rect.maxY))
                    hatch.line(to: CGPoint(x: x + tile.rect.height, y: tile.rect.minY))
                    x += 5
                }
                hatch.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }

            let edge = NSBezierPath(roundedRect: tile.rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            edge.lineWidth = isHovered ? 1.5 : 1
            (isHovered ? p.ink(0.8) : colour.withAlphaComponent(0.6)).setStroke()
            edge.stroke()

            if file.isNew, tile.rect.width > 8, tile.rect.height > 8 {
                // A folded corner: new to the repository.
                let size = min(7, tile.rect.width / 3, tile.rect.height / 3)
                let corner = NSBezierPath()
                corner.move(to: CGPoint(x: tile.rect.maxX - size, y: tile.rect.minY))
                corner.line(to: CGPoint(x: tile.rect.maxX, y: tile.rect.minY))
                corner.line(to: CGPoint(x: tile.rect.maxX, y: tile.rect.minY + size))
                corner.close()
                colour.setFill()
                corner.fill()
            }

            if glow > 0 {
                let ring = NSBezierPath(
                    roundedRect: tile.rect.insetBy(dx: -1.5, dy: -1.5),
                    xRadius: radius + 1.5, yRadius: radius + 1.5)
                ring.lineWidth = 1.5
                p.accent.withAlphaComponent(glow).setStroke()
                ring.stroke()
            }

            let label = font(10, .medium)
            let name = Untrusted.text(file.name, limit: 80)
            let nameWidth = width(of: name, label)
            if tile.rect.width < min(nameWidth, 40) + 10, tile.rect.width >= 16,
                tile.rect.height > tile.rect.width * 2, tile.rect.height >= min(nameWidth, 40) + 10
            {
                // A tall, narrow tile is named down its length.
                NSGraphicsContext.saveGraphicsState()
                let transform = NSAffineTransform()
                transform.translateX(by: tile.rect.minX + 3, yBy: tile.rect.maxY - 5)
                transform.rotate(byDegrees: -90)
                transform.concat()
                text(name, label, p.ink(0.88), at: .zero, width: tile.rect.height - 10, truncation: .byTruncatingMiddle)
                NSGraphicsContext.restoreGraphicsState()
            } else if tile.rect.height >= 17, tile.rect.width >= min(nameWidth, 40) + 10 {
                text(
                    name, label, p.ink(0.88), at: CGPoint(x: tile.rect.minX + 5, y: tile.rect.minY + 3),
                    width: tile.rect.width - 10, truncation: .byTruncatingMiddle)
                if tile.rect.height >= 32, !file.isBinary {
                    text(
                        Self.counts(file), mono(9), p.ink(0.55),
                        at: CGPoint(x: tile.rect.minX + 5, y: tile.rect.minY + 16), width: tile.rect.width - 10)
                }
            }
        }
    }

    static func counts(_ file: FileChange) -> String {
        [file.added > 0 ? "+\(file.added)" : nil, file.removed > 0 ? "−\(file.removed)" : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func drawList(_ files: [FileChange], in area: CGRect, history: ChangeHistory, _ p: Palette) {
        // Whole rows only: a row cut by the edge reads as a smudge. When
        // some do not fit, the last place says how many more there are.
        var fitting = Int(area.height / rowHeight)
        guard fitting > 0 else { return }
        if files.count > fitting { fitting = max(1, Int((area.height - 16) / rowHeight)) }
        firstRow = min(max(0, firstRow), max(0, files.count - fitting))
        let date = now()
        for (offset, file) in files.dropFirst(firstRow).prefix(fitting).enumerated() {
            let rect = CGRect(
                x: area.minX, y: area.minY + CGFloat(offset) * rowHeight,
                width: area.width, height: rowHeight)
            rows.append((rect, file))
            drawRow(
                file, in: rect, glow: CGFloat(history.recency(of: file.path, at: date)),
                fill: CGFloat(history.fill(of: file, at: date)),
                sweep: history.filling(file.path, at: date).map { CGFloat($0) },
                edits: history.edits[file.path] ?? 0, p)
        }
        let above = firstRow
        let below = files.count - firstRow - fitting
        guard above > 0 || below > 0 else { return }
        let note = [above > 0 ? "\(above) above" : nil, below > 0 ? "\(below) more" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let small = font(9.5)
        let y = area.minY + CGFloat(fitting) * rowHeight + 1
        let noteWidth = width(of: note, small)
        text(note, small, p.ink(0.38), at: CGPoint(x: area.midX - noteWidth / 2, y: y))
    }

    private func drawRow(
        _ file: FileChange, in rect: CGRect, glow: CGFloat, fill: CGFloat, sweep: CGFloat?,
        edits: Int, _ p: Palette
    ) {
        let colour = p.colour(for: file)
        if hovered == file.path {
            p.ink(0.06).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        if glow > 0 {
            p.accent.withAlphaComponent(glow).setFill()
            NSBezierPath(
                roundedRect: CGRect(x: rect.minX - 9, y: rect.minY + 6, width: 2.5, height: rect.height - 12),
                xRadius: 1.25, yRadius: 1.25
            ).fill()
        }

        // What happened to it, in its map colour: a dot for changed, a plus
        // for new, a bar for gone.
        let mark = CGPoint(x: rect.minX + 4, y: rect.minY + 11)
        colour.setFill()
        colour.setStroke()
        switch file.status {
        case .modified:
            NSBezierPath(ovalIn: CGRect(x: mark.x - 3.5, y: mark.y - 3.5, width: 7, height: 7)).fill()
        case .added, .untracked:
            let plus = NSBezierPath()
            plus.lineWidth = 2
            plus.lineCapStyle = .round
            plus.move(to: CGPoint(x: mark.x - 3.5, y: mark.y))
            plus.line(to: CGPoint(x: mark.x + 3.5, y: mark.y))
            plus.move(to: CGPoint(x: mark.x, y: mark.y - 3.5))
            plus.line(to: CGPoint(x: mark.x, y: mark.y + 3.5))
            plus.stroke()
        case .deleted:
            NSBezierPath(roundedRect: CGRect(x: mark.x - 4, y: mark.y - 1, width: 8, height: 2), xRadius: 1, yRadius: 1)
                .fill()
        }

        let left = rect.minX + 16
        let numbers = mono(10)
        let counts = file.isBinary ? "bin" : Self.counts(file)
        let countsWidth = counts.isEmpty ? 0 : width(of: counts, numbers)
        let nameFont = font(12, file.status == .deleted ? .regular : .medium)
        let available = rect.maxX - left - countsWidth - 8
        let name = Untrusted.text(file.name, limit: 120)
        var x = left
        let nameOrigin = CGPoint(x: x, y: rect.minY + 3)
        let nameWidth = text(
            name, nameFont, p.ink(file.status == .deleted ? 0.5 : 0.9), at: nameOrigin,
            width: available, truncation: .byTruncatingMiddle)
        RowLight.name(
            at: nameOrigin, width: nameWidth, font: nameFont, colour: colour, fill: fill, sweep: sweep,
            glow: glow, ink: p.ink
        ) { self.text(name, nameFont, .white, at: nameOrigin, width: nameWidth + 0.5, truncation: .byTruncatingMiddle) }
        x += nameWidth
        // Edited again and again while watched: one dot a time, up to five.
        if edits > 1, x + 8 < left + available {
            let dots = min(edits, 5)
            for i in 0..<dots {
                p.mixed.withAlphaComponent(0.85).setFill()
                NSBezierPath(ovalIn: CGRect(x: x + 6 + CGFloat(i) * 4.5, y: rect.minY + 9.5, width: 3, height: 3))
                    .fill()
            }
            x += 6 + CGFloat(dots) * 4.5
        }
        if !file.directory.isEmpty, x + 24 < left + available {
            text(
                Untrusted.text(file.directory, limit: 120), font(10.5), p.ink(0.38),
                at: CGPoint(x: x + 7, y: rect.minY + 4), width: left + available - x - 7,
                truncation: .byTruncatingHead)
        }
        if !counts.isEmpty {
            if file.isBinary {
                text(counts, numbers, p.ink(0.4), at: CGPoint(x: rect.maxX, y: rect.minY + 4), right: true)
            } else {
                var right = rect.maxX
                if file.removed > 0 {
                    right -=
                        text(
                            "−\(file.removed)", numbers, p.removed, at: CGPoint(x: right, y: rect.minY + 4),
                            right: true) + 5
                }
                if file.added > 0 {
                    text("+\(file.added)", numbers, p.added, at: CGPoint(x: right, y: rect.minY + 4), right: true)
                }
            }
        }

        drawStrip(file, in: CGRect(x: left, y: rect.minY + 21, width: rect.maxX - left, height: 4), p)
    }

    /// The file's length as a track, and each hunk where it falls in it.
    private func drawStrip(_ file: FileChange, in track: CGRect, _ p: Palette) {
        p.ink(0.09).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        if file.status == .deleted {
            p.removed.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
            return
        }
        guard let lines = file.lineCount, lines > 0 else { return }
        let scale = track.width / CGFloat(lines)
        // Removals last, so a tick for lines that went shows over a
        // neighbouring addition.
        for hunk in file.hunks.sorted(by: { ($0.kind == .removed ? 1 : 0) < ($1.kind == .removed ? 1 : 0) }) {
            switch hunk.kind {
            case .added, .modified:
                let x = track.minX + CGFloat(max(0, hunk.newStart - 1)) * scale
                let w = max(2, CGFloat(hunk.newCount) * scale)
                (hunk.kind == .added ? p.added : p.mixed).setFill()
                NSBezierPath(
                    roundedRect: CGRect(
                        x: min(x, track.maxX - 2), y: track.minY, width: min(w, track.maxX - x), height: track.height),
                    xRadius: 1, yRadius: 1
                ).fill()
            case .removed:
                let x = track.minX + CGFloat(hunk.newStart) * scale
                p.removed.setFill()
                NSBezierPath(
                    roundedRect: CGRect(
                        x: min(max(track.minX, x - 1), track.maxX - 2), y: track.minY - 2,
                        width: 2, height: track.height + 4), xRadius: 1, yRadius: 1
                ).fill()
            }
        }
    }

    private func drawActivity(_ history: ChangeHistory, in area: CGRect, _ p: Palette) {
        guard area.height > 0 else { return }
        p.ink(0.08).setFill()
        CGRect(x: area.minX, y: area.minY, width: area.width, height: 1).fill()
        let slices = 60
        let counts = history.activity(slices: slices, span: 15 * 60, at: now())
        let chart = CGRect(x: area.minX, y: area.minY + 9, width: area.width, height: 18)
        let peak = Double(counts.max() ?? 0)
        let slot = chart.width / CGFloat(slices)
        for (i, count) in counts.enumerated() {
            let x = chart.minX + CGFloat(i) * slot
            if count == 0 {
                p.ink(0.10).setFill()
                CGRect(x: x, y: chart.maxY - 1, width: max(1, slot - 1.5), height: 1).fill()
                continue
            }
            // Square-rooted, like the map: one big write should not flatten
            // the small ones into the baseline.
            let height = max(2, chart.height * CGFloat((Double(count).squareRoot() / peak.squareRoot())))
            p.accent.withAlphaComponent(i == slices - 1 ? 1 : 0.7).setFill()
            NSBezierPath(
                roundedRect: CGRect(x: x, y: chart.maxY - height, width: max(1, slot - 1.5), height: height),
                xRadius: 1, yRadius: 1
            ).fill()
        }
        let small = font(9)
        text("15 min", small, p.ink(0.35), at: CGPoint(x: chart.minX, y: chart.maxY + 3))
        text("now", small, p.ink(0.35), at: CGPoint(x: chart.maxX, y: chart.maxY + 3), right: true)
    }

    private func drawBranchGlyph(at centre: CGPoint, colour: NSColor) {
        colour.setStroke()
        let line = NSBezierPath()
        line.lineWidth = 1.2
        line.lineCapStyle = .round
        line.move(to: CGPoint(x: centre.x - 3, y: centre.y - 4))
        line.line(to: CGPoint(x: centre.x - 3, y: centre.y + 4))
        line.move(to: CGPoint(x: centre.x + 3, y: centre.y - 2.5))
        line.curve(
            to: CGPoint(x: centre.x - 3, y: centre.y + 2.5),
            controlPoint1: CGPoint(x: centre.x + 3, y: centre.y + 1),
            controlPoint2: CGPoint(x: centre.x - 3, y: centre.y))
        line.stroke()
        colour.setFill()
        for point in [CGPoint(x: centre.x - 3, y: centre.y + 4.5), CGPoint(x: centre.x + 3, y: centre.y - 3.5)] {
            NSBezierPath(ovalIn: CGRect(x: point.x - 1.6, y: point.y - 1.6, width: 3.2, height: 3.2)).fill()
        }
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

    private enum Hit {
        case file(FileChange)
        case folder(String)
        case unchanged(String)
        case section(Section)
        /// The button at a section's header that makes it a pane.
        case separate(Section)

        var key: String {
            switch self {
            case .file(let file): file.path
            case .folder(let path), .unchanged(let path): path
            case .section(let section): "section:\(section)"
            case .separate(let section): "separate:\(section)"
            }
        }
    }

    private func hit(at point: CGPoint) -> Hit? {
        if let header = headerRects.first(where: { $0.rect.contains(point) }) {
            let onButton = separateButton(in: header.rect).contains(point)
            return onButton ? .separate(header.section) : .section(header.section)
        }
        guard isDashboard || expanded.contains(.changes), changesBody.contains(point) else { return nil }
        return file(at: point).map(Hit.file)
    }

    /// The file under a point, in the map or the list.
    func file(at point: CGPoint) -> FileChange? {
        if let row = rows.first(where: { $0.rect.contains(point) }) { return row.file }
        guard let tile = tiles.first(where: { $0.rect.contains(point) }) else { return nil }
        return controller.history.files.first { $0.path == tile.path }
    }

    public override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = hit(at: point)
        if hit?.key != hovered {
            hovered = hit?.key
            needsDisplay = true
        }
        switch hit {
        case .file(let file): toolTip = describe(file)
        case .folder(let path), .unchanged(let path): toolTip = Untrusted.text(path, limit: 200)
        case .section: toolTip = nil
        case .separate(let section): toolTip = "Move \(section.name) beside the terminals"
        case nil:
            toolTip = groups.first(where: { $0.rect.contains(point) })
                .map { Untrusted.text($0.directory.isEmpty ? "/" : $0.directory, limit: 200) }
        }
        switch hit {
        case .file, .folder, .section, .separate: NSCursor.pointingHand.set()
        case .unchanged, nil: NSCursor.arrow.set()
        }
    }

    public override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            needsDisplay = true
        }
        NSCursor.arrow.set()
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pressedSection = headerRects.first { $0.rect.contains(point) }?.section
        press.down(event)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let start = press.begins(event), let section = pressedSection else { return }
        onDragSection?(section, start)
    }

    public override func mouseUp(with event: NSEvent) {
        guard press.up() else { return }
        switch hit(at: convert(event.locationInWindow, from: nil)) {
        case .section(let section):
            toggle(section)
        case .separate(let section):
            hovered = nil
            separate(section)
        case .folder:
            break
        case .file(let file):
            if let root = controller.root { onOpen?(root, file) }
        case .unchanged, nil:
            break
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard changesBody.contains(convert(event.locationInWindow, from: nil)) else { return }
        let height = rowHeight
        wheel -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : height / 3)
        let rows = Int(wheel / height)
        guard rows != 0 else { return }
        wheel -= CGFloat(rows) * height
        firstRow += rows
        needsDisplay = true
    }

    private func describe(_ file: FileChange) -> String {
        Self.describe(file, history: controller.history)
    }

    /// A changed file in words, for a tooltip.
    static func describe(_ file: FileChange, history: ChangeHistory) -> String {
        var parts = [Untrusted.text(file.path, limit: 200)]
        var line: [String] = []
        switch file.status {
        case .added, .untracked: line.append("new")
        case .deleted: line.append("deleted")
        case .modified: break
        }
        if file.isBinary { line.append("binary") } else if !Self.counts(file).isEmpty { line.append(Self.counts(file)) }
        if let lines = file.lineCount { line.append("\(lines) lines") }
        let edits = history.edits[file.path] ?? 0
        if edits > 1 { line.append("changed \(edits) times since watching began") }
        if !line.isEmpty { parts.append(line.joined(separator: " · ")) }
        return parts.joined(separator: "\n")
    }
}
