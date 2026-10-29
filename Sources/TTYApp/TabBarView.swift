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
    public struct Tab {
        public let title: String
        public let isActive: Bool
        /// The most urgent attention among the tab's panes.
        public let attention: PaneAttention.Level
        public let progress: PaneAttention.Progress?

        public init(
            title: String, isActive: Bool,
            attention: PaneAttention.Level = .none, progress: PaneAttention.Progress? = nil
        ) {
            self.title = title
            self.isActive = isActive
            self.attention = attention
            self.progress = progress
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
        return CGFloat(style.size)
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
            let height = CGFloat(style.tabSize)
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
            } else if let fill = tab.attention == .alert
                        ? style.attentionBackground.map(Self.color) ?? inactiveBackground
                        : inactiveBackground {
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
                : tab.attention == .alert
                    ? style.attentionForeground.map(Self.color) ?? inactiveForeground
                    : inactiveForeground
            draw(title: tab.title, in: frame, color: color,
                 trailingReserve: tab.attention == .none ? 0 : 14)
            drawBadge(tab.attention, in: frame, context: context)
            if let progress = tab.progress {
                drawProgress(progress, in: frame, accent: accent, context: context)
            }
        }

        if let border = style.borderColor.map(Self.color) {
            context.setFillColor(border.cgColor)
            // Along the edge the bar meets the terminal, so it reads as a
            // seam between the two rather than an outline around the bar.
            switch style.position {
            case .top:
                context.fill(CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1))
            case .bottom:
                context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1))
            case .left:
                context.fill(CGRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height))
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
            let inset = frame.insetBy(dx: 3, dy: 3)
            let shape = CGPath(
                roundedRect: inset,
                cornerWidth: radius > 0 ? radius : inset.height / 2,
                cornerHeight: radius > 0 ? radius : inset.height / 2,
                transform: nil
            )
            if style.indicator == .glow {
                // Drawn before the fill so the halo sits behind it.
                context.saveGState()
                context.setShadow(
                    offset: .zero,
                    blur: max(4, thickness * 4),
                    color: accent.withAlphaComponent(0.85).cgColor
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

    /// A dot at the tab's trailing edge saying what its panes are up to.
    /// Drawn on the active tab too: a split beside the one you are typing in
    /// can need you as much as a tab you cannot see.
    private func drawBadge(_ level: PaneAttention.Level, in frame: CGRect, context: CGContext) {
        guard level != .none else { return }
        let attention = style.attentionColor.map(Self.color) ?? Self.attentionFallback
        let quiet = style.activityColor.map(Self.color)
            ?? fallbackForeground.withAlphaComponent(0.5)
        let size: CGFloat = level == .activity ? 5 : 7
        let inset = max(6, CGFloat(style.padding) / 2)
        let dot = CGRect(
            x: frame.maxX - inset - size, y: frame.midY - size / 2, width: size, height: size
        )
        switch level {
        case .alert:
            context.setFillColor(attention.cgColor)
            context.fillEllipse(in: dot)
        case .finished:
            // Hollow: worth a look, not urgent.
            context.setStrokeColor(quiet.cgColor)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: dot.insetBy(dx: 0.75, dy: 0.75))
        case .activity:
            context.setFillColor(quiet.cgColor)
            context.fillEllipse(in: dot)
        case .none:
            break
        }
    }

    /// A thin bar along the tab's edge nearest the terminal, filled to the
    /// fraction done. Indeterminate work fills it faintly rather than
    /// animating: an animation would need frames of its own forever.
    private func drawProgress(
        _ progress: PaneAttention.Progress, in frame: CGRect, accent: NSColor, context: CGContext
    ) {
        let thickness: CGFloat = 2
        let track: CGRect = switch style.position {
        case .bottom: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
        default: CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
        }
        let (fraction, color): (Double, NSColor) = switch progress {
        case .fraction(let value): (value, accent)
        case .indeterminate: (1, accent.withAlphaComponent(0.35))
        case .failed(let value): (value ?? 1, .systemRed)
        case .paused(let value): (value ?? 1, .systemYellow)
        }
        context.setFillColor(color.cgColor)
        context.fill(CGRect(
            x: track.minX, y: track.minY,
            width: track.width * min(max(fraction, 0), 1), height: track.height
        ))
    }

    static let attentionFallback = NSColor.systemOrange

    private func draw(
        title: String, in frame: CGRect, color: NSColor, trailingReserve: CGFloat = 0
    ) {
        let text = Self.truncate(title, to: style.maxTitleLength)

        let paragraph = NSMutableParagraphStyle()
        // A vertical bar reads as a list, so its labels line up on the left;
        // a horizontal one reads as a row of tabs, so they centre.
        paragraph.alignment = style.isVertical ? .left : .center
        paragraph.lineBreakMode = .byTruncatingTail

        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: CGFloat(style.fontSize)),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])

        // Centred vertically by giving the draw rect exactly the text's
        // height. Drawing into the whole tab would top-align it, and the
        // line-fragment options change what the origin means.
        let inset = CGFloat(style.padding)
        var available = frame.insetBy(dx: inset, dy: 0)
        // Room for the badge, so a long title truncates before it.
        available.size.width -= max(0, trailingReserve - inset / 2)
        guard available.width > 0 else { return }
        let height = string.size().height
        string.draw(in: CGRect(
            x: available.minX,
            y: frame.midY - height / 2,
            width: available.width,
            height: height
        ))
    }

    /// Shortens a title from the front, keeping the end.
    ///
    /// Titles are usually a path or a command with the distinguishing part
    /// last, so trimming the tail would leave every tab reading the same.
    static func truncate(_ title: String, to limit: Int) -> String {
        guard limit > 1, title.count > limit else { return title }
        return "…" + String(title.suffix(limit - 1))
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
