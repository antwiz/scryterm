import AppKit
import TTYAttention
import TTYPanes
import TTYTheme

/// Where each pane's directory bar sits, if anywhere. Experimental: the
/// `directory-bar` setting.
public enum DirectoryBarPlacement: String, Sendable {
    case off, top, bottom
}

/// A pane's directory as a path of folders, and its git branch.
///
/// The pieces that need no view are here, so they can be tested without a
/// window: the folders a path breaks into, and which of them fit.
public enum DirectoryPath {
    public struct Segment: Equatable, Sendable {
        /// What the bar shows: a folder's name, or `~` for home.
        public var title: String
        /// The folder it stands for, whole, for the Finder.
        public var path: String
    }

    /// The folders from the root (or home) down to `path`.
    ///
    /// Home is one segment, `~`, the way a prompt shows it; outside home the
    /// first segment is `/`. Names are program text -- OSC 7 says what the
    /// directory is -- so each is cleaned before it is shown.
    public static func segments(of path: String, home: String = NSHomeDirectory()) -> [Segment] {
        let standard = (path as NSString).standardizingPath
        var segments: [Segment] = []
        var rest: Substring
        var built: String
        if standard == home || standard.hasPrefix(home + "/") {
            segments.append(Segment(title: "~", path: home))
            rest = standard.dropFirst(home.count)
            built = home
        } else {
            segments.append(Segment(title: "/", path: "/"))
            rest = Substring(standard)
            built = ""
        }
        for name in rest.split(separator: "/") {
            built += "/" + name
            let title = Untrusted.text(String(name), limit: 80)
            segments.append(Segment(title: title.isEmpty ? "?" : title, path: built))
        }
        return segments
    }

    /// How many segments from the front to fold into an ellipsis so the rest
    /// fit `width`, given each one's width and the room a separator takes.
    ///
    /// The end of a path is what tells two panes apart, so it is the front
    /// that goes; the last segment always stays, even if it alone is too
    /// wide, and is then truncated by the caller.
    public static func folded(widths: [CGFloat], separator: CGFloat, ellipsis: CGFloat, fitting width: CGFloat) -> Int {
        func total(from start: Int) -> CGFloat {
            let shown = widths[start...]
            let joins = CGFloat(max(0, shown.count - 1)) * separator
            return shown.reduce(0, +) + joins + (start > 0 ? ellipsis + separator : 0)
        }
        for start in widths.indices where total(from: start) <= width { return start }
        return max(0, widths.count - 1)
    }
}

/// The strip along a pane that shows where it is: its folders, which open
/// in the Finder, and its git branch.
///
/// Drawn from the pane's own theme -- its background lifted toward its text,
/// the tab font -- so it belongs to whatever the pane looks like, a theme
/// rule's red included. It never types into the pane: a click on a folder
/// opens a Finder window there, rather than sending `cd` to whatever is
/// running.
@MainActor
final class DirectoryBarView: NSView {
    static let height: CGFloat = 24

    var placement: DirectoryBarPlacement = .top { didSet { needsDisplay = true } }

    private(set) var path: String?
    private var branch: String?
    /// The branch's CI, drawn beside it with the shared state marks.
    private var ci: PaneAttention.Mood = .idle
    /// The pane's dev server, as a link: `:5173`, opened in the browser.
    private var link: (port: Int, url: URL)?
    private var linkRect: CGRect?

    /// How a companion pane is marked: a hollow square in the colour of
    /// the agent it serves, filled for a moment when an agent reads it, and
    /// the waiting dot beside it while an agent running in it pauses it.
    struct CompanionMark: Equatable {
        var colour: NSColor
        var paused: Bool
        var lit: Bool
        var warn: NSColor
    }
    private var companion: CompanionMark?
    private var companionRect: CGRect?
    /// A click on the companion mark: what it means, and for a paused one,
    /// the ways out.
    var onCompanionClick: (() -> Void)?

    /// The linked worktree the pane is in; nil in a main checkout, which
    /// needs no telling apart.
    private(set) var worktree: String?

    /// The other agents in this pane's checkout, as squares in their own
    /// colours; on amber, with how many, once they and this pane's agent
    /// have changed the same files.
    struct OverlapMark: Equatable {
        var colours: [NSColor]
        /// How many files both have changed and nobody has committed.
        var files: Int
        var warn: NSColor
        /// Who and which files, for the tooltip.
        var words: String
    }
    private(set) var overlap: OverlapMark?
    private var overlapRect: CGRect?
    /// A click on the overlap mark: to the file, or to the other agent.
    var onOverlapClick: (() -> Void)?
    private var theme: ResolvedTheme?
    private var isFocused = false
    /// Where each shown segment was drawn, for clicks and hover.
    private(set) var hitAreas: [(rect: CGRect, segment: DirectoryPath.Segment)] = []
    /// Where the branch was drawn, or nil when the bar had no room for it.
    private(set) var branchRect: CGRect?
    private var hovered: Int?
    private var tracking: NSTrackingArea?

    /// Splits this bar's pane, whichever has focus.
    var onSplit: ((SplitTree<PaneContainerView.PaneID>.Axis) -> Void)?
    let splitButtons = [SplitButton(axis: .horizontal), SplitButton(axis: .vertical)]
    /// Narrower than this and the bar is all path.
    static let leastWidthForButtons: CGFloat = 140

    override init(frame: NSRect) {
        super.init(frame: frame)
        for button in splitButtons {
            button.onClick = { [weak self] in self?.onSplit?(button.axis) }
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeSplitButtons()
    }

    private func placeSplitButtons() {
        var x = bounds.maxX - 6 - SplitButton.size.width * CGFloat(splitButtons.count)
        for button in splitButtons {
            button.isHidden = bounds.width < Self.leastWidthForButtons
            button.frame = CGRect(
                origin: CGPoint(x: x, y: ((bounds.height - SplitButton.size.height) / 2).rounded()),
                size: SplitButton.size)
            x += SplitButton.size.width
        }
    }

    /// Sets what the bar shows, redrawing only when something changed: it
    /// is updated on the one-second beat, which usually changes nothing.
    func show(
        path: String?, branch: String?, theme: ResolvedTheme?, focused: Bool, ci: PaneAttention.Mood = .idle,
        link: (port: Int, url: URL)? = nil, companion: CompanionMark? = nil, worktree: String? = nil,
        overlap: OverlapMark? = nil
    ) {
        guard
            path != self.path || branch != self.branch || theme != self.theme || focused != isFocused || ci != self.ci
                || link?.url != self.link?.url || companion != self.companion || worktree != self.worktree
                || overlap != self.overlap
        else {
            return
        }
        self.companion = companion
        self.worktree = worktree
        self.overlap = overlap
        self.path = path
        self.branch = branch
        self.ci = ci
        self.link = link
        self.theme = theme
        isFocused = focused
        // Words only on hover: the mark says it, the tooltip names it.
        let role = companion.map { $0.paused ? "companion, paused while an agent runs in it" : "companion" }
        let tree = worktree.map { "worktree " + Untrusted.text($0, limit: 80) }
        toolTip = [path.map(TabDetails.abbreviate), tree, overlap?.words, role].compactMap { $0 }
            .joined(separator: " · ")
        for button in splitButtons { button.ink = ink.withAlphaComponent(isFocused ? 1 : 0.7) }
        needsDisplay = true
    }

    // MARK: - Drawing

    private var look: ResolvedTheme { theme ?? .defaults }

    private static func color(_ color: ThemeColor, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: alpha)
    }

    private var ink: NSColor { Self.color(look.foreground) }
    private var paper: NSColor { Self.color(look.background) }
    private var accent: NSColor {
        look.focusBorderColor.map { Self.color($0) } ?? ink
    }

    private func font(bold: Bool = false) -> NSFont {
        let size: CGFloat = 11
        if let family = look.tabs.fontFamily,
            let font = NSFontManager.shared.font(
                withFamily: family, traits: bold ? .boldFontMask : [], weight: 5, size: size)
        {
            return font
        }
        return .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The page, lifted a little toward the text: one surface with the
        // pane, set apart by a hairline on the side that meets the grid.
        (paper.blended(withFraction: 0.07, of: ink) ?? paper).setFill()
        bounds.fill()
        let edgeY = placement == .top ? bounds.maxY - 1 : bounds.minY
        (ink.withAlphaComponent(isFocused ? 0.18 : 0.1)).setFill()
        CGRect(x: 0, y: edgeY, width: bounds.width, height: 1).fill()

        hitAreas = []
        linkRect = nil
        companionRect = nil
        overlapRect = nil
        branchRect = nil
        let alpha: CGFloat = isFocused ? 1 : 0.7
        let inset: CGFloat = 10
        var x = inset
        if let companion {
            x = drawCompanionMark(companion, at: x)
        }
        guard let path else { return }
        var right = bounds.maxX - inset
        if let first = splitButtons.first, !first.isHidden { right = first.frame.minX - 8 }

        let segments = DirectoryPath.segments(of: path)
        let texts = segments.enumerated().map { index, segment in
            let last = index == segments.count - 1
            return NSAttributedString(
                string: segment.title,
                attributes: [
                    .font: font(bold: last),
                    .foregroundColor: ink.withAlphaComponent((last ? 0.95 : 0.6) * alpha),
                ])
        }
        // What is left once the folder the pane is in has its place. A pane
        // may be too narrow for the rest, which then goes, least telling
        // first: the branch is on the tab's card and in the side panel too.
        let gap: CGFloat = 5
        let folderGlyph: CGFloat = 19
        let folder = ceil(texts.last?.size().width ?? 0)
        var room = right - x - folderGlyph - min(folder, bounds.width * 0.4)
        if let overlap { room -= Self.width(of: overlap) + 12 }

        // A worktree's name in an outline of its own, so two panes in two
        // trees of one repository are told apart at a glance.
        let label = worktree.map { Self.label(worktree: $0, branch: branch) }
        var chip = label.map { Untrusted.text($0.name, limit: 60) }.flatMap { $0.isEmpty ? nil : $0 }
        if let name = chip {
            let width = Self.worktreeGlyph + 17 + min(ceil(worktreeText(name).size().width), bounds.width * 0.3) + 12
            if width <= room { room -= width } else { chip = nil }
        }
        var port = link.map {
            NSAttributedString(
                string: ":\($0.port)",
                attributes: [.font: font(), .foregroundColor: accent.withAlphaComponent(0.95 * alpha)])
        }
        if let text = port {
            let width = ceil(text.size().width) + 22
            if width <= room { room -= width } else { port = nil }
        }
        // The branch, right-aligned, with a glyph rather than a word.
        if let branch = label == nil ? self.branch : label?.branch, !branch.isEmpty {
            let text = NSAttributedString(
                string: Untrusted.text(branch, limit: 60),
                attributes: [
                    .font: font(), .foregroundColor: ink.withAlphaComponent(0.6 * alpha),
                ])
            let natural = ceil(text.size().width)
            let beside: CGFloat = 5 + 8 + (chip == nil ? 16 : 8)
            let width = min(natural, bounds.width * 0.4, room - beside)
            // Cut to a letter or two it says nothing.
            if width >= min(natural, 40) {
                let textRect = CGRect(x: right - width, y: textY(text), width: width, height: ceil(text.size().height))
                text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                right = textRect.minX - 5
                drawBranchGlyph(at: CGPoint(x: right - 8, y: bounds.midY), color: ink.withAlphaComponent(0.5 * alpha))
                right -= 8 + (chip == nil ? 16 : 8)
                room -= width + beside
                branchRect = textRect
            }
        }
        if let chip {
            right = drawWorktree(chip, right: right, alpha: alpha) - 12
        }
        // Is the branch green? The cheapest place to say, and it needs no
        // panel open.
        if branchRect != nil || chip != nil, branch?.isEmpty == false, room >= 14, drawCIMark(right: right + 2) {
            right -= 14
        }
        if let overlap { right = drawOverlap(overlap, right: right, alpha: alpha) - 12 }

        // The dev server, as a link left of the branch: one click to the
        // browser, no URL to read off the screen.
        if let text = port {
            let width = ceil(text.size().width)
            let rect = CGRect(x: right - width, y: textY(text), width: width, height: ceil(text.size().height))
            text.draw(with: rect, options: [.usesLineFragmentOrigin])
            drawGlobe(at: CGPoint(x: rect.minX - 8, y: bounds.midY), color: accent.withAlphaComponent(0.8 * alpha))
            linkRect = CGRect(x: rect.minX - 15, y: 0, width: width + 17, height: bounds.height)
            right = rect.minX - 22
        }

        // A folder glyph, then the path.
        drawFolderGlyph(at: CGPoint(x: x, y: bounds.midY), color: accent.withAlphaComponent(0.85 * alpha))
        x += folderGlyph

        let separator = NSAttributedString(
            string: "›",
            attributes: [
                .font: font(), .foregroundColor: ink.withAlphaComponent(0.35 * alpha),
            ])
        let ellipsis = NSAttributedString(
            string: "…",
            attributes: [
                .font: font(), .foregroundColor: ink.withAlphaComponent(0.5 * alpha),
            ])
        let separatorWidth = ceil(separator.size().width) + 2 * gap
        let start = DirectoryPath.folded(
            widths: texts.map { ceil($0.size().width) },
            separator: separatorWidth,
            ellipsis: ceil(ellipsis.size().width),
            fitting: right - x
        )
        // No ellipsis where it would take the folder's own room.
        if start > 0, x + ceil(ellipsis.size().width) + separatorWidth + folder <= right {
            ellipsis.draw(at: CGPoint(x: x, y: textY(ellipsis)))
            x += ceil(ellipsis.size().width)
            separator.draw(at: CGPoint(x: x + gap, y: textY(separator)))
            x += separatorWidth
        }
        for index in start..<segments.count {
            let text = texts[index]
            let natural = ceil(text.size().width)
            let width = min(natural, right - x)
            // To AppKit a width of zero is no limit, and the text runs on
            // over whatever is beside it.
            guard width >= min(natural, 8) else { break }
            let rect = CGRect(x: x, y: textY(text), width: width, height: ceil(text.size().height))
            if hovered == hitAreas.count {
                ink.withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -1), xRadius: 4, yRadius: 4).fill()
            }
            text.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            hitAreas.append((rect.insetBy(dx: -gap, dy: -3), segments[index]))
            x += width
            if index < segments.count - 1 {
                separator.draw(at: CGPoint(x: x + gap, y: textY(separator)))
                x += separatorWidth
            }
        }
    }

    /// Text centred on the bar, off the hairline.
    private func textY(_ text: NSAttributedString) -> CGFloat {
        let shift: CGFloat = placement == .top ? -0.5 : 0.5
        return (bounds.midY - ceil(text.size().height) / 2 + shift).rounded()
    }

    /// What a worktree is called, and its branch where that says more. A
    /// tree is often named for its branch, or the branch for the tree, and
    /// the bar has no room to say one name twice: `fix/docs` in a tree
    /// called `docs` is `fix/docs`.
    static func label(worktree: String, branch: String?) -> (name: String, branch: String?) {
        guard let branch else { return (worktree, nil) }
        if branch == "worktree-" + worktree { return (worktree, nil) }
        return branch.split(separator: "/").last.map(String.init) == worktree ? (branch, nil) : (worktree, branch)
    }

    private static let worktreeGlyph: CGFloat = 9

    private func worktreeText(_ name: String, alpha: CGFloat = 1) -> NSAttributedString {
        NSAttributedString(
            string: name,
            attributes: [.font: font(bold: true), .foregroundColor: ink.withAlphaComponent(0.85 * alpha)])
    }

    /// The worktree's outline, ending at `right`; returns where it starts.
    private func drawWorktree(_ name: String, right: CGFloat, alpha: CGFloat) -> CGFloat {
        let text = worktreeText(name, alpha: alpha)
        let size = text.size()
        let width = min(ceil(size.width), bounds.width * 0.3)
        let glyph = Self.worktreeGlyph
        // A theme's focus colour is often deliberately quiet, and this has
        // to be seen, so it is lifted toward the text.
        let accent = accent.blended(withFraction: 0.35, of: ink) ?? accent
        let pill = CGRect(x: right - width - glyph - 17, y: bounds.midY - 8, width: width + glyph + 17, height: 16)
        let shape = NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        accent.withAlphaComponent(0.14 * alpha).setFill()
        shape.fill()
        accent.withAlphaComponent(0.55 * alpha).setStroke()
        shape.lineWidth = 1
        shape.stroke()
        Self.drawWorktreeGlyph(
            in: CGRect(x: pill.minX + 6, y: pill.midY - 4.5, width: glyph, height: 9),
            colour: accent.withAlphaComponent(0.95 * alpha))
        text.draw(
            with: CGRect(x: pill.minX + glyph + 11, y: textY(text), width: width, height: ceil(size.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return pill.minX
    }

    /// A worktree: a second sheet in front of the first.
    static func drawWorktreeGlyph(in rect: CGRect, colour: NSColor) {
        colour.setStroke()
        let side = rect.width * 0.66
        let back = NSBezierPath()
        back.lineWidth = 1.2
        back.lineJoinStyle = .round
        back.lineCapStyle = .round
        back.move(to: CGPoint(x: rect.minX + 0.6, y: rect.minY + side))
        back.line(to: CGPoint(x: rect.minX + 0.6, y: rect.minY + 0.6))
        back.line(to: CGPoint(x: rect.minX + side, y: rect.minY + 0.6))
        back.stroke()
        let front = NSBezierPath(
            roundedRect: CGRect(
                x: rect.maxX - side - 0.6, y: rect.maxY - side - 0.6, width: side, height: side),
            xRadius: 1, yRadius: 1)
        front.lineWidth = 1.2
        colour.withAlphaComponent(colour.alphaComponent * 0.3).setFill()
        front.fill()
        front.stroke()
    }

    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    private static func squaresWidth(of mark: OverlapMark) -> CGFloat {
        CGFloat(min(mark.colours.count, 4)) * 11 - 3
    }

    /// The room `drawOverlap` takes from the bar.
    private static func width(of mark: OverlapMark) -> CGFloat {
        guard mark.files > 0 else { return squaresWidth(of: mark) + 5 }
        let count = NSAttributedString(string: "\(mark.files)", attributes: [.font: countFont])
        return squaresWidth(of: mark) + ceil(count.size().width) + 28
    }

    /// The other agents' squares, ending at `right`; returns where the mark
    /// starts. Quiet while they only share the checkout; once they share a
    /// file, the waiting dot and a count, on amber: it is the user's move.
    private func drawOverlap(_ mark: OverlapMark, right: CGFloat, alpha: CGFloat) -> CGFloat {
        let size: CGFloat = 8
        let colours = mark.colours.prefix(4)
        let squares = Self.squaresWidth(of: mark)
        var left = right - squares
        if mark.files > 0 {
            let count = NSAttributedString(
                string: "\(mark.files)",
                attributes: [.font: Self.countFont, .foregroundColor: ink.withAlphaComponent(0.95)])
            let width = Self.width(of: mark)
            let pill = CGRect(x: right - width, y: bounds.midY - 8, width: width, height: 16)
            let shape = NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
            mark.warn.withAlphaComponent(0.24).setFill()
            shape.fill()
            mark.warn.setStroke()
            shape.lineWidth = 1
            shape.stroke()
            mark.warn.setFill()
            NSBezierPath(ovalIn: CGRect(x: pill.minX + 6, y: pill.midY - 3.5, width: 7, height: 7)).fill()
            count.draw(at: CGPoint(x: pill.minX + 17, y: textY(count)))
            left = pill.maxX - 6 - squares
            overlapRect = pill
        } else {
            overlapRect = CGRect(x: left - 5, y: 0, width: squares + 10, height: bounds.height)
        }
        for (index, colour) in colours.enumerated() {
            colour.withAlphaComponent(mark.files > 0 ? 1 : 0.9 * alpha).setFill()
            NSBezierPath(
                roundedRect: CGRect(
                    x: left + CGFloat(index) * (size + 3), y: (bounds.midY - size / 2).rounded(), width: size,
                    height: size), xRadius: 2, yRadius: 2
            ).fill()
        }
        return overlapRect?.minX ?? left
    }

    /// The companion's mark at `x`, returning where the path starts after it.
    private func drawCompanionMark(_ mark: CompanionMark, at x: CGFloat) -> CGFloat {
        let size: CGFloat = 8
        let square = CGRect(x: x, y: (bounds.midY - size / 2).rounded(), width: size, height: size)
        if mark.lit {
            mark.colour.setFill()
            NSBezierPath(roundedRect: square, xRadius: 2, yRadius: 2).fill()
        } else {
            mark.colour.setStroke()
            let outline = NSBezierPath(roundedRect: square.insetBy(dx: 0.75, dy: 0.75), xRadius: 1.5, yRadius: 1.5)
            outline.lineWidth = 1.5
            outline.stroke()
        }
        var end = square.maxX
        if mark.paused {
            mark.warn.setFill()
            let dot = CGRect(x: end + 4, y: bounds.midY - 3.5, width: 7, height: 7)
            NSBezierPath(ovalIn: dot).fill()
            end = dot.maxX
        }
        companionRect = CGRect(x: x - 6, y: 0, width: end - x + 10, height: bounds.height)
        return end + 9
    }

    /// A folder: a tab on a rounded body, 12 by 9 points.
    private func drawFolderGlyph(at origin: CGPoint, color: NSColor) {
        let top = origin.y - 4.5
        let path = NSBezierPath()
        path.move(to: CGPoint(x: origin.x, y: top + 1))
        path.line(to: CGPoint(x: origin.x + 4.5, y: top + 1))
        path.line(to: CGPoint(x: origin.x + 5.5, y: top + 2.2))
        path.line(to: CGPoint(x: origin.x + 12, y: top + 2.2))
        path.line(to: CGPoint(x: origin.x + 12, y: top + 9))
        path.line(to: CGPoint(x: origin.x, y: top + 9))
        path.close()
        path.lineJoinStyle = .round
        color.withAlphaComponent(color.alphaComponent * 0.25).setFill()
        path.fill()
        color.setStroke()
        path.lineWidth = 1.2
        path.stroke()
    }

    private func drawGlobe(at centre: CGPoint, color: NSColor) {
        color.setStroke()
        let circle = NSBezierPath(ovalIn: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10))
        circle.lineWidth = 1
        circle.stroke()
        let lines = NSBezierPath()
        lines.lineWidth = 0.9
        lines.move(to: CGPoint(x: centre.x - 5, y: centre.y))
        lines.line(to: CGPoint(x: centre.x + 5, y: centre.y))
        lines.appendOval(in: CGRect(x: centre.x - 2.2, y: centre.y - 5, width: 4.4, height: 10))
        lines.stroke()
    }

    /// The branch's build: a ring for passed or failed, a dot while it
    /// waits on someone, three dots while it runs. Nothing when idle.
    private func drawCIMark(right: CGFloat) -> Bool {
        let centre = CGPoint(x: right - 5, y: bounds.midY)
        let colour: NSColor
        switch ci {
        case .idle: return false
        case .working: colour = accent
        case .waiting: colour = look.ansi.indices.contains(11) ? Self.color(look.ansi[11]) : .systemOrange
        case .done: colour = look.ansi.indices.contains(10) ? Self.color(look.ansi[10]) : .systemGreen
        case .failed: colour = look.ansi.indices.contains(9) ? Self.color(look.ansi[9]) : .systemRed
        }
        switch ci {
        case .working:
            colour.setFill()
            for i in -1...1 {
                NSBezierPath(
                    ovalIn: CGRect(x: centre.x + CGFloat(i) * 3.5 - 1.2, y: centre.y - 1.2, width: 2.4, height: 2.4)
                )
                .fill()
            }
        case .waiting:
            colour.setFill()
            NSBezierPath(ovalIn: CGRect(x: centre.x - 3.5, y: centre.y - 3.5, width: 7, height: 7)).fill()
        default:
            colour.setStroke()
            let ring = NSBezierPath(ovalIn: CGRect(x: centre.x - 4, y: centre.y - 4, width: 8, height: 8))
            ring.lineWidth = 1.8
            ring.stroke()
        }
        return true
    }

    /// A branch: two commits on a line and one forking off to the right.
    private func drawBranchGlyph(at centre: CGPoint, color: NSColor) {
        color.setStroke()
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
        color.setFill()
        for point in [CGPoint(x: centre.x - 3, y: centre.y + 4.5), CGPoint(x: centre.x + 3, y: centre.y - 3.5)] {
            NSBezierPath(ovalIn: CGRect(x: point.x - 1.6, y: point.y - 1.6, width: 3.2, height: 3.2)).fill()
        }
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func segmentIndex(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return hitAreas.firstIndex { $0.rect.contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        let index = segmentIndex(at: event)
        guard index != hovered else { return }
        hovered = index
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }

    override func resetCursorRects() {
        for area in hitAreas { addCursorRect(area.rect, cursor: .pointingHand) }
        if let companionRect { addCursorRect(companionRect, cursor: .pointingHand) }
        if let overlapRect { addCursorRect(overlapRect, cursor: .pointingHand) }
    }

    /// The pane has begun to be dragged by its bar, from a point in the
    /// window. The window's host hears the rest.
    var onDrag: ((CGPoint) -> Void)?
    private var press = DragPress()

    override func mouseDown(with event: NSEvent) { press.down(event) }

    override func mouseDragged(with event: NSEvent) {
        if let start = press.begins(event) { onDrag?(start) }
    }

    override func mouseUp(with event: NSEvent) {
        // A drag that ends over a folder is not a click on it.
        guard press.up() else { return }
        if let companionRect, companionRect.contains(convert(event.locationInWindow, from: nil)) {
            onCompanionClick?()
            return
        }
        if let overlapRect, overlapRect.contains(convert(event.locationInWindow, from: nil)) {
            onOverlapClick?()
            return
        }
        if let link, let linkRect, linkRect.contains(convert(event.locationInWindow, from: nil)) {
            if case .open = Links.opening(link.url) { NSWorkspace.shared.open(link.url) }
            return
        }
        guard let index = segmentIndex(at: event) else { return }
        reveal(hitAreas[index].segment.path)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let target = segmentIndex(at: event).map { hitAreas[$0].segment.path } ?? path
        guard let target else { return nil }
        let menu = NSMenu()
        let open = NSMenuItem(title: "Open in Finder", action: #selector(openFromMenu(_:)), keyEquivalent: "")
        open.representedObject = target
        open.target = self
        let copy = NSMenuItem(title: "Copy Path", action: #selector(copyFromMenu(_:)), keyEquivalent: "")
        copy.representedObject = target
        copy.target = self
        menu.items = [open, copy]
        return menu
    }

    @objc private func openFromMenu(_ sender: NSMenuItem) {
        (sender.representedObject as? String).map(reveal)
    }

    @objc private func copyFromMenu(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    /// A Finder window on the folder. Never `open`: the path is program
    /// text, and opening a folder that is a bundle would launch it.
    private func reveal(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }
}
