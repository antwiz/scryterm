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

    let controller = ChangesController()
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

    /// The file tree, or the map and list. The tree shows a change among
    /// the files that did not change, which is what says *where* in the
    /// project an agent is working; the map says how big each change is.
    public enum Mode: Sendable { case tree, map }
    public var mode: Mode = .tree {
        didSet { if mode != oldValue { needsDisplay = true } }
    }
    /// Folders the user opened or closed; the rest open when they hold a
    /// change.
    private var expanded: [String: Bool] = [:]
    private var expandedRoot: String?
    private var treeRows: [(rect: CGRect, node: FileTree.Node)] = []
    private var firstTreeRow = 0
    /// The newest change the tree has already scrolled to.
    private var followed: Date?
    /// The tree stops following the agent for a while after the user
    /// scrolls it: they are looking at something.
    private var lastScroll = Date.distantPast
    private var modeButtons: [(rect: CGRect, mode: Mode)] = []
    private var glowTimer: Timer?
    private var tracking: NSTrackingArea?
    /// The time drawing uses; fixed by a capture so a screenshot is the same
    /// frame however long the capture took.
    var now: () -> Date = Date.init

    public override init(frame: NSRect) {
        super.init(frame: frame)
        controller.onUpdate = { [weak self] in self?.changed() }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    /// Whether the panel is on screen, which is the only time git runs.
    var isActive: Bool {
        get { controller.isActive }
        set {
            controller.isActive = newValue
            if !newValue { stopGlow() }
        }
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        needsDisplay = true
    }

    /// Points the panel at a directory's repository; called on the beat and
    /// when focus moves, and cheap when nothing changed.
    func follow(directory: String?) {
        controller.follow(directory: directory)
        let branch = controller.root.flatMap(BranchCache.read(from:))
        if branch != self.branch {
            self.branch = branch
            needsDisplay = true
        }
    }

    private func changed() {
        let paths = Set(controller.history.files.map(\.path))
        if let hovered, !paths.contains(hovered) { self.hovered = nil }
        needsDisplay = true
        startGlowIfNeeded()
    }

    // MARK: - Glow

    /// A file changed just now glows and fades over a few seconds. The
    /// timer exists only while something is fading.
    private func startGlowIfNeeded() {
        guard glowTimer == nil, window != nil, !isHiddenOrHasHiddenAncestor,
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
    }

    // MARK: - Colours

    struct Palette {
        var ink: NSColor
        var paper: NSColor
        var added: NSColor
        var removed: NSColor
        var mixed: NSColor
        var accent: NSColor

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
        }

        /// Green for a file that only grew, red for one that only shrank,
        /// amber between: a rewrite reads as neither.
        func colour(for file: FileChange) -> NSColor {
            let f = CGFloat(file.removedFraction)
            if f <= 0.5 { return added.blended(withFraction: f * 2, of: mixed) ?? added }
            return mixed.blended(withFraction: (f - 0.5) * 2, of: removed) ?? removed
        }

        func ink(_ alpha: CGFloat) -> NSColor { ink.withAlphaComponent(alpha) }
    }

    private var palette: Palette { Palette(theme ?? .defaults) }

    // MARK: - Layout

    private let pad: CGFloat = 14
    private let headerHeight: CGFloat = 60
    private let activityHeight: CGFloat = 46
    private let rowHeight: CGFloat = 32

    private struct Areas {
        var map: CGRect
        var list: CGRect
        var activity: CGRect
    }

    private func areas(fileCount: Int) -> Areas {
        let body = CGRect(
            x: pad, y: headerHeight + 10, width: bounds.width - pad * 2,
            height: bounds.height - headerHeight - activityHeight - 16)
        // The map takes what it needs to read, up to a little under half;
        // the list gets the rest, and is the part that scrolls.
        let wanted = min(body.width * 0.85, body.height * 0.45)
        let mapHeight = fileCount == 0 ? 0 : max(min(wanted, body.height - rowHeight * 2), 60)
        let map = CGRect(x: body.minX, y: body.minY, width: body.width, height: mapHeight)
        let listTop = map.maxY + (mapHeight > 0 ? 12 : 0)
        let list = CGRect(x: body.minX, y: listTop, width: body.width, height: max(0, body.maxY - listTop))
        let activity = CGRect(
            x: pad, y: bounds.height - activityHeight, width: bounds.width - pad * 2,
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
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        p.ink(0.10).setFill()
        CGRect(x: 0, y: 0, width: 1, height: bounds.height).fill()

        let history = controller.history
        let files = history.ordered
        drawHeader(files, p)

        let areas = areas(fileCount: files.count)
        tiles = []
        groups = []
        rows = []
        treeRows = []
        drawModeButtons(p)
        switch controller.state {
        case .outside:
            drawEmpty(symbol: .folder, line: "Not in a git repository", p)
        case .noGit:
            drawEmpty(symbol: .folder, line: "git was not found", p)
        case .failed:
            drawEmpty(symbol: .warning, line: "git could not read this repository", p)
        case .ready where !history.hasBaseline:
            break
        case .ready where mode == .tree && controller.tree.nodes.count > 1:
            drawTree(
                files,
                in: CGRect(
                    x: pad, y: headerHeight + 8, width: bounds.width - pad * 2,
                    height: bounds.height - headerHeight - activityHeight - 12),
                history: history, p)
        case .ready where files.isEmpty:
            drawEmpty(symbol: .check, line: "No changes since the last commit", p)
        case .ready:
            drawMap(files, in: areas.map, history: history, p)
            drawList(files, in: areas.list, history: history, p)
        }
        drawActivity(history, in: areas.activity, p)
    }

    private func drawHeader(_ files: [FileChange], _ p: Palette) {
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

        p.ink(0.08).setFill()
        CGRect(x: pad, y: headerHeight - 1, width: bounds.width - pad * 2, height: 1).fill()
    }

    private enum EmptySymbol { case folder, check, warning }

    private func drawEmpty(symbol: EmptySymbol, line: String, _ p: Palette) {
        let centre = CGPoint(x: bounds.midX, y: headerHeight + (bounds.height - headerHeight - activityHeight) * 0.38)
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
        let shown = min(width(of: line, label), bounds.width - pad * 2)
        text(line, label, p.ink(0.5), at: CGPoint(x: bounds.midX - shown / 2, y: centre.y + 26), width: shown)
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
        drawNameFill(
            name, nameFont, at: nameOrigin, width: nameWidth, colour: colour, fill: fill, sweep: sweep,
            glow: glow, p)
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

    /// While a file is being worked on, its name fills from the left with
    /// its colour, strongest at the left and fading into the plain text
    /// toward the edge the change has reached, so the fill has no seam.
    /// Each edit grows it from where it was, with a sheen running across,
    /// and it fades with the file's glow: a coloured name is a file being
    /// written now. At rest the name is plain.
    ///
    /// In the tree, `span` is the row's light, so the name is coloured
    /// exactly where its row is lit; in the list the fill is the name's
    /// own. The extent is the square root of the coverage, as tile area is
    /// of the lines: linear, a three-line fix in a long file fills nothing.
    private func drawNameFill(
        _ name: String, _ font: NSFont, at origin: CGPoint, width: CGFloat,
        colour: NSColor, fill: CGFloat, sweep: CGFloat?, glow: CGFloat, _ p: Palette,
        span: ClosedRange<CGFloat>? = nil
    ) {
        guard glow > 0, fill > 0, width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let height = ceil(font.ascender - font.descender + font.leading) + 2
        let lit = span ?? origin.x...(origin.x + max(2, (width * fill.squareRoot()).rounded()))
        let band = CGRect(x: origin.x, y: origin.y, width: min(width, lit.upperBound - origin.x), height: height)
        guard band.width > 0 else { return }
        // Full strength for the first few seconds, then fading out with
        // the glow, so a file edited every few seconds stays filled.
        let strength = min(1, glow * 1.6)
        // Lifted toward the text so a dark red or green name still reads.
        let base = (colour.blended(withFraction: 0.12, of: p.ink) ?? colour).withAlphaComponent(strength)
        let middle = (colour.blended(withFraction: 0.45, of: p.ink) ?? colour).withAlphaComponent(strength)
        let plain = p.ink.withAlphaComponent(0)

        context.saveGState()
        context.clip(to: band)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        text(name, font, .white, at: origin, width: width + 0.5, truncation: .byTruncatingMiddle)
        // Only the glyphs just drawn take the colour.
        context.setBlendMode(.sourceIn)
        let colours = [base.cgColor, middle.cgColor, plain.cgColor] as CFArray
        if let gradient = CGGradient(
            colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours,
            locations: [0, 0.6, 1])
        {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: lit.lowerBound, y: 0),
                end: CGPoint(x: lit.upperBound, y: 0),
                options: [.drawsBeforeStartLocation])
        }
        if let sweep {
            // A sheen crossing the fill once per edit: the same lines
            // rewritten move no edge, and still happened.
            context.setBlendMode(.sourceAtop)
            let centre = band.minX + (band.width + 40) * sweep - 20
            let shine = p.ink.withAlphaComponent(0.9 * (1 - sweep * sweep))
            let clear = p.ink.withAlphaComponent(0)
            if let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                colors: [clear.cgColor, shine.cgColor, clear.cgColor] as CFArray,
                locations: [0, 0.5, 1])
            {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: centre - 18, y: 0),
                    end: CGPoint(x: centre + 18, y: 0), options: [])
            }
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: - Tree

    private let treeRowHeight: CGFloat = 22
    private let indentStep: CGFloat = 12

    /// What a folder holds: how many changed files, and the liveliest one.
    private struct Held {
        var count = 0
        var glow: Double = 0
        var file: FileChange?
    }

    private func isOpen(_ node: FileTree.Node, _ held: [String: Held]) -> Bool {
        expanded[node.path] ?? (held[node.path] != nil)
    }

    private func drawTree(_ files: [FileChange], in area: CGRect, history: ChangeHistory, _ p: Palette) {
        let tree = controller.tree
        if expandedRoot != controller.root {
            expanded = [:]
            expandedRoot = controller.root
            firstTreeRow = 0
        }
        let date = now()
        let byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var held: [String: Held] = [:]
        for file in files {
            let glow = history.recency(of: file.path, at: date)
            for folder in FileTree.ancestors(of: file.path) {
                held[folder, default: Held()].count += 1
                if glow > (held[folder]?.glow ?? 0) {
                    held[folder]?.glow = glow
                    held[folder]?.file = file
                }
            }
        }
        let rows = tree.rows { isOpen($0, held) }
        let fitting = max(1, Int(area.height / treeRowHeight))

        // Follow the agent: bring the file changed last into view, unless
        // the user scrolled lately, or it is inside a folder they closed --
        // then the folder lights up instead.
        if let newest = history.changedAt.max(by: { $0.value < $1.value }), newest.value != followed {
            followed = newest.value
            if date.timeIntervalSince(lastScroll) > 4,
                let index = rows.firstIndex(where: { tree.nodes[$0.node].path == newest.key }),
                index < firstTreeRow || index >= firstTreeRow + fitting
            {
                firstTreeRow = index - fitting / 3
            }
        }
        firstTreeRow = min(max(0, firstTreeRow), max(0, rows.count - fitting))

        for (offset, row) in rows.dropFirst(firstTreeRow).prefix(fitting).enumerated() {
            let node = tree.nodes[row.node]
            let rect = CGRect(
                x: area.minX, y: area.minY + CGFloat(offset) * treeRowHeight,
                width: area.width, height: treeRowHeight)
            treeRows.append((rect, node))
            drawTreeRow(
                node, depth: row.depth, open: node.isDirectory && isOpen(node, held), in: rect,
                file: byPath[node.path], held: held[node.path], history: history, at: date, p)
        }

        if rows.count > fitting {
            // Where the window onto the tree sits, as a thin bar at the edge.
            let track = CGRect(x: bounds.width - 5, y: area.minY, width: 2, height: CGFloat(fitting) * treeRowHeight)
            let thumbHeight = max(16, track.height * CGFloat(fitting) / CGFloat(rows.count))
            let thumbY =
                track.minY + (track.height - thumbHeight) * CGFloat(firstTreeRow) / CGFloat(rows.count - fitting)
            p.ink(0.16).setFill()
            NSBezierPath(
                roundedRect: CGRect(x: track.minX, y: thumbY, width: track.width, height: thumbHeight),
                xRadius: 1, yRadius: 1
            ).fill()
        }
    }

    private func drawTreeRow(
        _ node: FileTree.Node, depth: Int, open: Bool, in rect: CGRect, file: FileChange?,
        held: Held?, history: ChangeHistory, at date: Date, _ p: Palette
    ) {
        if hovered == node.path {
            p.ink(0.06).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: -6, dy: 0.5), xRadius: 4, yRadius: 4).fill()
        }
        let indent = min(CGFloat(depth) * indentStep, rect.width * 0.5)
        for level in 0..<depth where CGFloat(level) * indentStep < indent {
            p.ink(0.07).setFill()
            CGRect(x: rect.minX + CGFloat(level) * indentStep + 4, y: rect.minY, width: 1, height: rect.height).fill()
        }
        let x0 = rect.minX + indent
        let mid = rect.midY

        var glow: CGFloat = 0
        var fill: CGFloat = 1
        var sweep: CGFloat?
        var colour = p.accent
        var nameFont = font(11.5)
        var alpha: CGFloat = 0.5
        var trailing: [(String, NSColor)] = []

        if node.isDirectory {
            // A chevron, turned down when open.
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
            p.ink(held == nil ? 0.35 : 0.6).setStroke()
            chevron.stroke()
            nameFont = font(11.5, .medium)
            alpha = held == nil ? 0.62 : 0.85
            if let held {
                // An open folder lights more softly than a closed one: its
                // file is in view below it, and the path to it is context.
                glow = CGFloat(held.glow) * (open ? 0.5 : 1)
                if let file = held.file { colour = p.colour(for: file) }
                trailing = [("\(held.count)", p.ink(0.42))]
            }
        } else if let file {
            colour = p.colour(for: file)
            colour.setFill()
            colour.setStroke()
            let mark = CGPoint(x: x0 + 4.5, y: mid)
            switch file.status {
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
                    roundedRect: CGRect(x: mark.x - 3.5, y: mark.y - 0.8, width: 7, height: 1.6),
                    xRadius: 0.8, yRadius: 0.8
                ).fill()
            }
            nameFont = font(11.5, .medium)
            alpha = file.status == .deleted ? 0.45 : 0.92
            glow = CGFloat(history.recency(of: file.path, at: date))
            fill = CGFloat(history.fill(of: file, at: date))
            sweep = history.filling(file.path, at: date).map { CGFloat($0) }
            if file.isBinary {
                trailing = [("bin", p.ink(0.4))]
            } else {
                if file.added > 0 { trailing.append(("+\(file.added)", p.added)) }
                if file.removed > 0 { trailing.append(("−\(file.removed)", p.removed)) }
            }
        } else {
            // Unchanged: a faint dot, so the column of marks stays a column.
            p.ink(0.18).setFill()
            NSBezierPath(ovalIn: CGRect(x: x0 + 3.5, y: mid - 1, width: 2, height: 2)).fill()
        }

        let numbers = mono(9.5)
        let trailingWidth = trailing.reduce(0) { $0 + width(of: $1.0, numbers) + 5 }
        var fillRect: CGRect?
        if !(node.isDirectory && open) {
            // An open folder's change is in view below it; only a closed
            // one lights its row, standing in for the files it hides. The
            // fill stops short of the counts, so a whole file is a full bar
            // and the numbers stay clear.
            let end = rect.maxX - trailingWidth - 2
            fillRect = CGRect(x: x0 - 3, y: rect.minY + 1, width: max(0, end - (x0 - 3)), height: rect.height - 2)
            drawRowFill(
                fillRect!, colour: colour, fill: fill, sweep: sweep, glow: glow,
                seed: node.path, at: date, p)
        }
        if glow > 0, !(node.isDirectory && open) {
            p.accent.withAlphaComponent(glow).setFill()
            NSBezierPath(
                roundedRect: CGRect(x: rect.minX - 9, y: rect.minY + 4, width: 2.5, height: rect.height - 8),
                xRadius: 1.25, yRadius: 1.25
            ).fill()
        }

        var right = rect.maxX
        for (label, tint) in trailing.reversed() {
            right -= text(label, numbers, tint, at: CGPoint(x: right, y: rect.minY + 5), right: true) + 5
        }
        let nameX = x0 + 14
        let origin = CGPoint(x: nameX, y: rect.minY + 3.5)
        let name = Untrusted.text(node.name, limit: 120)
        let shown = text(
            name, nameFont, p.ink(alpha), at: origin, width: max(0, right - nameX - 4),
            truncation: .byTruncatingMiddle)
        if file?.status == .deleted {
            p.ink(0.4).setFill()
            CGRect(x: nameX, y: mid, width: shown, height: 1).fill()
        }
        drawNameFill(
            name, nameFont, at: origin, width: shown, colour: colour, fill: fill, sweep: sweep,
            glow: glow, p,
            span: fillRect.map { $0.minX...RowWave(rect: $0, fill: fill, time: 0).base })
    }

    /// The row lit from the left, as far as the change reaches through the
    /// file: strongest at the left and fading toward the edge, which is a
    /// pixelated wave running down the row and shedding sparks. It is what
    /// makes the part of the tree being written visible from across the
    /// room; the name's own fill is what reads up close.
    ///
    /// Everything moving here is a function of the time, never stepped,
    /// so it costs nothing between frames and a capture draws one frame.
    /// It moves only while the file glows, which is while the glow timer
    /// already runs.
    private func drawRowFill(
        _ rect: CGRect, colour: NSColor, fill: CGFloat, sweep: CGFloat?, glow: CGFloat,
        seed: String, at date: Date, _ p: Palette
    ) {
        guard glow > 0, fill > 0, rect.width > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let strength = min(1, glow * 1.6)
        let wave = RowWave(rect: rect, fill: fill, time: date.timeIntervalSinceReferenceDate)
        let space = CGColorSpace(name: CGColorSpace.sRGB)

        // The body: solid colour at the left, thinning toward the wave.
        context.saveGState()
        let body = CGRect(x: rect.minX, y: rect.minY, width: wave.base - rect.minX, height: rect.height)
        context.clip(to: body)
        NSBezierPath(
            roundedRect: CGRect(x: body.minX, y: body.minY, width: body.width + 8, height: body.height),
            xRadius: 4, yRadius: 4
        ).addClip()
        let colours =
            [
                colour.withAlphaComponent(0.62 * strength), colour.withAlphaComponent(0.4 * strength),
                colour.withAlphaComponent(RowWave.tail * strength),
            ].map(\.cgColor) as CFArray
        if let gradient = CGGradient(colorsSpace: space, colors: colours, locations: [0, 0.45, 1]) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: wave.base, y: 0),
                options: [.drawsAfterEndLocation])
        }
        if let sweep {
            // A sheen crossing the fill once per edit: the same lines
            // rewritten move no edge, and still happened.
            let centre = rect.minX + (wave.base - rect.minX + 60) * sweep - 30
            let shine = colour.withAlphaComponent(0.35 * (1 - sweep * sweep))
            if let gradient = CGGradient(
                colorsSpace: space,
                colors: [
                    shine.withAlphaComponent(0).cgColor, shine.cgColor,
                    shine.withAlphaComponent(0).cgColor,
                ] as CFArray,
                locations: [0, 0.5, 1])
            {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: centre - 30, y: 0),
                    end: CGPoint(x: centre + 30, y: 0), options: [])
            }
        }
        context.restoreGState()

        // The edge: a column of blocks per art row, as long as the wave is
        // there, its crest lifted toward the text like foam, and a stray
        // block past it now and then where the edge is breaking up.
        let px = RowWave.pixel
        let foam = colour.blended(withFraction: 0.3, of: p.ink) ?? colour
        let frame = UInt64(max(0, (wave.time * 8).rounded(.down)))
        for row in 0..<wave.rows {
            let y = rect.minY + CGFloat(row) * px
            let blocks = wave.blocks(row: row, at: wave.time)
            for column in 0..<blocks {
                let crest = column == blocks - 1
                (crest ? foam : colour).withAlphaComponent((crest ? 0.7 : RowWave.tail) * strength).setFill()
                CGRect(x: wave.base + CGFloat(column) * px, y: y, width: px, height: px).fill()
            }
            var spray = Spark.Random(Spark.hash(seed) ^ UInt64(row) &* 0x9E37_79B9 ^ frame &* 0xC2B2_AE3D)
            if spray.unit() < 0.3 {
                foam.withAlphaComponent(0.5 * strength).setFill()
                CGRect(x: wave.base + CGFloat(blocks + 1) * px, y: y, width: px, height: px).fill()
            }
        }

        // Sparks thrown off the edge, drifting right and fading.
        for spark in Spark.live(seed: seed, wave: wave) {
            foam.withAlphaComponent(spark.alpha * strength).setFill()
            CGRect(x: spark.origin.x, y: spark.origin.y, width: spark.size, height: spark.size).fill()
        }
    }

    /// Two small buttons at the header's right: the tree, and the map.
    private func drawModeButtons(_ p: Palette) {
        modeButtons = []
        guard controller.root != nil, controller.state == .ready else { return }
        let size = CGSize(width: 22, height: 18)
        var x = bounds.width - pad - size.width * 2 - 2
        for option in [Mode.tree, .map] {
            let rect = CGRect(x: x, y: 11, width: size.width, height: size.height)
            modeButtons.append((rect, option))
            let selected = option == mode
            if selected || hovered == "mode:\(option)" {
                p.ink(selected ? 0.10 : 0.05).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            }
            let tint = p.ink(selected ? 0.85 : 0.4)
            tint.setFill()
            let c = CGPoint(x: rect.midX, y: rect.midY)
            switch option {
            case .tree:
                // Rows, indented as a tree's are.
                for (i, inset) in [0, 3, 3, 0].enumerated() {
                    CGRect(
                        x: c.x - 5 + CGFloat(inset), y: c.y - 5 + CGFloat(i) * 3, width: 10 - CGFloat(inset),
                        height: 1.6
                    ).fill()
                }
            case .map:
                for r in [
                    CGRect(x: c.x - 5, y: c.y - 5, width: 5.5, height: 10),
                    CGRect(x: c.x + 1.5, y: c.y - 5, width: 3.5, height: 4.5),
                    CGRect(x: c.x + 1.5, y: c.y + 0.5, width: 3.5, height: 4.5),
                ] {
                    NSBezierPath(roundedRect: r, xRadius: 1, yRadius: 1).fill()
                }
            }
            x += size.width + 2
        }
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
        case mode(Mode)

        var key: String {
            switch self {
            case .file(let file): file.path
            case .folder(let path), .unchanged(let path): path
            case .mode(let mode): "mode:\(mode)"
            }
        }
    }

    private func hit(at point: CGPoint) -> Hit? {
        if let button = modeButtons.first(where: { $0.rect.contains(point) }) { return .mode(button.mode) }
        if let row = treeRows.first(where: { $0.rect.insetBy(dx: -6, dy: 0).contains(point) }) {
            if row.node.isDirectory { return .folder(row.node.path) }
            if let file = controller.history.files.first(where: { $0.path == row.node.path }) { return .file(file) }
            return .unchanged(row.node.path)
        }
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
        case .mode(let mode): toolTip = mode == .tree ? "Show the file tree" : "Show the map of changes"
        case nil:
            toolTip = groups.first(where: { $0.rect.contains(point) })
                .map { Untrusted.text($0.directory.isEmpty ? "/" : $0.directory, limit: 200) }
        }
        switch hit {
        case .file, .folder, .mode: NSCursor.pointingHand.set()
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

    public override func mouseUp(with event: NSEvent) {
        switch hit(at: convert(event.locationInWindow, from: nil)) {
        case .mode(let mode):
            self.mode = mode
        case .folder(let path):
            let held = controller.history.files.contains { $0.path.hasPrefix(path + "/") }
            expanded[path] = !(expanded[path] ?? held)
            needsDisplay = true
        case .file(let file):
            if let root = controller.root { onOpen?(root, file) }
        case .unchanged, nil:
            break
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        let height = mode == .tree ? treeRowHeight : rowHeight
        wheel -= event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : height / 3)
        let rows = Int(wheel / height)
        guard rows != 0 else { return }
        wheel -= CGFloat(rows) * height
        if mode == .tree {
            firstTreeRow += rows
            lastScroll = now()
        } else {
            firstRow += rows
        }
        needsDisplay = true
    }

    private func describe(_ file: FileChange) -> String {
        var parts = [Untrusted.text(file.path, limit: 200)]
        var line: [String] = []
        switch file.status {
        case .added, .untracked: line.append("new")
        case .deleted: line.append("deleted")
        case .modified: break
        }
        if file.isBinary { line.append("binary") } else if !Self.counts(file).isEmpty { line.append(Self.counts(file)) }
        if let lines = file.lineCount { line.append("\(lines) lines") }
        let edits = controller.history.edits[file.path] ?? 0
        if edits > 1 { line.append("changed \(edits) times since watching began") }
        if !line.isEmpty { parts.append(line.joined(separator: " · ")) }
        return parts.joined(separator: "\n")
    }
}

/// The leading edge of a lit row: a wave of art pixels running down it.
/// Each art row of blocks reaches out from `base` by as many blocks as
/// the wave is high there, so the edge is a stair-stepped curve rather
/// than a line, and it moves down the row as time passes.
struct RowWave {
    /// One art pixel, in points: two device pixels on a Retina display.
    static let pixel: CGFloat = 2
    /// How far the wave reaches past its base at its crest, in blocks.
    static let reach = 5
    /// The body's alpha where it meets the wave, which the blocks carry on.
    static let tail: CGFloat = 0.24

    let rect: CGRect
    let time: TimeInterval
    /// Where the solid body ends and the blocks begin: the change's extent
    /// less the wave, so the crests land on the extent itself.
    let base: CGFloat
    let rows: Int

    init(rect: CGRect, fill: CGFloat, time: TimeInterval) {
        self.rect = rect
        self.time = time
        let extent = max(CGFloat(Self.reach + 3) * Self.pixel, rect.width * fill.squareRoot())
        base = (rect.minX + extent - CGFloat(Self.reach) * Self.pixel).rounded()
        rows = max(1, Int(rect.height / Self.pixel))
    }

    /// The wave's height at an art row: two sines at different speeds, so
    /// it does not visibly repeat, rounded to whole blocks.
    func blocks(row: Int, at time: TimeInterval) -> Int {
        let y = Double(row)
        let swell = sin(y * 0.85 - time * 5.2) * 0.65 + sin(y * 0.37 + time * 2.3) * 0.35
        return max(1, Int(((swell + 1) / 2 * Double(Self.reach)).rounded()) + 1)
    }
}

/// A spark thrown off a lit row's edge. Each is a function of its seed
/// and age, born on a fixed schedule, so nothing is stored or stepped: the
/// sparks alive at a moment are the ones born in the lifetime before it.
struct Spark {
    var origin: CGPoint
    var size: CGFloat
    var alpha: CGFloat

    static let lifetime: TimeInterval = 0.9
    static let interval: TimeInterval = 0.07

    static func live(seed: String, wave: RowWave) -> [Spark] {
        let key = hash(seed)
        let now = wave.time
        let newest = Int64((now / interval).rounded(.down))
        let span = Int64((lifetime / interval).rounded(.up))
        var sparks: [Spark] = []
        for born in (newest - span)...newest {
            let age = now - Double(born) * interval
            guard age >= 0, age < lifetime else { continue }
            var random = Random(key ^ UInt64(bitPattern: born) &* 0xBF58_476D_1CE4_E5B9)
            let row = Int(random.unit() * Double(wave.rows))
            let birth = Double(born) * interval
            let start = CGPoint(
                x: wave.base + CGFloat(wave.blocks(row: row, at: birth)) * RowWave.pixel,
                y: wave.rect.minY + CGFloat(row) * RowWave.pixel)
            let speed = 12 + random.unit() * 16
            let rise = (random.unit() - 0.65) * 14
            let t = CGFloat(age)
            let size: CGFloat = random.unit() < 0.7 ? RowWave.pixel : RowWave.pixel / 2
            // Snapped to whole points, so a spark moves as pixel art does.
            let x = (start.x + CGFloat(speed) * t).rounded()
            let y = (start.y + CGFloat(rise) * t).rounded()
            guard y >= wave.rect.minY - 3, y + size <= wave.rect.maxY + 3 else { continue }
            let fade = 1 - age / lifetime
            sparks.append(Spark(origin: CGPoint(x: x, y: y), size: size, alpha: CGFloat(fade * fade)))
        }
        return sparks
    }

    /// FNV-1a: stable across launches, unlike `Hasher`, so a capture of
    /// the same moment throws the same sparks.
    static func hash(_ string: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in string.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01B3 }
        return h
    }

    struct Random {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    }
}
