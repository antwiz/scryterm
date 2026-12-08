import AppKit
import TTYAttention
import TTYTheme

/// The words of a recap: a headline and a few lines, built from the journal
/// as a value so what it says is tested without drawing it.
struct RecapText: Equatable {
    var headline: String
    var lines: [String]

    static let fileLimit = 4

    /// Everything here is program text or made from it, and goes through
    /// `Untrusted.text`.
    init(_ recap: PaneJournal.Recap, now: Double, waitingOn: String?) {
        headline = "While you were away · \(PaneJournal.duration(recap.away))"
        var lines: [String] = []
        for turn in recap.turns.suffix(3) {
            lines.append(Untrusted.text("\(turn.agent): \(turn.summary(now: now))", limit: 140))
        }
        if recap.turns.count > 3 { lines.insert("\(recap.turns.count - 3) earlier turns", at: 0) }
        if !recap.files.isEmpty {
            let names = recap.files.prefix(Self.fileLimit).map { ($0 as NSString).lastPathComponent }
            let more = recap.files.count > Self.fileLimit ? " +\(recap.files.count - Self.fileLimit)" : ""
            let noun = recap.files.count == 1 ? "file" : "files"
            lines.append(
                Untrusted.text(
                    "\(recap.files.count) \(noun) changed: \(names.joined(separator: ", "))\(more)", limit: 160))
        }
        let failed = recap.commands.filter(\.failed)
        if !recap.commands.isEmpty {
            var line = recap.commands.count == 1 ? "1 command finished" : "\(recap.commands.count) commands finished"
            if let last = failed.last {
                line += " · \(last.line) exited \(last.exitCode.map(String.init) ?? "?")"
            }
            lines.append(Untrusted.text(line, limit: 160))
        }
        if let waitingOn { lines.append(Untrusted.text("Now: \(waitingOn)", limit: 160)) }
        self.lines = lines
    }
}

/// The card a pane shows when the user comes back to it after missing
/// something. It sits in the pane's top-right corner over the grid and
/// goes at the first key, a click, or after a while: it is for the moment
/// of coming back, and anything on screen at rest is clutter.
final class RecapCardView: NSView {
    static let lifetime: TimeInterval = 12

    var text: RecapText {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }
    var background: NSColor = .windowBackgroundColor
    var foreground: NSColor = .labelColor
    var accent: NSColor = .controlAccentColor
    var fontFamily: String?
    var onDismiss: (() -> Void)?

    private var timer: Timer?

    init(text: RecapText) {
        self.text = text
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(([text.headline] + text.lines).joined(separator: ". "))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    func apply(_ theme: ResolvedTheme) {
        func colour(_ c: ThemeColor) -> NSColor {
            NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
        }
        background = colour(theme.tabs.background ?? theme.background)
        foreground = colour(theme.foreground)
        fontFamily = theme.tabs.fontFamily
        needsDisplay = true
    }

    /// Starts the clock that takes the card away by itself.
    func arm() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Self.lifetime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        removeFromSuperview()
        onDismiss?()
    }

    override func mouseDown(with event: NSEvent) { dismiss() }

    private let padding: CGFloat = 12
    private let width: CGFloat = 340

    private func font(_ size: CGFloat, bold: Bool) -> NSFont {
        TabBarView.font(family: fontFamily, size: size, bold: bold)
    }

    /// The card's size for its text, no wider than `limit`.
    func fittingSize(limit: CGFloat) -> NSSize {
        let w = min(width, max(limit, 160))
        let head = ceil(font(12, bold: true).boundingRectForFont.height)
        let line = ceil(font(11, bold: false).boundingRectForFont.height) + 2
        return NSSize(width: w, height: padding * 2 + head + 4 + line * CGFloat(text.lines.count))
    }

    override func draw(_ dirtyRect: NSRect) {
        background.withAlphaComponent(0.96).setFill()
        bounds.fill()
        foreground.withAlphaComponent(0.15).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        border.lineWidth = 1
        border.stroke()
        accent.setFill()
        NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()

        let left = padding + 2
        let available = bounds.width - left - padding
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        var y = padding
        let headFont = font(12, bold: true)
        (text.headline as NSString).draw(
            in: NSRect(x: left, y: y, width: available, height: ceil(headFont.boundingRectForFont.height)),
            withAttributes: [.font: headFont, .foregroundColor: foreground, .paragraphStyle: style])
        y += ceil(headFont.boundingRectForFont.height) + 4
        let lineFont = font(11, bold: false)
        let lineHeight = ceil(lineFont.boundingRectForFont.height) + 2
        for line in text.lines {
            (line as NSString).draw(
                in: NSRect(x: left, y: y, width: available, height: lineHeight),
                withAttributes: [
                    .font: lineFont, .foregroundColor: foreground.withAlphaComponent(0.75), .paragraphStyle: style,
                ])
            y += lineHeight
        }
    }
}
