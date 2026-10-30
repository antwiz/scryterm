import AppKit
import TTYAttention
import TTYTheme

/// The tab bar.
///
/// Drawn rather than assembled from controls, because the point is that a
/// theme decides its shape: where it sits, how big a tab is, whether the
/// active one is marked with a line, a pill or a halo. A stack of NSButtons
/// would make each of those a fight with a control's own idea of how it looks.
@MainActor
public final class TabBarView: NSView {
    public struct Tab: Equatable {
        public let title: String
        public let isActive: Bool
        /// The most urgent attention among the tab's panes.
        public let attention: PaneAttention.Level
        public let progress: PaneAttention.Progress?
        /// Text for each line under the title the theme asks for. A line
        /// with no text is left out.
        public let details: [TabLine: String]

        public init(
            title: String, isActive: Bool,
            attention: PaneAttention.Level = .none, progress: PaneAttention.Progress? = nil,
            details: [TabLine: String] = [:]
        ) {
            self.title = title
            self.isActive = isActive
            self.attention = attention
            self.progress = progress
            self.details = details
        }
    }

    public var tabs: [Tab] = [] {
        didSet { needsDisplay = true }
    }

    public var style: TabBarStyle = .init() {
        didSet { needsDisplay = true }
    }

    /// Fallback colours, taken from the terminal palette so a theme that says
    /// nothing about tabs still gets a bar that belongs to it.
    public var fallbackBackground: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }
    public var fallbackForeground: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }
    public var fallbackAccent: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    /// Called when a tab is clicked, with its index.
    public var onSelect: ((Int) -> Void)?
    /// Called when a tab's close affordance is clicked.
    public var onClose: ((Int) -> Void)?

    public override var isFlipped: Bool { true }

    /// Where each tab landed, recomputed on every draw so hit testing and
    /// drawing can never disagree about which tab is where.
    private var tabFrames: [CGRect] = []

    // MARK: - Geometry

    /// How thick the bar is: height when horizontal, width when vertical.
    public var thickness: CGFloat {
        guard isVisible(tabCount: tabs.count) else { return 0 }
        // Across the top or bottom, the bar grows to hold every line a tab
        // shows; the theme's size is a minimum. Down a side, its width is
        // the theme's and long lines truncate.
        return style.isVertical ? CGFloat(style.size) : max(CGFloat(style.size), contentHeight)
    }

    /// The height a tab needs for every line the theme configures, whether
    /// or not each has text now -- so the bar holds still as a directory or
    /// a status comes and goes.
    var contentHeight: CGFloat {
        let heights = style.lines.map { line in
            ceil(Self.font(for: line, style: style, bold: false).boundingRectForFont.height)
        }
        let spacing = CGFloat(style.lineSpacing) * CGFloat(max(0, heights.count - 1))
        // A margin above and below the block, so lines never touch the edge.
        return heights.reduce(0, +) + spacing + 12
    }

    /// The font a line is drawn in: the title's own, or a detail's, which
    /// defaults to the title's family two points smaller.
    static func font(for line: TabLine, style: TabBarStyle, bold: Bool) -> NSFont {
        guard line != .title else {
            return font(family: style.fontFamily, size: CGFloat(style.fontSize), bold: bold)
        }
        let detail = style.details[line] ?? TabDetailStyle()
        return font(
            family: detail.fontFamily ?? style.fontFamily,
            size: CGFloat(detail.fontSize ?? max(7, style.fontSize - 2)),
            bold: detail.bold
        )
    }

    public func isVisible(tabCount: Int) -> Bool {
        guard style.position != .hidden else { return false }
        return tabCount > 1 || style.showWithSingleTab
    }

    private func layoutTabs() -> [CGRect] {
        guard !tabs.isEmpty else { return [] }
        let gap = CGFloat(style.gap)

        if style.isVertical {
            // Down a side: every tab the same height, stacked. The height is
            // its own setting -- deriving it from the bar's width would make
            // a wide sidebar give enormously tall tabs.
            let height = max(CGFloat(style.tabSize), contentHeight)
            return tabs.indices.map { index in
                CGRect(
                    x: 0,
                    y: CGFloat(index) * (height + gap),
                    width: bounds.width,
                    height: height
                )
            }
        }

        // Across: share the width evenly, which keeps the bar stable as tabs
        // come and go rather than having labels shift under the pointer.
        let total = bounds.width - gap * CGFloat(max(0, tabs.count - 1))
        let width = max(1, total / CGFloat(tabs.count))
        return tabs.indices.map { index in
            CGRect(
                x: CGFloat(index) * (width + gap),
                y: 0,
                width: width,
                height: bounds.height
            )
        }
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let background = style.background.map(Self.color) ?? fallbackBackground
        context.setFillColor(background.cgColor)
        context.fill(bounds)

        tabFrames = layoutTabs()
        let accent = style.indicatorColor.map(Self.color) ?? fallbackAccent
        let activeBackground = style.activeBackground.map(Self.color)
        let inactiveBackground = style.inactiveBackground.map(Self.color)
        let activeForeground = style.activeForeground.map(Self.color) ?? fallbackForeground
        let inactiveForeground = style.inactiveForeground.map(Self.color)
            ?? fallbackForeground.withAlphaComponent(0.55)
        let radius = CGFloat(style.cornerRadius)

        for (index, tab) in tabs.enumerated() where index < tabFrames.count {
            let frame = tabFrames[index]

            if tab.isActive {
                drawActiveBackground(
                    in: frame, radius: radius,
                    fill: activeBackground, accent: accent, context: context
                )
            } else if let fill = stateColors(tab.attention)?.background.map(Self.color)
                        ?? inactiveBackground {
                // Unset means the bar shows through, which is how a theme
                // gets tabs that are only labels.
                context.setFillColor(fill.cgColor)
                context.addPath(CGPath(
                    roundedRect: frame, cornerWidth: radius, cornerHeight: radius,
                    transform: nil
                ))
                context.fillPath()
            }

            let color = tab.isActive
                ? activeForeground
                : stateColors(tab.attention)?.foreground.map(Self.color) ?? inactiveForeground
            let badge = badgeStyle(tab.attention)
            let reserve = badge.map { CGFloat($0.size + $0.glow * 4) + 7 } ?? 0
            drawLabel(
                tab, in: frame, color: color,
                bold: tab.isActive ? style.activeBold : style.bold,
                leadingReserve: badge?.position == .leading ? reserve : 0,
                trailingReserve: badge?.position == .trailing ? reserve : 0
            )
            if let badge {
                drawBadge(badge, in: frame, fade: color, context: context)
            }
            if let progress = tab.progress {
                drawProgress(progress, in: frame, accent: accent, context: context)
            }
        }

        if let border = style.borderColor.map(Self.color), style.borderWidth > 0 {
            context.setFillColor(border.cgColor)
            let width = CGFloat(style.borderWidth)
            // Along the edge the bar meets the terminal, so it reads as a
            // seam between the two rather than an outline around the bar.
            switch style.position {
            case .top:
                context.fill(CGRect(x: 0, y: bounds.maxY - width, width: bounds.width, height: width))
            case .bottom:
                context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: width))
            case .left:
                context.fill(CGRect(x: bounds.maxX - width, y: 0, width: width, height: bounds.height))
            case .hidden:
                break
            }
        }
    }

    private func drawActiveBackground(
        in frame: CGRect,
        radius: CGFloat,
        fill: NSColor?,
        accent: NSColor,
        context: CGContext
    ) {
        let thickness = CGFloat(style.indicatorThickness)

        switch style.indicator {
        case .none:
            if let fill {
                context.setFillColor(fill.cgColor)
                context.addPath(CGPath(
                    roundedRect: frame, cornerWidth: radius, cornerHeight: radius,
                    transform: nil
                ))
                context.fillPath()
            }

        case .underline:
            if let fill {
                context.setFillColor(fill.cgColor)
                context.fill(frame)
            }
            // The line sits on the edge nearest the terminal, so it reads as
            // the tab reaching into the content it owns.
            let line: CGRect
            switch style.position {
            case .bottom:
                line = CGRect(x: frame.minX, y: frame.minY,
                              width: frame.width, height: thickness)
            case .left:
                line = CGRect(x: frame.maxX - thickness, y: frame.minY,
                              width: thickness, height: frame.height)
            default:
                line = CGRect(x: frame.minX, y: frame.maxY - thickness,
                              width: frame.width, height: thickness)
            }
            context.setFillColor(accent.cgColor)
            context.fill(line)

        case .pill, .glow:
            let margin = CGFloat(style.indicatorInset)
            let inset = frame.insetBy(dx: margin, dy: margin)
            let shape = CGPath(
                roundedRect: inset,
                cornerWidth: radius > 0 ? radius : inset.height / 2,
                cornerHeight: radius > 0 ? radius : inset.height / 2,
                transform: nil
            )
            if style.indicator == .glow {
                // Drawn before the fill so the halo sits behind it.
                context.saveGState()
                let halo = style.indicatorGlowColor.map(Self.color) ?? accent
                context.setShadow(
                    offset: .zero,
                    blur: style.indicatorGlow.map { CGFloat($0) } ?? max(4, thickness * 4),
                    color: halo.withAlphaComponent(style.indicatorGlowOpacity).cgColor
                )
                context.setFillColor((fill ?? accent).cgColor)
                context.addPath(shape)
                context.fillPath()
                context.restoreGState()
            }
            context.setFillColor((fill ?? accent).cgColor)
            context.addPath(shape)
            context.fillPath()
        }
    }

    private func stateColors(_ level: PaneAttention.Level) -> TabColors? {
        switch level {
        case .alert: style.attention
        case .finished: style.finished
        case .activity: style.activity
        case .none: nil
        }
    }

    /// The theme's badge for a level, or nil when there is nothing to draw.
    private func badgeStyle(_ level: PaneAttention.Level) -> BadgeStyle? {
        let badge: BadgeStyle
        switch level {
        case .alert: badge = style.badges.attention
        case .finished: badge = style.badges.finished
        case .activity: badge = style.badges.activity
        case .none: return nil
        }
        return badge.shape == .none || badge.size <= 0 ? nil : badge
    }

    /// A mark at one end of the tab saying what its panes are up to. Drawn
    /// on the active tab too: a split beside the one you are typing in can
    /// need you as much as a tab you cannot see.
    ///
    /// A badge with no colour of its own takes the tab's text colour, faded,
    /// so a theme that styles only the loud state still gets quiet ones that
    /// belong to it.
    private func drawBadge(
        _ badge: BadgeStyle, in frame: CGRect, fade: NSColor, context: CGContext
    ) {
        let color = badge.color.map(Self.color) ?? fade.withAlphaComponent(0.6)
        let size = CGFloat(badge.size)
        let inset = max(6, CGFloat(style.padding) / 2) + CGFloat(badge.glow) * 2
        let x = badge.position == .leading ? frame.minX + inset : frame.maxX - inset - size
        let rect = CGRect(x: x, y: frame.midY - size / 2, width: size, height: size)

        context.saveGState()
        defer { context.restoreGState() }
        if badge.glow > 0 {
            context.setShadow(
                offset: .zero, blur: CGFloat(badge.glow) * 4, color: color.cgColor
            )
        }
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        let stroke = CGFloat(badge.borderWidth)
        context.setLineWidth(stroke)

        switch badge.shape {
        case .dot:
            context.fillEllipse(in: rect)
        case .ring:
            context.strokeEllipse(in: rect.insetBy(dx: stroke / 2, dy: stroke / 2))
        case .square:
            context.fill(rect)
        case .diamond:
            context.addLines(between: [
                CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY),
            ])
            context.closePath()
            context.fillPath()
        case .none:
            break
        }
    }

    /// A bar along the tab's edge nearest the terminal, filled to the
    /// fraction done.
    private func drawProgress(
        _ progress: PaneAttention.Progress, in frame: CGRect, accent: NSColor, context: CGContext
    ) {
        let (look, fraction): (ProgressStyle, Double) = switch progress {
        case .fraction(let value): (style.progress.normal, value)
        case .indeterminate: (style.progress.indeterminate, 1)
        case .failed(let value): (style.progress.failed, value ?? 1)
        case .paused(let value): (style.progress.paused, value ?? 1)
        }
        let thickness = CGFloat(look.thickness)
        guard thickness > 0 else { return }
        let track: CGRect = switch style.position {
        case .bottom: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
        default: CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
        }
        if let background = look.background.map(Self.color) {
            context.setFillColor(background.cgColor)
            context.fill(track)
        }
        let color = (look.color.map(Self.color) ?? accent).withAlphaComponent(look.opacity)
        context.setFillColor(color.cgColor)
        context.fill(CGRect(
            x: track.minX, y: track.minY,
            width: track.width * min(max(fraction, 0), 1), height: track.height
        ))
    }

    /// The title and the lines under it, as one block centred in the tab.
    private func drawLabel(
        _ tab: Tab, in frame: CGRect, color: NSColor, bold: Bool,
        leadingReserve: CGFloat, trailingReserve: CGFloat
    ) {
        let inset = CGFloat(style.padding)
        var available = frame.insetBy(dx: inset, dy: 0)
        // Room for the badge, so a long line truncates before it.
        let leading = max(0, leadingReserve - inset / 2)
        available.origin.x += leading
        available.size.width -= leading + max(0, trailingReserve - inset / 2)
        guard available.width > 0 else { return }

        let lines: [NSAttributedString] = style.lines.compactMap { line in
            let text: String
            if line == .title {
                text = Self.truncate(tab.title, to: style.maxTitleLength)
            } else {
                guard let value = tab.details[line], !value.isEmpty else { return nil }
                text = value
            }
            let paragraph = NSMutableParagraphStyle()
            // A vertical bar reads as a list, so its labels line up on the
            // left; a horizontal one reads as a row of tabs, so they centre.
            paragraph.alignment = style.isVertical ? .left : .center
            // A path's distinguishing part is its end; everything else reads
            // from the front.
            paragraph.lineBreakMode = line == .directory ? .byTruncatingHead : .byTruncatingTail
            return NSAttributedString(string: text, attributes: [
                .font: Self.font(for: line, style: style, bold: line == .title && bold),
                .foregroundColor: lineColour(line, tab: tab, title: color),
                .paragraphStyle: paragraph,
            ])
        }
        guard !lines.isEmpty else { return }

        // Centred vertically by giving each line exactly its own height.
        // Drawing into the whole tab would top-align it, and the
        // line-fragment options change what the origin means.
        let spacing = CGFloat(style.lineSpacing)
        let heights = lines.map { ceil($0.size().height) }
        let total = heights.reduce(0, +) + spacing * CGFloat(lines.count - 1)
        var y = frame.midY - total / 2
        for (line, height) in zip(lines, heights) {
            line.draw(in: CGRect(x: available.minX, y: y, width: available.width, height: height))
            y += height + spacing
        }
    }

    /// A detail's own colour if the theme gave one, else the title's, faded.
    private func lineColour(_ line: TabLine, tab: Tab, title: NSColor) -> NSColor {
        guard line != .title else { return title }
        let detail = style.details[line] ?? TabDetailStyle()
        let themed = tab.isActive ? detail.activeColor ?? detail.color : detail.color
        return themed.map(Self.color) ?? title.withAlphaComponent(0.65)
    }

    /// Shortens a title from the front, keeping the end.
    ///
    /// Titles are usually a path or a command with the distinguishing part
    /// last, so trimming the tail would leave every tab reading the same.
    static func truncate(_ title: String, to limit: Int) -> String {
        guard limit > 1, title.count > limit else { return title }
        return "…" + String(title.suffix(limit - 1))
    }

    /// The theme's family for tab labels, or the system font when it names
    /// none or one that is not installed.
    static func font(family: String?, size: CGFloat, bold: Bool) -> NSFont {
        if let family, let font = NSFontManager.shared.font(
            withFamily: family, traits: bold ? .boldFontMask : [], weight: 5, size: size
        ) {
            return font
        }
        return bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    }

    private static func color(_ color: ThemeColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255,
            green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255,
            alpha: 1
        )
    }

    // MARK: - Input

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = tabFrames.firstIndex(where: { $0.contains(point) })
        else { return }

        // Option-click closes, which keeps a close affordance off a bar whose
        // shape the theme controls -- a drawn X would have to live somewhere
        // the theme did not ask for.
        if event.modifierFlags.contains(.option) {
            onClose?(index)
        } else {
            onSelect?(index)
        }
    }

    /// The tab at a point, for tests and hit-testing callers.
    public func tabIndex(at point: CGPoint) -> Int? {
        if tabFrames.isEmpty { tabFrames = layoutTabs() }
        return tabFrames.firstIndex { $0.contains(point) }
    }
}
