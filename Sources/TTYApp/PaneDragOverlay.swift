import AppKit
import TTYTheme

/// What a drag looks like: the panes loosened from each other with rounded
/// corners, a slot where a drop would go, and what is dragged as a card
/// under the pointer.
///
/// The panes are not touched. What rounds them is a sheet over them with a
/// hole for each, so they go on running and drawing at the size they were.
/// It is Core Animation, like the status strips: the render server moves
/// it, and the frame loop never hears of a drag.
@MainActor
final class PaneDragOverlay: NSView {
    /// Room between a loosened pane's edge and its hole, and the hole's
    /// corners.
    static let gap: CGFloat = 5
    static let radius: CGFloat = 11
    static let cardLimit = CGSize(width: 300, height: 220)

    /// Short enough to be over before the hand has moved on.
    private enum Pace {
        static let lift = 0.14
        static let shift = 0.12
        static let settle = 0.18
    }

    private let gaps = CAShapeLayer()
    private let held = CALayer()
    private let slot = CALayer()
    private let card = CALayer()
    private let picture = CALayer()
    private let accent: NSColor
    private(set) var holes: [CGRect] = []

    var reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    init(theme: ResolvedTheme) {
        let palette = ChangesView.Palette(theme)
        accent = palette.accent
        super.init(frame: .zero)
        wantsLayer = true

        let paper = palette.paper.usingColorSpace(.sRGB) ?? .black
        let isDark = paper.redComponent * 0.3 + paper.greenComponent * 0.59 + paper.blueComponent * 0.11 < 0.5
        gaps.fillColor = (paper.blended(withFraction: isDark ? 0.45 : 0.14, of: .black) ?? paper).cgColor
        gaps.strokeColor = palette.ink(0.16).cgColor
        gaps.lineWidth = 1
        gaps.fillRule = .evenOdd
        held.backgroundColor = gaps.fillColor
        held.cornerRadius = Self.radius
        held.opacity = 0
        slot.backgroundColor = accent.withAlphaComponent(0.22).cgColor
        slot.borderColor = accent.cgColor
        slot.borderWidth = 2
        slot.cornerRadius = Self.radius
        slot.opacity = 0
        card.shadowColor = NSColor.black.cgColor
        card.shadowOpacity = isDark ? 0.6 : 0.3
        card.shadowRadius = 14
        card.shadowOffset = CGSize(width: 0, height: 6)
        picture.cornerRadius = Self.radius
        picture.masksToBounds = true
        picture.borderWidth = 1
        picture.borderColor = palette.ink(0.3).cgColor
        card.addSublayer(picture)
        card.isHidden = true
        for sublayer in [gaps, held, slot, card] { layer?.addSublayer(sublayer) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }
    // Everything under it goes on as if it were not there.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Where the card is, and whether a slot is showing, for tests.
    var cardFrame: CGRect? { card.isHidden ? nil : card.frame }
    var slotFrame: CGRect? { slot.opacity > 0 ? slot.frame : nil }

    // MARK: - Moving

    /// Picks something up: the card shrinks out of `origin` to the pointer.
    func lift(_ image: CGImage, size: CGSize, from origin: CGRect, at point: CGPoint) {
        unanimated {
            card.isHidden = false
            card.opacity = 0.95
            picture.contents = image
            card.bounds = CGRect(origin: .zero, size: size)
            picture.frame = card.bounds
            card.shadowPath = Self.rounded(card.bounds, Self.radius)
            // Held where it was taken hold of, so it does not jump; a tab is
            // not the shape of its panes, so its card hangs from the pointer.
            let isPane = origin.width >= size.width
            card.anchorPoint = CGPoint(
                x: isPane && origin.width > 0 ? min(max((point.x - origin.minX) / origin.width, 0), 1) : 0.5,
                y: isPane && origin.height > 0 ? min(max((point.y - origin.minY) / origin.height, 0), 1) : 0)
            card.position = point
        }
        guard !reducesMotion, size.width > 0 else { return }
        let start = origin.width / size.width
        animate(card, "transform.scale", from: start, to: 1, over: Pace.lift)
        animate(card, "opacity", from: start < 1 ? 0 : 0.95, to: 0.95, over: Pace.lift)
    }

    func move(to point: CGPoint) {
        unanimated { card.position = point }
    }

    /// Loosens the panes in `area` into `holes`, dims the one in hand and
    /// marks where a drop would go.
    func show(area: CGRect, holes: [CGRect], held heldRect: CGRect?, slot slotRect: CGRect?, animated: Bool) {
        let first = self.holes.isEmpty
        // Out of the panes' own edges, the first time.
        let before = first ? holes.map { $0.insetBy(dx: -Self.gap, dy: -Self.gap) } : self.holes
        setHoles(
            holes, in: area, from: before, radius: first ? 0 : Self.radius, to: Self.radius,
            over: animated && before.count == holes.count ? (first ? Pace.lift : Pace.shift) : 0)
        place(held, at: heldRect, opacity: 0.6, animated: animated)
        place(slot, at: slotRect, opacity: 1, animated: animated)
    }

    /// Ends it: the card flies to `place` and fades into what is there, and
    /// the panes close up again. The overlay takes itself away.
    func settle(area: CGRect, panes: [CGRect], card place: CGRect) {
        guard !reducesMotion, window != nil else { return removeFromSuperview() }
        // Each pane opens out of whatever part of its new place showed
        // before, so no two holes ever cross.
        let before = panes.map { pane -> CGRect in
            let seen = holes.map { $0.intersection(pane) }.filter { !$0.isNull }
                .max { $0.width * $0.height < $1.width * $1.height }
            guard let seen, seen.width > 40, seen.height > 40 else {
                return pane.insetBy(dx: pane.width * 0.06, dy: pane.height * 0.06)
            }
            return seen
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
        setHoles(panes, in: area, from: before, radius: Self.radius, to: 0, over: Pace.settle)
        fadeOut(gaps)
        self.place(held, at: nil, opacity: 0, animated: true)
        self.place(slot, at: nil, opacity: 0, animated: true)
        if !card.isHidden, card.bounds.width > 0, place.width > 0 {
            let centre = CGPoint(
                x: place.minX + place.width * card.anchorPoint.x, y: place.minY + place.height * card.anchorPoint.y)
            let from = card.position
            unanimated { card.position = centre }
            animate(card, "position", from: from, to: centre, over: Pace.settle)
            let grown = min(place.width / card.bounds.width, place.height / card.bounds.height)
            unanimated { card.setValue(grown, forKeyPath: "transform.scale") }
            animate(card, "transform.scale", from: 1, to: grown, over: Pace.settle)
        }
        fadeOut(card)
        CATransaction.commit()
    }

    // MARK: - Drawing

    private func setHoles(
        _ rects: [CGRect], in area: CGRect, from before: [CGRect], radius: CGFloat, to end: CGFloat,
        over duration: Double
    ) {
        holes = rects
        let path = Self.sheet(area, rects, end)
        unanimated { gaps.path = path }
        guard duration > 0 else { return gaps.removeAnimation(forKey: "path") }
        // Closing up starts from holes cut to the new places: carried on
        // from the old ones, two panes would cross on their way.
        animate(
            gaps, "path", from: Self.sheet(area, before, radius), to: path, over: duration,
            carryingOn: end > 0)
    }

    private func place(_ layer: CALayer, at rect: CGRect?, opacity: Float, animated: Bool) {
        let wasShown = layer.opacity > 0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || reducesMotion)
        CATransaction.setAnimationDuration(Pace.shift)
        CATransaction.setAnimationTimingFunction(Self.curve)
        if let rect {
            // A slot fades in where it is, and slides from one to the next.
            if wasShown { layer.frame = rect } else { unanimated { layer.frame = rect } }
            layer.cornerRadius = min(Self.radius, rect.height / 3)
        }
        layer.opacity = rect == nil ? 0 : opacity
        CATransaction.commit()
    }

    private func fadeOut(_ layer: CALayer) {
        let from = layer.opacity
        unanimated { layer.opacity = 0 }
        // Late, so it is seen to arrive.
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [from, from, 0]
        fade.keyTimes = [0, 0.45, 1]
        fade.duration = Pace.settle
        layer.add(fade, forKey: "opacity")
    }

    /// Quick off the mark and gentle at the end.
    private static let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)

    private func animate(
        _ layer: CALayer, _ key: String, from: Any, to: Any, over duration: Double, carryingOn: Bool = true
    ) {
        guard !reducesMotion else { return }
        let animation = CABasicAnimation(keyPath: key)
        // From where it has got to, so a change of mind does not jump back.
        let isMoving = carryingOn && layer.animation(forKey: key) != nil
        animation.fromValue = (isMoving ? layer.presentation()?.value(forKeyPath: key) : nil) ?? from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = Self.curve
        layer.add(animation, forKey: key)
    }

    private func unanimated(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// `area` with a rounded hole for each rect.
    private static func sheet(_ area: CGRect, _ holes: [CGRect], _ radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addRect(area)
        for hole in holes { path.addPath(rounded(hole, radius)) }
        return path
    }

    /// Always four lines and four curves, even with square corners: two paths
    /// animate into each other only when they are built the same.
    private static func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        let r = min(radius, rect.width / 2, rect.height / 2)
        let k = r * 0.4477
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + r), control1: CGPoint(x: rect.maxX - k, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + k))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - k),
            control2: CGPoint(x: rect.maxX - k, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - r), control1: CGPoint(x: rect.minX + k, y: rect.maxY),
            control2: CGPoint(x: rect.minX, y: rect.maxY - k))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + k),
            control2: CGPoint(x: rect.minX + k, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
