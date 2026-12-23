import AppKit
import TTYAttention
import TTYTheme

/// The card a tab opens when the pointer rests on it: everything the tab's
/// one line leaves out.
///
/// The tab says who and how in a mark and a name; the card says the rest
/// in words. Its head is the tab's name, its state and where it is. Under
/// that is a line per pane: who is at work there, where it stands and for
/// how long, why it wants the user, the subagents it is running, and what
/// its agent's last turn did. Shown on request -- hovering a tab, or View ›
/// Show Tab Activity -- and gone otherwise, so the bar at rest stays the
/// theme's. It uses the status strip's colours, which are the state
/// vocabulary's, so the card reads like every other surface. A click on a
/// pane's line brings that pane forward.
@MainActor
public final class TabActivityView: NSView {
    public var activity: TabActivity? {
        didSet {
            guard activity != oldValue else { return }
            needsDisplay = true
        }
    }

    var colours = PaneStatusView.Colours(
        working: .systemBlue, done: .systemGreen, failed: .systemRed, waiting: .systemOrange)
    var background: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    var foreground: NSColor = .labelColor { didSet { needsDisplay = true } }
    var fontFamily: String?
    /// Whether the marks are pixel art, as the theme's tab marks are.
    var pixelMarks = false
    /// The theme's own marks, for the ones its sheet redraws.
    var icons: ThemeIcons?

    /// A pane was clicked, by its position in `activity.panes`.
    var onPick: ((Int) -> Void)?
    /// The pointer came onto the card, or left it.
    var onHover: ((Bool) -> Void)?

    /// The clock elapsed times are measured on, which is the one attention
    /// stamps events with. A test sets its own.
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }

    static let width: CGFloat = 300
    private static let padding: CGFloat = 12
    private static let rowSpacing: CGFloat = 8

    public override var isFlipped: Bool { true }

    private var tracking: NSTrackingArea?
    private var rowRects: [CGRect] = []

    // MARK: - Size

    private var line: CGFloat { ceil(font(12, bold: true).boundingRectForFont.height) }
    private var small: CGFloat { ceil(font(11, bold: false).boundingRectForFont.height) }
    private var headerHeight: CGFloat { ceil(font(13, bold: true).boundingRectForFont.height) }

    /// How tall the card is for its activity.
    var fittingHeight: CGFloat {
        guard let activity else { return 0 }
        let p = Self.padding
        let rows = activity.panes.map { rowHeight($0, in: activity) }
        return p + headerHeight + (activity.place == nil ? 0 : small) + 12 + rows.reduce(0, +)
            + Self.rowSpacing * CGFloat(max(0, rows.count - 1)) + p
    }

    private func rowHeight(_ pane: TabActivity.Pane, in activity: TabActivity) -> CGFloat {
        let place = shownPlace(pane, in: activity) == nil ? 0 : small
        return line + place + (pane.why == nil ? 0 : small) + CGFloat(pane.subtasks.count) * small
            + (pane.lastTurn == nil ? 0 : small) + (pane.overlap == nil ? 0 : small)
    }

    /// A pane's place, when it is not the tab's: the head says that once.
    private func shownPlace(_ pane: TabActivity.Pane, in activity: TabActivity) -> String? {
        pane.place == activity.place ? nil : pane.place
    }

    private func font(_ size: CGFloat, bold: Bool) -> NSFont {
        TabBarView.font(family: fontFamily, size: size, bold: bold)
    }

    // MARK: - Colour

    func colour(for mood: PaneAttention.Mood) -> NSColor? {
        switch mood {
        case .idle: nil
        case .working: colours.working
        case .waiting: colours.waiting
        case .done: colours.done
        case .failed: colours.failed
        }
    }

    private static func word(for mood: PaneAttention.Mood) -> String {
        switch mood {
        case .idle: "Idle"
        case .working: "Working"
        case .waiting: "Waiting on you"
        case .done: "Done"
        case .failed: "Failed"
        }
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let activity else { return }
        let card = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        background.setFill()
        shape.fill()
        foreground.withAlphaComponent(0.06).setFill()
        shape.fill()
        foreground.withAlphaComponent(0.16).setStroke()
        shape.lineWidth = 1
        shape.stroke()

        let p = Self.padding
        let width = bounds.width - 2 * p
        var y = p

        // The tab's name, and its state as a word in the state's colour.
        let moodColour = colour(for: activity.mood) ?? foreground.withAlphaComponent(0.5)
        let word = NSAttributedString(
            string: Self.word(for: activity.mood),
            attributes: [.font: font(11, bold: true), .foregroundColor: moodColour])
        let wordSize = word.size()
        let header = CGRect(x: p, y: y, width: width, height: headerHeight)
        word.draw(at: CGPoint(x: header.maxX - wordSize.width, y: header.midY - wordSize.height / 2))
        draw(
            activity.title, in: CGRect(x: p, y: y, width: width - wordSize.width - 10, height: headerHeight),
            font: font(13, bold: true), colour: foreground)
        y += headerHeight
        if let place = activity.place {
            draw(
                place, in: CGRect(x: p, y: y, width: width, height: small), font: font(11, bold: false),
                colour: foreground.withAlphaComponent(0.5), middle: true)
            y += small
        }
        y += 6
        foreground.withAlphaComponent(0.1).setFill()
        NSBezierPath(rect: CGRect(x: p, y: y, width: width, height: 1)).fill()
        y += 6

        rowRects = []
        for pane in activity.panes {
            let height = rowHeight(pane, in: activity)
            let row = CGRect(x: p, y: y, width: width, height: height)
            rowRects.append(row.insetBy(dx: -4, dy: -Self.rowSpacing / 2))
            drawRow(pane, in: row, activity: activity)
            y += height + Self.rowSpacing
        }
    }

    private func drawRow(_ pane: TabActivity.Pane, in row: CGRect, activity: TabActivity) {
        let tint = colour(for: pane.mood)
        drawMark(pane.mood, centre: CGPoint(x: row.minX + 4, y: row.minY + line / 2), size: 8)

        let left = row.minX + 16
        let width = row.maxX - left
        let elapsed = pane.since.map { SpriteSpeech.duration(now() - $0) }
        let trail = NSMutableAttributedString(
            string: "  "
                + ([pane.state] + (pane.progress.map { ["\(Int(($0 * 100).rounded()))%"] } ?? [])
                + (elapsed.map { [$0] } ?? [])).joined(separator: " · "),
            attributes: [.font: font(11, bold: false), .foregroundColor: tint ?? foreground.withAlphaComponent(0.55)])
        let trailWidth = min(ceil(trail.size().width), width * 0.6)
        let head = NSMutableAttributedString(
            string: pane.what,
            attributes: [.font: font(12, bold: pane.focused), .foregroundColor: foreground])
        if pane.opened {
            head.append(
                NSAttributedString(
                    string: "  opened by an agent",
                    attributes: [.font: font(10, bold: false), .foregroundColor: foreground.withAlphaComponent(0.4)]))
        }
        let headWidth = min(ceil(head.size().width), width - trailWidth)
        draw(head, in: CGRect(x: left, y: row.minY, width: headWidth, height: line))
        draw(trail, in: CGRect(x: left + headWidth, y: row.minY + 1, width: trailWidth, height: line))

        var y = row.minY + line
        if let place = shownPlace(pane, in: activity) {
            draw(
                place, in: CGRect(x: left, y: y, width: width, height: small), font: font(11, bold: false),
                colour: foreground.withAlphaComponent(0.5), middle: true)
            y += small
        }
        if let why = pane.why {
            draw(
                why, in: CGRect(x: left, y: y, width: width, height: small), font: font(11, bold: false),
                colour: (tint ?? foreground).withAlphaComponent(0.9))
            y += small
        }
        if let overlap = pane.overlap {
            drawMark(.waiting, centre: CGPoint(x: left + 4, y: y + small / 2), size: 6)
            draw(
                overlap, in: CGRect(x: left + 14, y: y, width: width - 14, height: small),
                font: font(11, bold: false), colour: colours.waiting)
            y += small
        }
        for task in pane.subtasks {
            // A subagent hangs off its pane: a smaller mark, indented.
            let mood: PaneAttention.Mood = task.waiting ? .waiting : .working
            drawMark(mood, centre: CGPoint(x: left + 4, y: y + small / 2), size: 6)
            let text = NSMutableAttributedString(
                string: task.name,
                attributes: [.font: font(11, bold: false), .foregroundColor: foreground.withAlphaComponent(0.8)])
            text.append(
                NSAttributedString(
                    string: "  " + (task.waiting ? "waiting · " : "") + SpriteSpeech.duration(now() - task.since),
                    attributes: [
                        .font: font(11, bold: false),
                        .foregroundColor: (colour(for: mood) ?? foreground).withAlphaComponent(0.8),
                    ]))
            draw(text, in: CGRect(x: left + 14, y: y, width: width - 14, height: small))
            y += small
        }
        if let lastTurn = pane.lastTurn {
            draw(
                "Last turn: " + lastTurn, in: CGRect(x: left, y: y, width: width, height: small),
                font: font(11, bold: false), colour: foreground.withAlphaComponent(0.6), middle: true)
        }
    }

    /// A state's mark: a filled shape, a ring for done, a cross for a
    /// failure, a hollow ring at rest; in whole pixels when the theme's
    /// tab marks are.
    private func drawMark(_ mood: PaneAttention.Mood, centre: CGPoint, size: CGFloat) {
        let tint = colour(for: mood) ?? foreground.withAlphaComponent(0.35)
        if pixelMarks {
            let themed: [String]? =
                size > 6
                ? icons?.rows(
                    mood == .working
                        ? .markWorking
                        : mood == .waiting
                            ? .markWaiting : mood == .done ? .markDone : mood == .failed ? .markFailed : .markActivity)
                : icons?.rows(TabBarView.rowPart(mood))
            let builtIn: [String] =
                switch mood {
                case .working: size > 6 ? ["xxxx", "x..x", "x..x", "xxxx"] : ["xxx", "x.x", "xxx"]
                case .waiting: size > 6 ? [".xx.", "xxxx", "xxxx", ".xx."] : [".x.", "xxx", ".x."]
                case .done: size > 6 ? [".xx.", "x..x", "x..x", ".xx."] : ["xxx", "x.x", "xxx"]
                case .failed: size > 6 ? ["x..x", ".xx.", ".xx.", "x..x"] : ["x.x", ".x.", "x.x"]
                case .idle: ["xx", "xx"]
                }
            let glyph = themed ?? builtIn
            let tones = ThemeIcons.tones(tint)
            let cell: CGFloat = 2
            let scale = window?.backingScaleFactor ?? 2
            func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
            let x0 = snap(centre.x - CGFloat(glyph.map(\.count).max() ?? 0) * cell / 2)
            let y0 = snap(centre.y - CGFloat(glyph.count) * cell / 2)
            for (row, pixels) in glyph.enumerated() {
                for (column, pixel) in pixels.enumerated() {
                    guard let tone = tones[pixel] else { continue }
                    tone.setFill()
                    NSBezierPath(
                        rect: CGRect(
                            x: x0 + CGFloat(column) * cell, y: y0 + CGFloat(row) * cell, width: cell, height: cell)
                    ).fill()
                }
            }
            return
        }
        let dot = CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)
        if mood == .idle || mood == .done {
            tint.setStroke()
            let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        } else {
            tint.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    private func draw(
        _ text: String, in rect: CGRect, font: NSFont, colour: NSColor, middle: Bool = false
    ) {
        draw(
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour]), in: rect,
            middle: middle)
    }

    private func draw(_ text: NSAttributedString, in rect: CGRect, middle: Bool = false) {
        guard rect.width > 4 else { return }
        let styled = NSMutableAttributedString(attributedString: text)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = middle ? .byTruncatingMiddle : .byTruncatingTail
        styled.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: styled.length))
        styled.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: - Input

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseEntered(with event: NSEvent) { onHover?(true) }
    public override func mouseExited(with event: NSEvent) { onHover?(false) }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = pane(at: point) { onPick?(index) }
    }

    /// The pane whose line is at a point.
    func pane(at point: CGPoint) -> Int? {
        rowRects.firstIndex { $0.contains(point) }
    }

    // MARK: - Theme

    func apply(_ theme: ResolvedTheme) {
        func colour(_ c: ThemeColor) -> NSColor {
            NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
        }
        colours = PaneStatusView.Colours(theme)
        background = colour(theme.tabs.background ?? theme.background)
        foreground = colour(theme.foreground)
        fontFamily = theme.tabs.fontFamily
        pixelMarks = theme.tabs.pixelMarks
        icons = ThemeIcons(theme.icons)
        needsDisplay = true
    }
}
