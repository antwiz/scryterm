import AppKit
import TTYAttention
import TTYTheme

/// A card saying what one tab is doing: a miniature of its panes, each
/// coloured by its state, and a row per pane naming who is at work there,
/// where it stands and for how long.
///
/// Shown on request -- hovering a tab, or View › Show Tab Activity -- and
/// gone otherwise, so the bar at rest stays the theme's. It uses the
/// status strip's colours, which are the state vocabulary's, so the card
/// reads like every other surface. A click on a pane, in the map or the
/// list, brings that pane forward.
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

    /// A pane was clicked, by its position in `activity.panes`.
    var onPick: ((Int) -> Void)?
    /// The pointer came onto the card, or left it.
    var onHover: ((Bool) -> Void)?

    /// The clock elapsed times are measured on, which is the one attention
    /// stamps events with. A test sets its own.
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }

    static let width: CGFloat = 300
    private static let padding: CGFloat = 12
    private static let mapHeight: CGFloat = 96
    private static let rowSpacing: CGFloat = 8

    public override var isFlipped: Bool { true }

    private var tracking: NSTrackingArea?
    private var paneRects: [CGRect] = []
    private var rowRects: [CGRect] = []

    // MARK: - Size

    /// How tall the card is for its activity.
    var fittingHeight: CGFloat {
        guard let activity else { return 0 }
        let p = Self.padding
        let rows = activity.panes.map { rowHeight($0) }
        return p + headerHeight + 10 + Self.mapHeight + 12 + rows.reduce(0, +)
            + Self.rowSpacing * CGFloat(max(0, rows.count - 1)) + p
    }

    private var headerHeight: CGFloat { ceil(font(13, bold: true).boundingRectForFont.height) }

    private func rowHeight(_ pane: TabActivity.Pane) -> CGFloat {
        let line = ceil(font(12, bold: true).boundingRectForFont.height)
        let small = ceil(font(11, bold: false).boundingRectForFont.height)
        return line + (pane.place == nil ? 0 : small) + (pane.why == nil ? 0 : small)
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
        var y = p

        // The tab's name, and its state as a word in the state's colour.
        let moodColour = colour(for: activity.mood) ?? foreground.withAlphaComponent(0.5)
        let word = NSAttributedString(
            string: Self.word(for: activity.mood),
            attributes: [.font: font(11, bold: true), .foregroundColor: moodColour])
        let wordSize = word.size()
        let header = CGRect(x: p, y: y, width: bounds.width - 2 * p, height: headerHeight)
        word.draw(at: CGPoint(x: header.maxX - wordSize.width, y: header.midY - wordSize.height / 2))
        draw(
            activity.title, in: CGRect(x: p, y: y, width: header.width - wordSize.width - 10, height: headerHeight),
            font: font(13, bold: true), colour: foreground)
        y += headerHeight + 10

        // The arrangement, at the tab's own proportions.
        let map = CGRect(x: p, y: y, width: bounds.width - 2 * p, height: Self.mapHeight)
        paneRects = activity.panes.map { pane in
            CGRect(
                x: map.minX + pane.frame.minX * map.width, y: map.minY + pane.frame.minY * map.height,
                width: pane.frame.width * map.width, height: pane.frame.height * map.height
            ).insetBy(dx: 2, dy: 2)
        }
        for (index, (pane, rect)) in zip(activity.panes, paneRects).enumerated() {
            drawTile(pane, number: index + 1, in: rect)
        }
        y = map.maxY + 12

        // A row per pane, numbered as in the map.
        rowRects = []
        for (index, pane) in activity.panes.enumerated() {
            let height = rowHeight(pane)
            let row = CGRect(x: p, y: y, width: bounds.width - 2 * p, height: height)
            rowRects.append(row.insetBy(dx: -4, dy: -Self.rowSpacing / 2))
            drawRow(pane, number: index + 1, in: row)
            y += height + Self.rowSpacing
        }
    }

    private func drawTile(_ pane: TabActivity.Pane, number: Int, in rect: CGRect) {
        let tint = colour(for: pane.mood)
        let tile = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        (tint?.withAlphaComponent(0.22) ?? foreground.withAlphaComponent(0.07)).setFill()
        tile.fill()
        if let progress = pane.progress {
            let filled = CGRect(x: rect.minX, y: rect.maxY - 3, width: rect.width * min(max(progress, 0), 1), height: 3)
            (tint ?? colours.working).setFill()
            NSBezierPath(rect: filled.intersection(rect)).fill()
        }
        let edge = pane.focused ? foreground.withAlphaComponent(0.75) : (tint ?? foreground.withAlphaComponent(0.2))
        edge.setStroke()
        tile.lineWidth = pane.focused ? 1.5 : 1
        tile.stroke()

        let label = NSAttributedString(
            string: "\(number)",
            attributes: [.font: font(11, bold: true), .foregroundColor: foreground.withAlphaComponent(0.8)])
        label.draw(at: CGPoint(x: rect.minX + 6, y: rect.minY + 4))
        // What runs there, when the tile has room to say it.
        let text = CGRect(x: rect.minX + 6, y: rect.minY + 20, width: rect.width - 12, height: 14)
        if rect.height >= 38, text.width > 24 {
            draw(pane.what, in: text, font: font(10, bold: false), colour: foreground.withAlphaComponent(0.7))
        }
    }

    private func drawRow(_ pane: TabActivity.Pane, number: Int, in row: CGRect) {
        let line = ceil(font(12, bold: true).boundingRectForFont.height)
        let small = ceil(font(11, bold: false).boundingRectForFont.height)
        let tint = colour(for: pane.mood)

        // The state's mark: a filled dot, or a ring for a pane at rest.
        let dot = CGRect(x: row.minX, y: row.minY + line / 2 - 4, width: 8, height: 8)
        if let tint {
            tint.setFill()
            NSBezierPath(ovalIn: dot).fill()
        } else {
            foreground.withAlphaComponent(0.35).setStroke()
            let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            ring.stroke()
        }

        let left = row.minX + 16
        let width = row.maxX - left
        let elapsed = pane.since.map { SpriteSpeech.duration(now() - $0) }
        let trail = NSMutableAttributedString(
            string: "  " + ([pane.state] + (elapsed.map { [$0] } ?? [])).joined(separator: " · "),
            attributes: [.font: font(11, bold: false), .foregroundColor: tint ?? foreground.withAlphaComponent(0.55)])
        let trailWidth = min(ceil(trail.size().width), width * 0.6)
        let head = NSMutableAttributedString(
            string: "\(number)  ",
            attributes: [.font: font(12, bold: false), .foregroundColor: foreground.withAlphaComponent(0.45)])
        head.append(
            NSAttributedString(
                string: pane.what, attributes: [.font: font(12, bold: true), .foregroundColor: foreground]))
        let headWidth = min(ceil(head.size().width), width - trailWidth)
        draw(head, in: CGRect(x: left, y: row.minY, width: headWidth, height: line))
        draw(trail, in: CGRect(x: left + headWidth, y: row.minY + 1, width: trailWidth, height: line))

        var y = row.minY + line
        if let place = pane.place {
            draw(
                place, in: CGRect(x: left, y: y, width: width, height: small), font: font(11, bold: false),
                colour: foreground.withAlphaComponent(0.5), middle: true)
            y += small
        }
        if let why = pane.why {
            draw(
                why, in: CGRect(x: left, y: y, width: width, height: small), font: font(11, bold: false),
                colour: (tint ?? foreground).withAlphaComponent(0.9))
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

    /// The pane at a point, in the map or the list.
    func pane(at point: CGPoint) -> Int? {
        paneRects.firstIndex { $0.contains(point) } ?? rowRects.firstIndex { $0.contains(point) }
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
        needsDisplay = true
    }
}
