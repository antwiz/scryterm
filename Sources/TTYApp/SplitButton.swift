import AppKit
import TTYPanes

/// A button at the end of a pane's directory bar that splits that pane.
///
/// A view of its own inside a bar that is otherwise drawn, for what a view
/// brings: its own tooltip, and a name and a press for VoiceOver.
@MainActor
final class SplitButton: NSView {
    static let size = CGSize(width: 22, height: 18)

    /// Beside the pane (`horizontal`) or under it (`vertical`).
    let axis: SplitTree<PaneContainerView.PaneID>.Axis
    var onClick: (() -> Void)?
    /// The bar's text colour, already dimmed for a pane without focus.
    var ink: NSColor = .labelColor { didSet { if ink != oldValue { needsDisplay = true } } }

    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    private var tracking: NSTrackingArea?

    init(axis: SplitTree<PaneContainerView.PaneID>.Axis) {
        self.axis = axis
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        let title = axis == .horizontal ? "Split Right" : "Split Down"
        toolTip = title + (axis == .horizontal ? "  ⌘D" : "  ⇧⌘D")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The pane in outline, cut where the split will cut it, with the half
    /// the new pane takes filled in.
    override func draw(_ dirtyRect: NSRect) {
        if isHovered || isPressed {
            ink.withAlphaComponent(isPressed ? 0.22 : 0.12).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        }
        let colour = ink.withAlphaComponent(ink.alphaComponent * (isHovered || isPressed ? 1 : 0.65))
        let pane = CGRect(x: (bounds.midX - 6).rounded(), y: (bounds.midY - 5).rounded(), width: 12, height: 10)
        let half =
            axis == .horizontal
            ? CGRect(x: pane.midX, y: pane.minY, width: pane.width / 2, height: pane.height)
            : CGRect(x: pane.minX, y: pane.midY, width: pane.width, height: pane.height / 2)
        colour.withAlphaComponent(colour.alphaComponent * 0.4).setFill()
        half.insetBy(dx: 1, dy: 1).fill()
        colour.setStroke()
        let outline = NSBezierPath(roundedRect: pane.insetBy(dx: 0.5, dy: 0.5), xRadius: 1.5, yRadius: 1.5)
        outline.lineWidth = 1
        outline.stroke()
        colour.setFill()
        if axis == .horizontal {
            CGRect(x: pane.midX - 0.5, y: pane.minY + 1, width: 1, height: pane.height - 2).fill()
        } else {
            CGRect(x: pane.minX + 1, y: pane.midY - 0.5, width: pane.width - 2, height: 1).fill()
        }
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) { isPressed = contains(event) }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        guard contains(event) else { return }
        press()
    }

    private func contains(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }

    private func press() {
        // The split narrows the bar and moves the button from under the
        // pointer, which is not told that it left.
        isHovered = false
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }
}
