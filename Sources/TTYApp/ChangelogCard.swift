import AppKit
import TTYTheme

/// The card the present at the sidebar's foot opens while the pointer rests on it:
/// the newest section of the changelog, in the bar's colours and type.
///
/// It is read-only text that scrolls when the section is longer than the
/// card, and it stays while the pointer is on it, so it can be read and
/// scrolled. Built only while open, like the activity card.
@MainActor
final class ChangelogCard: NSView {
    var changelog: Changelog? {
        didSet {
            guard changelog != oldValue else { return }
            rebuild()
        }
    }

    var background: NSColor = .windowBackgroundColor { didSet { needsDisplay = true } }
    var foreground: NSColor = .labelColor {
        didSet {
            needsDisplay = true
            rebuild()
        }
    }
    var accent: NSColor = .controlAccentColor { didSet { rebuild() } }
    var fontFamily: String? { didSet { rebuild() } }

    /// The pointer came onto the card, or left it.
    var onHover: ((Bool) -> Void)?

    static let width: CGFloat = 340
    /// Taller sections scroll inside the card.
    static let maxTextHeight: CGFloat = 420
    private static let padding: CGFloat = 12

    override var isFlipped: Bool { true }

    private let scroll = NSScrollView()
    // TextKit 1, whose layout manager measures the text for the card's height.
    private let text = NSTextView(usingTextLayoutManager: false)
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func font(_ size: CGFloat, bold: Bool) -> NSFont {
        TabBarView.font(family: fontFamily, size: size, bold: bold)
    }

    private var headerHeight: CGFloat { ceil(font(13, bold: true).boundingRectForFont.height) }
    private var textWidth: CGFloat { Self.width - 2 * Self.padding }

    /// How tall the text is set at the card's width, measured from the
    /// string rather than the view, which has no width until it is laid out.
    private var textHeight: CGFloat {
        guard let storage = text.textStorage, storage.length > 0 else { return 0 }
        return ceil(
            storage.boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height)
    }

    /// How tall the card is for its section.
    var fittingHeight: CGFloat {
        guard changelog != nil else { return 0 }
        let p = Self.padding
        return p + headerHeight + 10 + min(textHeight, Self.maxTextHeight) + p
    }

    // MARK: - Text

    /// The section as attributed text: subheadings set apart, bullets hung
    /// on their marks, and nested ones further in.
    func attributed(_ log: Changelog) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = font(12, bold: false)
        let strong = font(12, bold: true)
        let code = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        func append(_ spans: [Changelog.Span], paragraph: NSParagraphStyle, colour: NSColor) {
            for span in spans {
                let font: NSFont =
                    switch span.kind {
                    case .plain: body
                    case .strong: strong
                    case .code: code
                    }
                out.append(
                    NSAttributedString(
                        string: span.text,
                        attributes: [.font: font, .foregroundColor: colour, .paragraphStyle: paragraph]))
            }
        }
        for (index, block) in log.blocks.enumerated() {
            if index > 0 { out.append(NSAttributedString(string: "\n")) }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = index == 0 ? 0 : 5
            switch block {
            case .paragraph(let spans):
                append(spans, paragraph: paragraph, colour: foreground.withAlphaComponent(0.7))
            case .heading(let title):
                paragraph.paragraphSpacingBefore = index == 0 ? 0 : 12
                out.append(
                    NSAttributedString(
                        string: title.uppercased(),
                        attributes: [
                            .font: font(10, bold: true), .foregroundColor: foreground.withAlphaComponent(0.6),
                            .kern: 0.8, .paragraphStyle: paragraph,
                        ]))
            case .item(let spans, let depth):
                // The text hangs at the indent, so a wrapped line lines up
                // with the words above it rather than the mark.
                let indent = 12 + CGFloat(depth) * 14
                paragraph.firstLineHeadIndent = indent - 12
                paragraph.headIndent = indent
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: indent)]
                paragraph.paragraphSpacingBefore = depth > 0 ? 2 : paragraph.paragraphSpacingBefore
                out.append(
                    NSAttributedString(
                        string: (depth == 0 ? "•" : "◦") + "\t",
                        attributes: [
                            .font: body, .foregroundColor: depth == 0 ? accent : foreground.withAlphaComponent(0.5),
                            .paragraphStyle: paragraph,
                        ]))
                append(spans, paragraph: paragraph, colour: foreground)
            }
        }
        return out
    }

    private func rebuild() {
        guard let changelog else { return }
        text.textStorage?.setAttributedString(attributed(changelog))
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let p = Self.padding
        let top = p + headerHeight + 10
        scroll.frame = CGRect(x: p, y: top, width: textWidth, height: max(0, bounds.height - top - p))
        text.frame = CGRect(x: 0, y: 0, width: textWidth, height: max(textHeight, scroll.frame.height))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let changelog else { return }
        let card = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        background.setFill()
        shape.fill()
        foreground.withAlphaComponent(0.06).setFill()
        shape.fill()
        foreground.withAlphaComponent(0.16).setStroke()
        shape.lineWidth = 1
        shape.stroke()

        // "What's new", and the version with its note at the trailing edge.
        let p = Self.padding
        let title = NSAttributedString(
            string: "What's new", attributes: [.font: font(13, bold: true), .foregroundColor: foreground])
        title.draw(at: CGPoint(x: p, y: p))
        let version = NSAttributedString(
            string: changelog.note.map { "\(changelog.version) · \($0)" } ?? changelog.version,
            attributes: [.font: font(11, bold: false), .foregroundColor: foreground.withAlphaComponent(0.55)])
        let size = version.size()
        version.draw(at: CGPoint(x: bounds.width - p - ceil(size.width), y: p + (headerHeight - size.height) / 2))
    }

    // MARK: - Input

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - Theme

    func apply(_ theme: ResolvedTheme) {
        func colour(_ c: ThemeColor) -> NSColor {
            NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
        }
        background = colour(theme.tabs.background ?? theme.background)
        foreground = colour(theme.foreground)
        accent = (theme.tabs.indicatorColor ?? theme.cursor).map(colour) ?? .controlAccentColor
        fontFamily = theme.tabs.fontFamily
    }
}
