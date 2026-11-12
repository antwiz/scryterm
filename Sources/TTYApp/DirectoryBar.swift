import AppKit
import TTYAttention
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
    private var theme: ResolvedTheme?
    private var isFocused = false
    /// Where each shown segment was drawn, for clicks and hover.
    private var hitAreas: [(rect: CGRect, segment: DirectoryPath.Segment)] = []
    private var hovered: Int?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    /// Sets what the bar shows, redrawing only when something changed: it
    /// is updated on the one-second beat, which usually changes nothing.
    func show(path: String?, branch: String?, theme: ResolvedTheme?, focused: Bool) {
        guard path != self.path || branch != self.branch || theme != self.theme || focused != isFocused else {
            return
        }
        self.path = path
        self.branch = branch
        self.theme = theme
        isFocused = focused
        toolTip = path.map(TabDetails.abbreviate)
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
        guard let path else { return }
        let alpha: CGFloat = isFocused ? 1 : 0.7
        let inset: CGFloat = 10
        var right = bounds.maxX - inset

        // The branch, right-aligned, with a glyph rather than a word.
        if let branch, !branch.isEmpty {
            let text = NSAttributedString(
                string: Untrusted.text(branch, limit: 60),
                attributes: [
                    .font: font(), .foregroundColor: ink.withAlphaComponent(0.6 * alpha),
                ])
            let width = min(ceil(text.size().width), bounds.width * 0.4)
            let textRect = CGRect(x: right - width, y: textY(text), width: width, height: ceil(text.size().height))
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            right = textRect.minX - 5
            drawBranchGlyph(at: CGPoint(x: right - 8, y: bounds.midY), color: ink.withAlphaComponent(0.5 * alpha))
            right -= 8 + 16
        }

        // A folder glyph, then the path.
        var x = inset
        drawFolderGlyph(at: CGPoint(x: x, y: bounds.midY), color: accent.withAlphaComponent(0.85 * alpha))
        x += 12 + 7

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
        let gap: CGFloat = 5
        let separatorWidth = ceil(separator.size().width) + 2 * gap
        let start = DirectoryPath.folded(
            widths: texts.map { ceil($0.size().width) },
            separator: separatorWidth,
            ellipsis: ceil(ellipsis.size().width),
            fitting: right - x
        )
        if start > 0 {
            ellipsis.draw(at: CGPoint(x: x, y: textY(ellipsis)))
            x += ceil(ellipsis.size().width)
            separator.draw(at: CGPoint(x: x + gap, y: textY(separator)))
            x += separatorWidth
        }
        for index in start..<segments.count {
            let text = texts[index]
            let width = min(ceil(text.size().width), max(0, right - x))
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
    }

    override func mouseUp(with event: NSEvent) {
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
