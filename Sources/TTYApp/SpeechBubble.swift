import AppKit
import QuartzCore
import TTYTheme

/// The thought cloud a clicked sprite speaks in.
///
/// One per window, over everything, so a tab's sprite can speak past the
/// edge of its tab. The cloud is pixel art when the theme asks -- drawn at
/// an art pixel per bitmap pixel and enlarged with nearest sampling, like a
/// pixel-art bar -- and the words are always drawn sharp over it, for the
/// same reason a bar's are. Core Animation pops it in and fades it out, so
/// it asks nothing of the frame loop; a single timer takes it down.
@MainActor
public final class SpeechBubbleView: NSView {
    var style = BubbleStyle() {
        didSet { if style != oldValue { needsDisplay = true } }
    }

    /// What it says now, for tests and capture.
    private(set) var text: String?

    /// The cloud's body and its puffs, in the view's coordinates.
    private var body: CGRect = .zero
    private var puffs: [CGRect] = []
    private var dismissal: Timer?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        // Layer-backed from the start, so the first pop has a layer to run on.
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override var isFlipped: Bool { true }

    /// A click on the cloud waves it away.
    public override func mouseDown(with event: NSEvent) { dismiss() }

    // MARK: - Showing

    /// Says `line` from a sprite at `sprite`, staying inside `room`; both in
    /// the superview's coordinates.
    func show(_ line: String, from sprite: CGRect, within room: CGRect) {
        text = line
        let geometry = Self.layout(text: attributed(line), style: style, sprite: sprite, room: room)
        frame = geometry.frame
        body = geometry.body
        puffs = geometry.puffs
        isHidden = false
        alphaValue = 1
        needsDisplay = true
        pop(from: geometry.tail)

        dismissal?.invalidate()
        let timer = Timer(timeInterval: style.duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dismissal = timer
    }

    func dismiss() {
        dismissal?.invalidate()
        dismissal = nil
        guard !isHidden else { return }
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.25
                animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.alphaValue == 0 else { return }
                    self.isHidden = true
                    self.text = nil
                }
            })
    }

    /// Grows the cloud out of its tail with a little overshoot, the way a
    /// thought bubble appears in a comic.
    private func pop(from tail: CGPoint) {
        guard let layer, layer.bounds.width > 0, layer.bounds.height > 0 else { return }
        // A layer scales about its anchor, which AppKit owns and resets on
        // layout; so the transform carries the move to the tail and back
        // instead. The layer's y runs up unless its contents are flipped.
        let size = layer.bounds.size
        let pivot = CGPoint(x: layer.anchorPoint.x * size.width, y: layer.anchorPoint.y * size.height)
        let point = CGPoint(x: tail.x, y: layer.contentsAreFlipped() ? tail.y : size.height - tail.y)
        func scaled(_ factor: CGFloat) -> CATransform3D {
            let toTail = CATransform3DMakeTranslation(point.x - pivot.x, point.y - pivot.y, 0)
            let back = CATransform3DMakeTranslation(pivot.x - point.x, pivot.y - point.y, 0)
            return CATransform3DConcat(CATransform3DConcat(back, CATransform3DMakeScale(factor, factor, 1)), toTail)
        }

        let grow = CASpringAnimation(keyPath: "transform")
        grow.fromValue = scaled(0.2)
        grow.toValue = CATransform3DIdentity
        grow.damping = 11
        grow.stiffness = 220
        grow.duration = grow.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        layer.add(grow, forKey: "pop")
        layer.add(fade, forKey: "fade")
    }

    // MARK: - Layout

    struct Geometry {
        /// The view's frame, in the superview's coordinates.
        let frame: CGRect
        /// The cloud and its puffs, in the view's.
        let body: CGRect
        let puffs: [CGRect]
        /// Where the puffs start, by the sprite, in the view's coordinates.
        let tail: CGPoint
    }

    /// Points between the cloud's text and its scalloped edge.
    static let padding = CGSize(width: 13, height: 9)
    /// Room for the puffs between sprite and cloud.
    static let gap: CGFloat = 26

    /// Above the sprite if it fits, else below; centred on it and kept
    /// inside `room`. The puffs trail from the sprite to the cloud.
    static func layout(text: NSAttributedString, style: BubbleStyle, sprite: CGRect, room: CGRect) -> Geometry {
        let maxText = max(40, min(CGFloat(style.maxWidth), room.width - 2 * padding.width - 8))
        let measured = text.boundingRect(
            with: CGSize(width: maxText, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let size = CGSize(
            width: ceil(measured.width) + 2 * padding.width,
            height: ceil(measured.height) + 2 * padding.height)

        let above = sprite.minY - gap - size.height >= room.minY
        var cloud = CGRect(
            x: sprite.midX - size.width / 2,
            y: above ? sprite.minY - gap - size.height : sprite.maxY + gap,
            width: size.width, height: size.height
        )
        cloud.origin.x = min(max(cloud.minX, room.minX + 4), room.maxX - 4 - cloud.width)
        cloud.origin.y = min(max(cloud.minY, room.minY + 4), room.maxY - 4 - cloud.height)

        // Three puffs, smallest by the sprite, stepping toward the cloud.
        let start = CGPoint(x: sprite.midX, y: above ? sprite.minY - 2 : sprite.maxY + 2)
        let end = CGPoint(
            x: min(max(sprite.midX, cloud.minX + 10), cloud.maxX - 10),
            y: above ? cloud.maxY : cloud.minY)
        let puffs: [CGRect] = [(0.1, 2), (0.45, 2.5), (0.8, 3.5)].map { t, radius in
            let x = start.x + (end.x - start.x) * t
            let y = start.y + (end.y - start.y) * t
            return CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
        }

        // The view holds the cloud and its puffs, with room for the outline.
        let frame = puffs.reduce(cloud) { $0.union($1) }.insetBy(dx: -3, dy: -3).integral
        let shift = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        return Geometry(
            frame: frame, body: cloud.applying(shift), puffs: puffs.map { $0.applying(shift) },
            tail: start.applying(shift)
        )
    }

    private func attributed(_ line: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(
            string: line,
            attributes: [
                .font: TabBarView.font(family: style.fontFamily, size: CGFloat(style.fontSize), bold: false),
                .foregroundColor: Self.color(style.color),
                .paragraphStyle: paragraph,
            ])
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let text, let context = NSGraphicsContext.current?.cgContext else { return }
        let pixel = CGFloat(style.pixel)
        if pixel > 0 {
            drawPixelCloud(in: context, pixel: pixel)
        } else {
            paintCloud(in: context, outline: 1.5)
        }
        attributed(text).draw(
            with: body.insetBy(dx: Self.padding.width, dy: Self.padding.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
    }

    /// The cloud as pixel art: each art pixel filled or not by whether its
    /// centre is inside a shape, then enlarged with nearest sampling.
    /// Sampled here rather than left to an aliased CoreGraphics fill, which
    /// swells small curves until the puffs merge and the bumps flatten.
    private func drawPixelCloud(in context: CGContext, pixel: CGFloat) {
        let width = Int(ceil(bounds.width / pixel))
        let height = Int(ceil(bounds.height / pixel))
        guard width > 0, height > 0 else { return }
        let shapes = Self.cloudShapes(body) + puffs.map { (rect: $0, radius: $0.width / 2) }
        let fill = Self.bytes(style.background)
        let edge = Self.bytes(style.borderColor)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let centre = CGPoint(x: (CGFloat(column) + 0.5) * pixel, y: (CGFloat(row) + 0.5) * pixel)
                let colour: [UInt8]
                if shapes.contains(where: { Self.contains($0, centre, grownBy: 0) }) {
                    colour = fill
                } else if shapes.contains(where: { Self.contains($0, centre, grownBy: pixel) }) {
                    colour = edge
                } else {
                    continue
                }
                // Rows run top-down in memory, as the view does.
                let index = (row * width + column) * 4
                buffer.replaceSubrange(index..<index + 4, with: colour)
            }
        }
        guard let provider = CGDataProvider(data: Data(buffer) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        else { return }
        context.saveGState()
        context.interpolationQuality = .none
        context.translateBy(x: 0, y: CGFloat(height) * pixel)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width) * pixel, height: CGFloat(height) * pixel))
        context.restoreGState()
    }

    /// Whether `point` is inside a rounded rectangle grown by `grow`.
    static func contains(_ shape: (rect: CGRect, radius: CGFloat), _ point: CGPoint, grownBy grow: CGFloat) -> Bool {
        let rect = shape.rect.insetBy(dx: -grow, dy: -grow)
        let radius = min(shape.radius + grow, rect.width / 2, rect.height / 2)
        // Distance from the rectangle shrunk by the radius, which is zero
        // anywhere inside it; the corners round off at `radius` from it.
        let dx = max(rect.minX + radius - point.x, 0, point.x - (rect.maxX - radius))
        let dy = max(rect.minY + radius - point.y, 0, point.y - (rect.maxY - radius))
        return dx * dx + dy * dy <= radius * radius
    }

    private static func bytes(_ color: ThemeColor) -> [UInt8] { [color.red, color.green, color.blue, 255] }

    /// The scalloped body and the puffs: everything grown by `outline` in
    /// the border colour, then everything again in the fill.
    private func paintCloud(in context: CGContext, outline: CGFloat) {
        let shapes = Self.cloudShapes(body) + puffs.map { (rect: $0, radius: $0.width / 2) }
        for (grow, color) in [(outline, style.borderColor), (0, style.background)] {
            context.setFillColor(Self.color(color).cgColor)
            for shape in shapes {
                let rect = shape.rect.insetBy(dx: -grow, dy: -grow)
                let radius = min(shape.radius + grow, rect.width / 2, rect.height / 2)
                context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            }
            context.fillPath()
        }
    }

    /// A cloud: a capsule core with a ring of big bumps round its edge,
    /// alternately larger and smaller, and spaced far enough apart that the
    /// dips between them read as a cloud's rather than a rectangle's.
    static func cloudShapes(_ body: CGRect) -> [(rect: CGRect, radius: CGFloat)] {
        let bump = min(max(body.height * 0.34, 6), 13)
        let core = body.insetBy(dx: bump * 0.55, dy: bump * 0.55)
        var shapes: [(rect: CGRect, radius: CGFloat)] = [(core, core.height / 2)]
        let ring = body.insetBy(dx: bump, dy: bump)
        var count = 0
        func circle(_ x: CGFloat, _ y: CGFloat) {
            let radius = bump * (count % 2 == 0 ? 1 : 0.8)
            count += 1
            shapes.append((CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius), radius))
        }
        let across = max(1, Int((ring.width / (bump * 1.7)).rounded()))
        for index in 0...across {
            let x = ring.minX + ring.width * CGFloat(index) / CGFloat(across)
            circle(x, ring.minY)
            circle(x, ring.maxY)
        }
        let down = max(1, Int((ring.height / (bump * 1.7)).rounded()))
        for index in 1..<down {
            let y = ring.minY + ring.height * CGFloat(index) / CGFloat(down)
            circle(ring.minX, y)
            circle(ring.maxX, y)
        }
        return shapes
    }

    private static func color(_ color: ThemeColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255, alpha: 1)
    }
}
