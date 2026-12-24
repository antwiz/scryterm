import AppKit
import TTYAttention

/// The side panel as a column of sections: Files, Worktrees, CI, Running, Containers
/// and Changes, each with a header that opens and closes it and carries its
/// state, so a collapsed section still says the build failed.
extension ChangesView {
    static let sectionHeaderHeight: CGFloat = 28

    /// Installs a section's body. Its owner keeps the source; the panel
    /// keeps where it goes and whether it runs.
    func install(_ body: PanelBody, as section: Section) {
        bodiesStorage[section] = body
        addSubview(body.view)
        // A section draws inside its own height: a tall one cut short by
        // the panel must not paint over the header below it.
        body.view.clipsToBounds = true
        body.onChange = { [weak self] in
            self?.needsLayout = true
            self?.needsDisplay = true
            self?.updateSpinner()
            self?.refreshPanes()
        }
        if let theme = themeStorage { body.apply(theme) }
        syncSections()
        needsLayout = true
    }

    func toggle(_ section: Section) {
        // As a dashboard every section is open; a header click does nothing.
        guard !isDashboard else { return }
        if expanded.contains(section) { expandedStorage.remove(section) } else { expandedStorage.insert(section) }
        sectionsChanged()
    }

    func expand(_ section: Section) {
        if let pane = separated[section] { return onReveal?(pane) ?? () }
        guard !expanded.contains(section) else { return }
        expandedStorage.insert(section)
        sectionsChanged()
    }

    func sectionsChanged() {
        syncSections()
        needsLayout = true
        needsDisplay = true
        startGlowIfNeededFromSections()
    }

    /// The sections drawn, in order. Files always; Changes in a repository;
    /// a body's only when it has something to say; none that is a pane.
    var shownSections: [Section] {
        Section.allCases.filter { separated[$0] == nil && hasContent($0) }
    }

    /// Tells each body whether it is on screen and its section is open,
    /// which is all that decides what runs. As a pane a section is open for
    /// as long as its tab is in front.
    func syncSections() {
        func open(_ section: Section) -> Bool {
            separated[section]?.isShowing ?? (isActive && (isDashboard || expanded.contains(section)))
        }
        // The tree's marks, the map and History all read the snapshot.
        controller.isActive =
            isActive || [Section.files, .changes, .history].contains { separated[$0]?.isShowing == true }
        files.isActive = open(.files)
        for (section, body) in bodies {
            body.isActive = separated[section]?.isShowing ?? isActive
            body.isExpanded = open(section)
        }
        updateSpinner()
    }

    /// Headers stacked down the column. An open body gets the height it
    /// asks for, up to a share of the column; Files and Changes fill what
    /// is left between them, the tree taking the larger part. As a
    /// dashboard, the same sections stand in three columns, all open.
    func layoutSections() {
        let shown = shownSections
        let top = headerHeightForSections
        var rects: [(CGRect, Section)] = []
        var changes = CGRect.zero
        if isDashboard {
            let columns = [[Section.files, .worktrees, .history], [.ci, .changes], [.running, .containers, .jobs]]
                .map { $0.filter(shown.contains) }.filter { !$0.isEmpty }
            let gap: CGFloat = 1
            let width = ((bounds.width - gap * CGFloat(columns.count - 1)) / CGFloat(max(1, columns.count))).rounded(
                .down)
            for (index, column) in columns.enumerated() {
                let frame = CGRect(
                    x: CGFloat(index) * (width + gap), y: top, width: width, height: max(0, bounds.height - top))
                layoutColumn(column, in: frame, open: Set(column), rects: &rects, changes: &changes)
            }
        } else {
            let frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
            layoutColumn(shown, in: frame, open: expanded, rects: &rects, changes: &changes)
        }
        if !shown.contains(.files), separated[.files] == nil { files.isHidden = true }
        for (section, body) in bodies where !shown.contains(section) && separated[section] == nil {
            body.view.isHidden = true
        }
        headerRectsStorage = rects.map { ($0.0, $0.1) }
        changesBodyStorage = changes
        updateSpinner()
    }

    private func layoutColumn(
        _ sections: [Section], in frame: CGRect, open: Set<Section>, rects: inout [(CGRect, Section)],
        changes: inout CGRect
    ) {
        let header = Self.sectionHeaderHeight
        let opened = sections.filter(open.contains)
        let room = max(0, frame.height - CGFloat(sections.count) * header)
        var heights: [Section: CGFloat] = [:]
        // In a column of bodies alone, the last one takes what is left.
        let flexible = opened.filter { bodies[$0] == nil }
        for section in opened {
            guard let body = bodies[section] else { continue }
            let share = flexible.isEmpty && section == opened.last ? room : max(90, frame.height * 0.42)
            heights[section] = min(flexible.isEmpty && section == opened.last ? room : body.preferredHeight, share)
        }
        let fixed = heights.values.reduce(0, +)
        let weights: [Section: CGFloat] = [.files: 3, .changes: 2]
        let total = flexible.reduce(0) { $0 + (weights[$1] ?? 1) }
        let rest = max(0, room - fixed)
        for section in flexible {
            heights[section] = total > 0 ? (rest * (weights[section] ?? 1) / total).rounded() : 0
        }
        var y = frame.minY
        for section in sections {
            rects.append((CGRect(x: frame.minX, y: y, width: frame.width, height: header), section))
            y += header
            let height = open.contains(section) ? heights[section] ?? 0 : 0
            let body = CGRect(x: frame.minX, y: y, width: frame.width, height: height)
            switch section {
            case .files:
                files.frame = body
                files.isHidden = height == 0
            case .changes:
                changes = body
            default:
                bodies[section]?.view.frame = body
                bodies[section]?.view.isHidden = height == 0
            }
            y += height
        }
    }

    // MARK: - Headers

    func title(of section: Section) -> String {
        switch section {
        case .files: "Files"
        case .changes: "Changes"
        default: bodies[section]?.title ?? ""
        }
    }

    func mark(of section: Section) -> SectionMark {
        switch section {
        case .files:
            // The colour of the agent writing now, as on its tab.
            guard let root = files.root else { return .none }
            // A file two agents have both changed waits on the user.
            let contested = files.light?.trails.contested.isEmpty == false
            return SectionMark(
                state: contested ? .waiting : .idle,
                swatch: Lighting.latest(files.light, under: root, at: now())?.colour)
        case .changes:
            let files = controller.history.files
            guard !files.isEmpty else { return .none }
            return SectionMark(bar: (files.added, files.removed))
        default:
            return bodies[section]?.mark ?? .none
        }
    }

    /// Where a header is drawn. A pane's has nothing to fold, and a button
    /// that closes it.
    enum HeaderPlace {
        case panel
        case pane(isOverClose: Bool)
    }

    func drawSectionHeader(_ section: Section, in rect: CGRect, _ p: Palette, as place: HeaderPlace = .panel) {
        let button = separateButton(in: rect)
        let mid = rect.midY
        var x = rect.minX + 14
        p.ink(0.08).setFill()
        switch place {
        case .panel:
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1).fill()
            drawChevron(of: section, in: rect, p)
            drawSeparateButton(in: button, lit: hoveredKey == "separate:\(section)", p)
            x += 14
        case .pane(let isOverClose):
            CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()
            drawCloseButton(in: button, lit: isOverClose, p)
        }

        let label = NSAttributedString(
            string: title(of: section).uppercased(),
            attributes: [
                .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: p.ink(0.62), .kern: 0.7,
            ])
        let size = label.size()
        label.draw(at: CGPoint(x: x, y: mid - size.height / 2))
        x += ceil(size.width) + 8

        if case .pane = place, let folder = folderName(for: section) {
            let text = NSAttributedString(
                string: folder,
                attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: p.ink(0.5)])
            let width = min(ceil(text.size().width) + 1, max(0, rect.width * 0.5 - x))
            let height = ceil(text.size().height)
            text.draw(
                with: CGRect(x: x, y: mid - height / 2, width: width, height: height),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x += width + 8
        }
        if let badge = bodies[section]?.badge, !badge.isEmpty {
            let text = NSAttributedString(
                string: badge,
                attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .medium), .foregroundColor: p.ink(0.5)])
            let width = min(ceil(text.size().width), rect.width * 0.4)
            let pill = CGRect(x: x, y: mid - 8, width: width + 10, height: 16)
            p.ink(0.16).setStroke()
            let outline = NSBezierPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            outline.lineWidth = 1
            outline.stroke()
            text.draw(with: pill.insetBy(dx: 5, dy: 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x = pill.maxX + 8
        }
        drawMark(mark(of: section), right: button.minX - 2, left: x, mid: mid, p)
    }

    /// The part of a panel's header that says whether it is open.
    private func drawChevron(of section: Section, in rect: CGRect, _ p: Palette) {
        let open = isDashboard || expanded.contains(section)
        if hoveredKey == "section:\(section)" {
            p.ink(0.04).setFill()
            rect.fill()
        }
        let mid = rect.midY
        let chevron = NSBezierPath()
        chevron.lineWidth = 1.3
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        let x0: CGFloat = rect.minX + 14
        if open {
            chevron.move(to: CGPoint(x: x0, y: mid - 1.5))
            chevron.line(to: CGPoint(x: x0 + 3, y: mid + 1.5))
            chevron.line(to: CGPoint(x: x0 + 6, y: mid - 1.5))
        } else {
            chevron.move(to: CGPoint(x: x0 + 1.5, y: mid - 3))
            chevron.line(to: CGPoint(x: x0 + 4.5, y: mid))
            chevron.line(to: CGPoint(x: x0 + 1.5, y: mid + 3))
        }
        p.ink(0.45).setStroke()
        chevron.stroke()
    }

    /// The button at a header's right end: out of the panel, or back.
    func separateButton(in header: CGRect) -> CGRect {
        CGRect(x: header.maxX - 28, y: header.minY + 3, width: 22, height: header.height - 6)
    }

    private func drawCloseButton(in rect: CGRect, lit: Bool, _ p: Palette) {
        if lit {
            p.ink(0.10).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
        p.ink(lit ? 0.9 : 0.38).setStroke()
        let cross = NSBezierPath()
        cross.lineWidth = 1.2
        cross.lineCapStyle = .round
        for side in [CGFloat(-1), 1] {
            cross.move(to: CGPoint(x: rect.midX - 3.5, y: rect.midY - 3.5 * side))
            cross.line(to: CGPoint(x: rect.midX + 3.5, y: rect.midY + 3.5 * side))
        }
        cross.stroke()
    }

    /// One pane lifted off another. There at rest, faint, or nobody would
    /// know a section can leave.
    private func drawSeparateButton(in rect: CGRect, lit: Bool, _ p: Palette) {
        if lit {
            p.ink(0.10).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
        p.ink(lit ? 0.9 : 0.38).setStroke()
        let x = rect.midX.rounded()
        let y = rect.midY.rounded()
        let front = NSBezierPath(
            roundedRect: CGRect(x: x - 1.5, y: y - 4.5, width: 7, height: 6), xRadius: 1.2, yRadius: 1.2)
        let back = NSBezierPath()
        back.move(to: CGPoint(x: x - 3.5, y: y - 1.5))
        back.line(to: CGPoint(x: x - 5.5, y: y - 1.5))
        back.line(to: CGPoint(x: x - 5.5, y: y + 4.5))
        back.line(to: CGPoint(x: x + 2.5, y: y + 4.5))
        back.line(to: CGPoint(x: x + 2.5, y: y + 3.5))
        for path in [front, back] {
            path.lineWidth = 1
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    /// The mark at a header's right edge, drawn right to left: the state
    /// last, at the edge, where every header's lines up. What does not fit
    /// before `left`, the title and badge's end, is left out, least
    /// important first: the bar, then the label.
    private func drawMark(_ mark: SectionMark, right: CGFloat, left: CGFloat, mid: CGFloat, _ p: Palette) {
        var x = right
        switch mark.state {
        case .idle: break
        case .working:
            drawSpinner(centre: CGPoint(x: x - 6, y: mid), colour: p.accent)
            x -= 18
        case .waiting:
            p.mixed.setFill()
            NSBezierPath(ovalIn: CGRect(x: x - 9, y: mid - 4, width: 8, height: 8)).fill()
            x -= 18
        case .done, .failed:
            (mark.state == .done ? p.added : p.removed).setStroke()
            let ring = NSBezierPath(ovalIn: CGRect(x: x - 11, y: mid - 5, width: 10, height: 10))
            ring.lineWidth = 2
            ring.stroke()
            x -= 18
        }
        if let label = mark.label {
            let text = NSAttributedString(
                string: label,
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), .foregroundColor: p.ink(0.55),
                ])
            let width = ceil(text.size().width)
            guard x - width >= left else { return }
            text.draw(at: CGPoint(x: x - width, y: mid - text.size().height / 2))
            x -= width + 8
        }
        if let swatch = mark.swatch {
            swatch.setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 9, y: mid - 4.5, width: 9, height: 9), xRadius: 2, yRadius: 2)
                .fill()
            x -= 17
        }
        if let bar = mark.bar, x - 60 >= left {
            let track = CGRect(x: x - 60, y: mid - 2.5, width: 60, height: 5)
            let total = max(1, bar.added + bar.removed)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: track, xRadius: 2.5, yRadius: 2.5).addClip()
            let split = track.width * CGFloat(bar.added) / CGFloat(total)
            p.added.setFill()
            CGRect(x: track.minX, y: track.minY, width: split, height: track.height).fill()
            p.removed.setFill()
            CGRect(x: track.minX + split, y: track.minY, width: track.width - split, height: track.height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// The tab bar's spinner: eight dots, one bright, the rest fading.
    private func drawSpinner(centre: CGPoint, colour: NSColor) {
        let size: CGFloat = 11
        let dot: CGFloat = 2.4
        for i in 0..<8 {
            let angle = CGFloat(i) / 8 * 2 * .pi - .pi / 2
            let behind = (spinnerPhaseStorage - i + 8) % 8
            colour.withAlphaComponent(max(0.15, 1 - CGFloat(behind) * 0.14)).setFill()
            let point = CGPoint(
                x: centre.x + cos(angle) * (size / 2 - dot / 2), y: centre.y + sin(angle) * (size / 2 - dot / 2))
            NSBezierPath(ovalIn: CGRect(x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot)).fill()
        }
    }

    /// Ticks only while some section's mark is working, and only its
    /// headers are redrawn: a quiet panel runs no timer.
    func updateSpinner() {
        let working =
            (window != nil && !isHiddenOrHasHiddenAncestor
                && shownSections.contains { mark(of: $0).state == .working })
            || separated.values.contains { $0.isShowing && mark(of: $0.section).state == .working }
        if working, spinnerTimerStorage == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.spinnerPhaseStorage = (self.spinnerPhaseStorage + 1) % 8
                    for (rect, section) in self.headerRects where self.mark(of: section).state == .working {
                        self.setNeedsDisplay(rect)
                    }
                    for pane in self.separated.values where self.mark(of: pane.section).state == .working {
                        pane.setNeedsDisplay(pane.header)
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            spinnerTimerStorage = timer
        } else if !working, let timer = spinnerTimerStorage {
            timer.invalidate()
            spinnerTimerStorage = nil
        }
    }
}
