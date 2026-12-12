import AppKit
import TTYAttention
import TTYChanges
import TTYIntegrations
import TTYTheme

/// The History section: the repository's commits drawn in art pixels.
///
/// - A skyline across the top, a column of bricks per commit, oldest at the
///   left, as tall as the commit was big: the shape of the session at a
///   glance, and a way to jump to any commit in it.
/// - The commits below as a track: lanes and their merges stepped on the
///   pixel lattice, each commit a coin -- or a spark, for a commit a coding
///   agent co-wrote -- and branches and tags as small flags.
/// - A selected commit opens on its files as a mosaic, a tile per file
///   sized by its change, and as a list. A file opens in the editor with the
///   lines that commit wrote picked out.
///
/// git runs only while the section is open: once on opening, and again
/// when HEAD moves. Uncommitted work comes from the Changes snapshot, so
/// nothing reads the tree twice. Nothing animates.
@MainActor
final class HistoryView: NSView, PanelBody {
    var view: NSView { self }
    let title = "History"
    var onChange: (() -> Void)?
    /// A commit's file to open in the editor, picked out by that commit.
    var onOpenFile: ((_ root: String, _ commit: Commit, _ file: FileChange) -> Void)?
    /// A commit to show whole, as a diff typed into a split.
    var onShowCommit: ((_ root: String, _ commit: Commit) -> Void)?
    var now: () -> Date = Date.init
    /// Where git is; nil when it is not installed, which leaves the section out.
    var git: GitChanges? = GitChanges.locate()

    var isActive = false
    var isExpanded = false {
        didSet {
            guard isExpanded != oldValue else { return }
            if isExpanded { refresh(force: true) }
        }
    }

    /// The working tree's changes, from the Changes snapshot.
    var working: [FileChange] = [] {
        didSet {
            guard working != oldValue else { return }
            needsDisplay = true
            onChange?()
        }
    }

    private(set) var root: String?
    private(set) var commits: [Commit] = []
    private var rows: [CommitGraph.Row] = []
    private var selected: String?
    private var files: [String: [FileChange]] = [:]
    /// Commits whose whole file list is shown; the rest show the first few,
    /// since the mosaic already shows them all.
    private var showingAll: Set<String> = []
    private let fewFiles = 10
    private var signature: String?
    private var fetching = false
    private var pending = false
    private var offset: CGFloat = 0
    private var theme: ResolvedTheme?
    /// The theme's own drawings, for the parts it redraws.
    private var icons: ThemeIcons?
    private var targets: [(rect: CGRect, action: Action)] = []
    private var tracking: NSTrackingArea?

    private enum Action {
        case column(String)
        case commit(String)
        case working
        case file(String, FileChange)
        case showWhole(String)
        case allFiles(String)
        case copyHash(String)
    }

    override var isFlipped: Bool { true }

    // MARK: - PanelBody

    var badge: String? {
        guard let root, let branch = BranchCache.read(from: root) else { return nil }
        return Untrusted.text(branch, limit: 40)
    }

    var hasContent: Bool { root != nil && git != nil && !commits.isEmpty }

    var mark: SectionMark {
        if !working.isEmpty {
            return SectionMark(
                label: "\(working.count) uncommitted",
                bar: (working.reduce(0) { $0 + $1.added }, working.reduce(0) { $0 + $1.removed }))
        }
        guard let latest = commits.first else { return .none }
        return SectionMark(label: Self.age(of: latest.date, now: now()))
    }

    var preferredHeight: CGFloat { skylineHeight + contentHeight + 4 }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        icons = ThemeIcons(theme.icons)
        needsDisplay = true
    }

    func follow(directory: String?, repository: String?) {
        guard repository != root else { return }
        root = repository
        commits = []
        rows = []
        files = [:]
        selected = nil
        signature = nil
        offset = 0
        needsDisplay = true
        onChange?()
        // Whether there is a history at all decides whether the section is
        // drawn, so a repository is read once even while it is collapsed.
        if isActive || isExpanded { refresh(force: true) }
    }

    /// The repository changed on disk. Its history is read again only when
    /// HEAD moved: a write to a file changes the working tree, not history.
    func repositoryChanged() {
        guard isExpanded else { return }
        refresh(force: false)
    }

    private func refresh(force: Bool) {
        guard let root, let git else { return }
        let repository = GitRepository.read(root: root)
        let signature = (repository?.branch ?? "") + "@" + (repository?.head ?? "")
        guard force || signature != self.signature || commits.isEmpty else { return }
        guard !fetching else {
            pending = true
            return
        }
        fetching = true
        Task.detached(priority: .utility) {
            let found = (try? git.log(root: root)) ?? []
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.fetching = false
                guard self.root == root else { return }
                self.signature = signature
                self.commits = found
                self.rows = CommitGraph.rows(found)
                if let selected = self.selected, !found.contains(where: { $0.hash == selected }) {
                    self.selected = nil
                }
                self.needsDisplay = true
                self.onChange?()
                if self.pending {
                    self.pending = false
                    self.refresh(force: false)
                }
            }
        }
    }

    func select(_ hash: String?) {
        selected = selected == hash ? nil : hash
        needsDisplay = true
        onChange?()
        guard let hash = selected, files[hash] == nil, let root, let git else { return }
        Task.detached(priority: .utility) {
            let found = (try? git.files(ofCommit: hash, root: root)) ?? []
            await MainActor.run { [weak self] in
                guard let self, self.root == root else { return }
                self.files[hash] = found
                self.needsDisplay = true
                self.onChange?()
            }
        }
    }

    // MARK: - Geometry

    private var palette: ChangesView.Palette { ChangesView.Palette(theme ?? .defaults) }
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    /// One art pixel, in points, snapped to whole device pixels.
    private var px: CGFloat { PixelArt.pixel(2, scale: scale) }
    private let pad: CGFloat = 12
    /// Art pixels per row and per lane.
    private let rowArt = 13
    private let laneArt = 6
    private let skylineArt = 16
    private var rowHeight: CGFloat { CGFloat(rowArt) * px }
    private var skylineHeight: CGFloat { CGFloat(skylineArt + 6) * px }
    private var fileRow: CGFloat { 9 * px }
    private var mosaicHeight: CGFloat { CGFloat(bounds.width > 520 ? 30 : 16) * px }

    private var detailHeight: CGFloat {
        guard let selected, let list = files[selected] else { return selected == nil ? 0 : rowHeight }
        let shown = shownFiles(list, of: selected).count
        let more = shown < list.count ? fileRow : 0
        return mosaicHeight + 2 * px + CGFloat(shown) * fileRow + more + 11 * px
    }

    private var contentHeight: CGFloat {
        CGFloat(commits.count + (working.isEmpty ? 0 : 1)) * rowHeight + detailHeight
    }

    private var graphWidth: CGFloat {
        CGFloat((rows.map(\.width).max() ?? 1) * laneArt) * px
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let p = palette
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        targets = []
        guard !commits.isEmpty else { return }
        drawSkyline(p)

        let top = skylineHeight
        NSGraphicsContext.saveGraphicsState()
        CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top).clip()
        var y = top - offset
        if !working.isEmpty {
            drawWorking(at: y, p)
            y += rowHeight
        }
        for (index, commit) in commits.enumerated() {
            if y + rowHeight >= top, y <= bounds.height {
                drawRow(commit, rows[index], at: y, p)
            }
            y += rowHeight
            if commit.hash == selected {
                drawDetail(of: commit, at: y, p)
                y += detailHeight
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        targets.removeAll { $0.rect.maxY < top && !isSkyline($0.action) }
    }

    private func isSkyline(_ action: Action) -> Bool {
        if case .column = action { return true }
        return false
    }

    /// A column of bricks per commit, oldest at the left; the uncommitted
    /// work, if any, a dashed column at the right end.
    private func drawSkyline(_ p: ChangesView.Palette) {
        let canvas = PixelCanvas(origin: CGPoint(x: pad, y: 3 * px), px: px)
        let columns = Int((bounds.width - pad * 2) / px) / 3
        let pending = working.isEmpty ? 0 : 1
        let shown = Array(commits.prefix(max(0, columns - pending)).reversed())
        let ground = skylineArt
        canvas.fill(0, ground, width: columns * 3, height: 1, p.ink(0.14))
        for (index, commit) in shown.enumerated() {
            let x = index * 3
            let height = Self.storeys(commit.added + commit.removed, of: skylineArt - 2)
            let lit = commit.hash == selected
            let colour: NSColor =
                commit.isMerge ? p.ink(0.28) : commit.agent != nil ? p.accent : p.ink(lit ? 0.85 : 0.55)
            canvas.fill(x, ground - height, width: 2, height: height, lit ? colour : colour.withAlphaComponent(0.85))
            // A lit window in each storey, so a tall commit reads as a building.
            if height >= 4 {
                for storey in stride(from: ground - height + 1, to: ground - 1, by: 3) {
                    canvas.fill(x, storey, width: 1, height: 1, p.paper.withAlphaComponent(0.35))
                }
            }
            if lit {
                canvas.fill(x, ground + 2, width: 2, height: 1, p.accent)
                canvas.fill(x, ground + 3, width: 2, height: 1, p.accent.withAlphaComponent(0.5))
            }
            targets.append((canvas.rect(x, 0, width: 3, height: ground + 4), .column(commit.hash)))
        }
        if pending == 1 {
            let x = shown.count * 3
            let height = Self.storeys(working.reduce(0) { $0 + $1.weight }, of: skylineArt - 2)
            for y in stride(from: ground - height, to: ground, by: 2) {
                canvas.fill(x, y, width: 2, height: 1, p.mixed)
            }
            targets.append((canvas.rect(x, 0, width: 3, height: ground + 4), .working))
        }
    }

    /// How tall a change of `lines` stands: by doublings, so a hundred-line
    /// commit beside a three-line fix still leaves the fix visible.
    static func storeys(_ lines: Int, of most: Int) -> Int {
        guard lines > 0 else { return 1 }
        return min(most, 1 + Int((log2(Double(lines + 1)) * 1.3).rounded()))
    }

    private func drawWorking(at y: CGFloat, _ p: ChangesView.Palette) {
        let canvas = PixelCanvas(origin: CGPoint(x: pad, y: y), px: px)
        let rect = CGRect(x: 4, y: y, width: bounds.width - 8, height: rowHeight)
        targets.append((rect, .working))
        let mid = rowArt / 2
        let lane = laneCentre(0)
        // A line down to HEAD, dotted: it is not history yet.
        for dot in stride(from: mid + 3, to: rowArt, by: 2) { canvas.fill(lane, dot, width: 1, height: 1, p.ink(0.35)) }
        drawNode(.uncommitted, PixelArt.uncommitted, on: canvas, centre: (lane, mid), colours: ["a": p.mixed])
        let added = working.reduce(0) { $0 + $1.added }
        let removed = working.reduce(0) { $0 + $1.removed }
        let x = pad + graphWidth + 6
        let right = drawBricks(added: added, removed: removed, rightEdge: bounds.width - pad - 34, y: y, p)
        text("Uncommitted", at: CGPoint(x: x, y: y + rowHeight / 2 - 7), size: 11.5, colour: p.mixed, weight: .medium)
        text(
            "\(working.count) file" + (working.count == 1 ? "" : "s"),
            at: CGPoint(x: x + textWidth("Uncommitted", size: 11.5, weight: .medium) + 8, y: y + rowHeight / 2 - 6.5),
            size: 10.5, colour: p.ink(0.5), maxWidth: right - 8)
    }

    private func laneCentre(_ lane: Int) -> Int { lane * laneArt + laneArt / 2 }

    private func laneColour(_ lane: Int, _ p: ChangesView.Palette) -> NSColor {
        lane == 0 ? p.accent.withAlphaComponent(0.75) : p.ink(0.3)
    }

    private func drawRow(_ commit: Commit, _ row: CommitGraph.Row, at y: CGFloat, _ p: ChangesView.Palette) {
        let rect = CGRect(x: 4, y: y, width: bounds.width - 8, height: rowHeight)
        let isSelected = commit.hash == selected
        if isSelected {
            p.ink(0.07).setFill()
            rect.fill()
        }
        targets.append((rect, .commit(commit.hash)))
        let canvas = PixelCanvas(origin: CGPoint(x: pad, y: y), px: px)
        let mid = rowArt / 2
        let node = (x: laneCentre(row.lane), y: mid)
        for lane in row.through {
            canvas.fill(laneCentre(lane), 0, width: 1, height: rowArt, laneColour(lane, p))
        }
        for lane in row.arriving {
            canvas.line(from: (laneCentre(lane), 0), to: node, laneColour(lane, p))
        }
        for lane in row.leaving {
            // A line to a parent in another lane steps across in the lower
            // half, then runs straight down into the next row.
            canvas.line(from: node, to: (laneCentre(lane), rowArt - 1), laneColour(lane, p))
        }
        if commit.isMerge {
            drawNode(.merge, PixelArt.mergeRing, on: canvas, centre: node, colours: nodeColours(commit, p))
        } else if commit.agent != nil {
            drawNode(.commitAgent, PixelArt.spark, on: canvas, centre: node, colours: nodeColours(commit, p))
        } else {
            drawNode(.commit, PixelArt.coin, on: canvas, centre: node, colours: nodeColours(commit, p))
        }

        var x = pad + graphWidth + 6
        let age = Self.age(of: commit.date, now: now())
        let ageWidth = textWidth(age, size: 10, mono: true)
        text(
            age, at: CGPoint(x: bounds.width - pad - ageWidth, y: y + rowHeight / 2 - 6.5), size: 10,
            colour: p.ink(0.45), mono: true)
        let right = drawBricks(
            added: commit.added, removed: commit.removed, rightEdge: bounds.width - pad - 34, y: y, p)
        for ref in commit.refs.prefix(2) {
            let width = drawFlag(ref, at: CGPoint(x: x, y: y), limit: right - x - 40, p)
            x += width + 4
        }
        if commit.refs.count > 2 {
            x +=
                text(
                    "+\(commit.refs.count - 2)", at: CGPoint(x: x, y: y + rowHeight / 2 - 6), size: 9.5,
                    colour: p.ink(0.45), mono: true) + 4
        }
        text(
            Untrusted.text(commit.subject, limit: 200), at: CGPoint(x: x, y: y + rowHeight / 2 - 7.5), size: 11.5,
            colour: p.ink(isSelected ? 0.95 : 0.85), weight: isSelected ? .medium : .regular, maxWidth: right - 8 - x)
    }

    /// A node of the graph centred on its lane: the theme's drawing of
    /// `part` when its sheet has one, else `builtIn`.
    private func drawNode(
        _ part: IconPart, _ builtIn: [String], on canvas: PixelCanvas, centre: (x: Int, y: Int),
        colours: [Character: NSColor]
    ) {
        var rows = builtIn
        var palette = colours
        if let icons, let themed = icons.rows(part) {
            rows = themed
            palette = icons.colours(part, roles: colours)
        }
        let width = rows.map(\.count).max() ?? 0
        canvas.draw(rows, at: (centre.x - width / 2, centre.y - rows.count / 2), colours: palette)
    }

    private func nodeColours(_ commit: Commit, _ p: ChangesView.Palette) -> [Character: NSColor] {
        let body: NSColor = commit.agent != nil ? p.accent : p.ink(0.85)
        let rim = p.paper.blended(withFraction: 0.55, of: body) ?? body
        let light = body.blended(withFraction: 0.45, of: .white) ?? body
        return ["a": rim, "b": body, "c": light, "d": p.paper]
    }

    /// A branch or tag as a small pixel flag: the branch checked out filled
    /// in the accent, others outlined, tags notched like a luggage tag.
    @discardableResult
    private func drawFlag(_ ref: Commit.Ref, at origin: CGPoint, limit: CGFloat, _ p: ChangesView.Palette) -> CGFloat {
        let (name, fill, ink, outline): (String, NSColor?, NSColor, NSColor) =
            switch ref {
            case .head(let branch): (branch, p.accent, p.paper, p.accent)
            case .detached: ("HEAD", p.accent, p.paper, p.accent)
            case .branch(let branch): (branch, nil, p.ink(0.8), p.ink(0.45))
            case .remote(let branch): (branch, nil, p.ink(0.5), p.ink(0.25))
            case .tag(let tag): (tag, p.mixed, p.paper, p.mixed)
            }
        let label = Untrusted.text(name, limit: 40)
        let textW = min(textWidth(label, size: 9.5, mono: true), max(20, limit))
        let isTag: Bool = if case .tag = ref { true } else { false }
        let notch = isTag ? 2 : 0
        // A tag's text starts past its point and hole, so its flag is that
        // much longer.
        let lead = CGFloat(notch) * px + (isTag ? 2 : 0)
        let artW = Int(ceil((textW + 8 + lead) / px))
        let artH = 8
        let top = Int(((rowHeight - CGFloat(artH) * px) / 2 / px).rounded(.down))
        let canvas = PixelCanvas(origin: CGPoint(x: origin.x, y: origin.y), px: px)
        // Chamfered corners: the outline skips each corner's pixel.
        if let fill {
            canvas.fill(notch, top + 1, width: artW - notch, height: artH - 2, fill)
            canvas.fill(notch + 1, top, width: artW - notch - 2, height: 1, fill)
            canvas.fill(notch + 1, top + artH - 1, width: artW - notch - 2, height: 1, fill)
        } else {
            canvas.fill(notch + 1, top, width: artW - notch - 2, height: 1, outline)
            canvas.fill(notch + 1, top + artH - 1, width: artW - notch - 2, height: 1, outline)
            canvas.fill(notch, top + 1, width: 1, height: artH - 2, outline)
            canvas.fill(artW - 1, top + 1, width: 1, height: artH - 2, outline)
        }
        if isTag {
            // The tag's point, and the hole its string goes through.
            canvas.fill(1, top + 2, width: 1, height: artH - 4, fill ?? outline)
            canvas.fill(0, top + 3, width: 1, height: artH - 6, fill ?? outline)
            canvas.fill(notch + 1, top + artH / 2 - 1, width: 1, height: 2, p.paper)
        }
        text(
            label,
            at: CGPoint(x: origin.x + lead + 4, y: origin.y + CGFloat(top) * px + 1),
            size: 9.5, colour: ink, mono: true, maxWidth: textW)
        return CGFloat(artW) * px
    }

    /// Up to five bricks for a change's size, green for what it added and
    /// red for what it took away. Returns where the bricks start.
    @discardableResult
    private func drawBricks(added: Int, removed: Int, rightEdge: CGFloat, y: CGFloat, _ p: ChangesView.Palette)
        -> CGFloat
    {
        let total = added + removed
        guard total > 0 else { return rightEdge }
        let count = [1, 10, 50, 200, 1000].filter { total >= $0 }.count
        let green = max(
            added > 0 ? 1 : 0,
            min(count - (removed > 0 ? 1 : 0), Int((Double(count) * Double(added) / Double(total)).rounded())))
        let brickArt = 3
        let width = CGFloat(count * (brickArt + 1)) * px
        let left = rightEdge - width
        let canvas = PixelCanvas(origin: CGPoint(x: left, y: y), px: px)
        let top = rowArt / 2 - 1
        for index in 0..<count {
            let colour = index < green ? p.added : p.removed
            let x = index * (brickArt + 1)
            canvas.fill(x, top, width: brickArt, height: brickArt, colour)
            canvas.fill(x, top, width: brickArt, height: 1, colour.blended(withFraction: 0.35, of: .white) ?? colour)
            canvas.fill(
                x, top + brickArt - 1, width: brickArt, height: 1,
                colour.blended(withFraction: 0.3, of: .black) ?? colour)
        }
        return left
    }

    /// A selected commit: its files as a mosaic, then as a list, then what
    /// can be done with it.
    private func drawDetail(of commit: Commit, at y: CGFloat, _ p: ChangesView.Palette) {
        guard let list = files[commit.hash] else {
            text("Reading…", at: CGPoint(x: pad + graphWidth + 6, y: y + 6), size: 10.5, colour: p.ink(0.45))
            return
        }
        drawThroughLanes(after: commit, from: y, height: detailHeight, p)
        let left = pad + graphWidth + 6
        let width = bounds.width - left - pad
        var top = y + px
        drawMosaic(list, commit: commit, in: CGRect(x: left, y: top, width: width, height: mosaicHeight), p)
        top += mosaicHeight + 2 * px
        let shown = shownFiles(list, of: commit.hash)
        for file in shown {
            drawFile(file, commit: commit, at: top, left: left, p)
            top += fileRow
        }
        if shown.count < list.count {
            let label = "Show all \(list.count) files"
            let w = text(label, at: CGPoint(x: left + 7 * px, y: top + 2), size: 10.5, colour: p.accent)
            targets.append((CGRect(x: left, y: top, width: w + 7 * px + 6, height: fileRow), .allFiles(commit.hash)))
            top += fileRow
        }
        var x = left
        for (label, action) in [
            ("Show whole commit", Action.showWhole(commit.hash)), ("Copy hash", .copyHash(commit.hash)),
        ] {
            let w = text(label, at: CGPoint(x: x, y: top + 3), size: 10.5, colour: p.accent)
            targets.append((CGRect(x: x - 3, y: top, width: w + 6, height: 11 * px), action))
            x += w + 14
        }
    }

    /// The lanes that run past a selected commit keep running through its
    /// detail, so the track is unbroken.
    private func drawThroughLanes(after commit: Commit, from y: CGFloat, height: CGFloat, _ p: ChangesView.Palette) {
        guard let index = commits.firstIndex(where: { $0.hash == commit.hash }) else { return }
        let row = rows[index]
        let lanes = Set(row.through + row.leaving)
        let canvas = PixelCanvas(origin: CGPoint(x: pad, y: y), px: px)
        let artHeight = Int((height / px).rounded(.up))
        for lane in lanes { canvas.fill(laneCentre(lane), 0, width: 1, height: artHeight, laneColour(lane, p)) }
    }

    /// The commit's files as a pixel treemap: a tile per file, its area the
    /// size of its change, its colour what the change did, each tile lit
    /// along its top edge and shaded along its bottom.
    private func drawMosaic(_ list: [FileChange], commit: Commit, in rect: CGRect, _ p: ChangesView.Palette) {
        let artW = Int(rect.width / px)
        let artH = Int(rect.height / px)
        guard artW > 4, artH > 2, !list.isEmpty else { return }
        let layout = Treemap.layout(
            list, in: CGRect(x: 0, y: 0, width: artW, height: artH), groupInset: 0, gap: 1)
        let canvas = PixelCanvas(origin: rect.origin, px: px)
        let byPath = Dictionary(list.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        for tile in layout.tiles {
            guard let file = byPath[tile.path] else { continue }
            let x = Int(tile.rect.minX.rounded())
            let y = Int(tile.rect.minY.rounded())
            let w = max(1, Int(tile.rect.maxX.rounded()) - x)
            let h = max(1, Int(tile.rect.maxY.rounded()) - y)
            let colour: NSColor =
                file.status == .added || file.status == .untracked
                ? p.added : file.status == .deleted ? p.removed : p.colour(for: file)
            canvas.fill(x, y, width: w, height: h, colour.withAlphaComponent(0.85))
            if h > 2 {
                canvas.fill(x, y, width: w, height: 1, colour.blended(withFraction: 0.35, of: .white) ?? colour)
                canvas.fill(x, y + h - 1, width: w, height: 1, colour.blended(withFraction: 0.3, of: .black) ?? colour)
            }
            targets.append((canvas.rect(x, y, width: w, height: h), .file(commit.hash, file)))
        }
    }

    private func drawFile(_ file: FileChange, commit: Commit, at y: CGFloat, left: CGFloat, _ p: ChangesView.Palette) {
        let rect = CGRect(x: left - 2, y: y, width: bounds.width - left - pad + 2, height: fileRow)
        targets.append((rect, .file(commit.hash, file)))
        let colour: NSColor =
            file.status == .added || file.status == .untracked
            ? p.added : file.status == .deleted ? p.removed : p.colour(for: file)
        let canvas = PixelCanvas(origin: CGPoint(x: left, y: y), px: px)
        let page: [Character: NSColor] = ["a": colour, "b": colour.withAlphaComponent(0.35), "c": p.paper]
        if let icons, let rows = icons.rows(.file) {
            canvas.draw(rows, at: (0, 1), colours: icons.colours(.file, roles: page))
        } else {
            canvas.draw(PixelArt.page, at: (0, 1), colours: page)
        }
        let right = drawBricks(
            added: file.added, removed: file.removed, rightEdge: bounds.width - pad, y: y - 2 * px, p)
        let name = Untrusted.text(file.name, limit: 120)
        let x = left + 7 * px
        let nameWidth = text(
            name, at: CGPoint(x: x, y: y + fileRow / 2 - 7), size: 11,
            colour: file.status == .deleted ? p.ink(0.5) : p.ink(0.85),
            maxWidth: right - 8 - x)
        if !file.directory.isEmpty {
            text(
                Untrusted.text(file.directory, limit: 160), at: CGPoint(x: x + nameWidth + 6, y: y + fileRow / 2 - 6.5),
                size: 10, colour: p.ink(0.4), maxWidth: right - 8 - (x + nameWidth + 6))
        }
    }

    private func shownFiles(_ list: [FileChange], of hash: String) -> [FileChange] {
        showingAll.contains(hash) || list.count <= fewFiles + 1 ? list : Array(list.prefix(fewFiles))
    }

    // MARK: - Words

    /// "now", "12m", "3h", "4d", "6w", then the month and year.
    static func age(of date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86400 { return "\(Int(seconds / 3600))h" }
        if seconds < 7 * 86400 { return "\(Int(seconds / 86400))d" }
        if seconds < 60 * 86400 { return "\(Int(seconds / (7 * 86400)))w" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM yy"
        return formatter.string(from: date)
    }

    private func describe(_ commit: Commit) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        var parts = [commit.shortHash, Untrusted.text(commit.author, limit: 80)]
        if let agent = commit.agent { parts.append("with " + agent) }
        parts.append(formatter.string(from: commit.date))
        parts.append("\(commit.files) file\(commit.files == 1 ? "" : "s") +\(commit.added) −\(commit.removed)")
        return parts.joined(separator: " · ") + "\n" + Untrusted.text(commit.subject, limit: 300)
    }

    // MARK: - Text

    @discardableResult
    private func text(
        _ string: String, at point: CGPoint, size: CGFloat, colour: NSColor, weight: NSFont.Weight = .regular,
        mono: Bool = false, maxWidth: CGFloat? = nil
    ) -> CGFloat {
        let font =
            mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour])
        let room = maxWidth ?? (bounds.width - point.x - pad)
        let width = min(ceil(attributed.size().width), max(0, room))
        guard width > 0 else { return 0 }
        attributed.draw(
            with: CGRect(x: point.x, y: point.y, width: width, height: ceil(attributed.size().height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return width
    }

    private func textWidth(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular, mono: Bool = false)
        -> CGFloat
    {
        let font =
            mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        return ceil(NSAttributedString(string: string, attributes: [.font: font]).size().width)
    }

    // MARK: - Scrolling

    override func scrollWheel(with event: NSEvent) {
        let room = bounds.height - skylineHeight
        let most = max(0, contentHeight - room)
        guard most > 0 else { return super.scrollWheel(with: event) }
        offset = min(most, max(0, offset - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)))
        needsDisplay = true
    }

    /// Scrolls a commit's row into view, for a click on the skyline.
    private func reveal(_ hash: String) {
        guard let index = commits.firstIndex(where: { $0.hash == hash }) else { return }
        let rowTop = CGFloat(index + (working.isEmpty ? 0 : 1)) * rowHeight
        let room = bounds.height - skylineHeight
        if rowTop < offset || rowTop + rowHeight + detailHeight > offset + room {
            offset = max(0, min(max(0, contentHeight - room), rowTop - rowHeight))
        }
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func hit(_ event: NSEvent) -> Action? {
        let point = convert(event.locationInWindow, from: nil)
        return targets.last(where: { $0.rect.contains(point) })?.action
    }

    override func mouseMoved(with event: NSEvent) {
        switch hit(event) {
        case .column(let hash), .commit(let hash):
            toolTip = commits.first { $0.hash == hash }.map(describe)
        case .working:
            toolTip = "Uncommitted: \(working.count) file\(working.count == 1 ? "" : "s"), in Changes"
        case .file(_, let file):
            toolTip =
                Untrusted.text(file.path, limit: 300) + " · +\(file.added) −\(file.removed)"
                + (file.status == .deleted ? " · deleted" : "")
        case .showWhole:
            toolTip = "The commit's diff, in a split"
        case .copyHash, .allFiles, nil:
            toolTip = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let action = hit(event) else { return }
        switch action {
        case .column(let hash):
            if selected != hash { select(hash) }
            reveal(hash)
        case .commit(let hash):
            select(hash)
        case .working:
            break
        case .file(let hash, let file):
            guard let root, let commit = commits.first(where: { $0.hash == hash }) else { return }
            onOpenFile?(root, commit, file)
        case .showWhole(let hash):
            guard let root, let commit = commits.first(where: { $0.hash == hash }) else { return }
            onShowCommit?(root, commit)
        case .allFiles(let hash):
            showingAll.insert(hash)
            needsDisplay = true
            onChange?()
        case .copyHash(let hash):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hash, forType: .string)
        }
    }
}

/// Draws on a lattice of art pixels: whole cells, at whole device pixels.
@MainActor
struct PixelCanvas {
    var origin: CGPoint
    var px: CGFloat

    func rect(_ x: Int, _ y: Int, width: Int, height: Int) -> CGRect {
        CGRect(
            x: origin.x + CGFloat(x) * px, y: origin.y + CGFloat(y) * px, width: CGFloat(width) * px,
            height: CGFloat(height) * px)
    }

    func fill(_ x: Int, _ y: Int, width: Int, height: Int, _ colour: NSColor) {
        guard width > 0, height > 0 else { return }
        colour.setFill()
        rect(x, y, width: width, height: height).fill(using: .sourceOver)
    }

    /// A line a pixel wide, stepped: straight runs down, then across in
    /// single steps, the way a pixel artist draws a diagonal.
    func line(from a: (Int, Int), to b: (Int, Int), _ colour: NSColor) {
        var x = a.0
        var y = a.1
        let dx = abs(b.0 - a.0)
        let dy = -abs(b.1 - a.1)
        let sx = a.0 < b.0 ? 1 : -1
        let sy = a.1 < b.1 ? 1 : -1
        var error = dx + dy
        while true {
            fill(x, y, width: 1, height: 1, colour)
            if x == b.0 && y == b.1 { break }
            let doubled = 2 * error
            if doubled >= dy {
                error += dy
                x += sx
            }
            if doubled <= dx {
                error += dx
                y += sy
            }
        }
    }

    func draw(_ rows: [String], at point: (Int, Int), colours: [Character: NSColor]) {
        PixelArt.draw(
            rows, colours: colours,
            at: CGPoint(x: origin.x + CGFloat(point.0) * px, y: origin.y + CGFloat(point.1) * px),
            pixel: px)
    }
}

extension PixelArt {
    /// A commit: a coin, rimmed, lit at its top left.
    static let coin = [
        ".aaa.",
        "acbba",
        "abbba",
        "abbba",
        ".aaa.",
    ]

    /// A commit a coding agent co-wrote: a four-pointed spark.
    static let spark = [
        "...a...",
        "..aba..",
        ".abcba.",
        "abcbbba",
        ".abbba.",
        "..aba..",
        "...a...",
    ]

    /// A merge: a ring, hollow where its lines meet.
    static let mergeRing = [
        ".aaa.",
        "abbba",
        "abdba",
        "abbba",
        ".aaa.",
    ]

    /// Work not yet committed: a dashed box, not history yet.
    static let uncommitted = [
        "aa.aa",
        "a...a",
        ".....",
        "a...a",
        "aa.aa",
    ]

    /// A file: a page with its corner folded.
    static let page = [
        "aaa..",
        "abbaa",
        "abbba",
        "accca",
        "abbba",
        "accca",
        "aaaaa",
    ]
}
