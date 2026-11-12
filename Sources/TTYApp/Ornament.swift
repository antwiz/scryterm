import AppKit
import TTYTheme

/// A pixel-art decoration, ready to lay along a rule or around a frame.
///
/// The parts are a sprite sheet's animations, first frame each, so the same
/// generators and `ttysprite` serve both. Every part is drawn at a whole
/// number of device pixels per art pixel and edges tile in whole parts,
/// clipped where they run out: stretching a tile would resample it, which is
/// the one thing pixel art cannot survive.
@MainActor
struct Ornament {
    struct Part {
        let image: CGImage
        let width: Int
        let height: Int
    }

    enum Direction { case horizontal, vertical }

    let style: OrnamentStyle
    private let parts: [String: Part]

    init?(_ style: OrnamentStyle?) {
        guard let style, let loaded = SpriteSheets.load(style.source) else { return nil }
        self.style = style
        var parts: [String: Part] = [:]
        for (name, frames) in loaded.frames {
            guard let image = frames.first, let animation = loaded.sheet.animations[name] else { continue }
            parts[name] = Part(image: image, width: animation.width, height: animation.height)
        }
        self.parts = parts
    }

    /// Points per art pixel at `backing` device pixels a point.
    func pixel(backing: CGFloat) -> CGFloat {
        max(1, (CGFloat(style.scale) * backing).rounded()) / backing
    }

    /// How thick a rule running in `direction` is, in points.
    func thickness(_ direction: Direction, pixel: CGFloat) -> CGFloat {
        let parts = ruleParts(direction)
        let across = parts.compactMap { $0 }.map { direction == .horizontal ? $0.height : $0.width }
        return CGFloat(across.max() ?? 0) * pixel
    }

    private func ruleParts(_ direction: Direction) -> [Part?] {
        let prefix = direction == .horizontal ? "horizontal" : "vertical"
        return [parts[prefix], parts["\(prefix)-start"], parts["\(prefix)-end"], parts["\(prefix)-center"]]
    }

    /// How far a frame reaches in from each edge: its edge tiles' thickness
    /// plus its inset. The window keeps its content inside this, so the
    /// frame decorates the edge rather than covering the panes; only
    /// corners and centrepieces larger than an edge reach further in.
    func frameInsets(pixel: CGFloat) -> NSEdgeInsets {
        let inset = CGFloat(style.inset)
        func across(_ name: String, _ vertical: Bool) -> CGFloat {
            parts[name].map { CGFloat(vertical ? $0.width : $0.height) * pixel + inset } ?? 0
        }
        return NSEdgeInsets(
            top: across("top", false), left: across("left", true),
            bottom: across("bottom", false), right: across("right", true))
    }

    // MARK: - Drawing

    /// A rule along `rect`, centred across it: the tile repeated from end to
    /// end, caps at each end and the centrepiece in the middle.
    func drawRule(in rect: CGRect, _ direction: Direction, pixel: CGFloat, context: CGContext) {
        let prefix = direction == .horizontal ? "horizontal" : "vertical"
        let thickness = thickness(direction, pixel: pixel)
        guard thickness > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(style.opacity)
        context.interpolationQuality = .none

        // Centred across, on the device-pixel grid.
        let snap = { (value: CGFloat) in (value / pixel).rounded(.down) * pixel }
        let band: CGRect =
            direction == .horizontal
            ? CGRect(x: rect.minX, y: snap(rect.midY - thickness / 2), width: rect.width, height: thickness)
            : CGRect(x: snap(rect.midX - thickness / 2), y: rect.minY, width: thickness, height: rect.height)
        let start = parts["\(prefix)-start"]
        let end = parts["\(prefix)-end"]
        let startLength = start.map { CGFloat(direction == .horizontal ? $0.width : $0.height) * pixel } ?? 0
        let endLength = end.map { CGFloat(direction == .horizontal ? $0.width : $0.height) * pixel } ?? 0

        if let tile = parts[prefix] {
            let span: CGRect =
                direction == .horizontal
                ? CGRect(
                    x: band.minX + startLength, y: band.minY,
                    width: max(0, band.width - startLength - endLength), height: band.height)
                : CGRect(
                    x: band.minX, y: band.minY + startLength,
                    width: band.width, height: max(0, band.height - startLength - endLength))
            self.tile(tile, along: span, direction, pixel: pixel, context: context)
        }
        if let start { draw(start, at: band.origin, centredIn: band, direction, pixel: pixel, context: context) }
        if let end {
            let origin =
                direction == .horizontal
                ? CGPoint(x: band.maxX - endLength, y: band.minY)
                : CGPoint(x: band.minX, y: band.maxY - endLength)
            draw(end, at: origin, centredIn: band, direction, pixel: pixel, context: context)
        }
        if let center = parts["\(prefix)-center"] {
            let length = CGFloat(direction == .horizontal ? center.width : center.height) * pixel
            let origin =
                direction == .horizontal
                ? CGPoint(x: snap(band.midX - length / 2), y: band.minY)
                : CGPoint(x: band.minX, y: snap(band.midY - length / 2))
            draw(center, at: origin, centredIn: band, direction, pixel: pixel, context: context)
        }
    }

    /// A frame just inside `rect`: corners, the edges tiled between them,
    /// and a centrepiece on each edge that has one.
    func drawFrame(in outer: CGRect, pixel: CGFloat, context: CGContext) {
        let rect = outer.insetBy(dx: CGFloat(style.inset), dy: CGFloat(style.inset))
        guard rect.width > 0, rect.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setAlpha(style.opacity)
        context.interpolationQuality = .none
        let snap = { (value: CGFloat) in (value / pixel).rounded(.down) * pixel }
        func size(_ part: Part?) -> CGSize {
            part.map { CGSize(width: CGFloat($0.width) * pixel, height: CGFloat($0.height) * pixel) } ?? .zero
        }
        let topLeft = parts["top-left"]
        let topRight = parts["top-right"]
        let bottomLeft = parts["bottom-left"]
        let bottomRight = parts["bottom-right"]

        if let top = parts["top"] {
            tile(
                top,
                along: CGRect(
                    x: rect.minX + size(topLeft).width, y: rect.minY,
                    width: rect.width - size(topLeft).width - size(topRight).width,
                    height: size(top).height), .horizontal, pixel: pixel, context: context)
        }
        if let bottom = parts["bottom"] {
            let height = size(bottom).height
            tile(
                bottom,
                along: CGRect(
                    x: rect.minX + size(bottomLeft).width, y: snap(rect.maxY - height),
                    width: rect.width - size(bottomLeft).width - size(bottomRight).width,
                    height: height), .horizontal, pixel: pixel, context: context)
        }
        if let left = parts["left"] {
            tile(
                left,
                along: CGRect(
                    x: rect.minX, y: rect.minY + size(topLeft).height,
                    width: size(left).width,
                    height: rect.height - size(topLeft).height - size(bottomLeft).height),
                .vertical, pixel: pixel, context: context)
        }
        if let right = parts["right"] {
            let width = size(right).width
            tile(
                right,
                along: CGRect(
                    x: snap(rect.maxX - width), y: rect.minY + size(topRight).height,
                    width: width,
                    height: rect.height - size(topRight).height - size(bottomRight).height),
                .vertical, pixel: pixel, context: context)
        }

        // Centrepieces, then corners over everything they meet.
        if let part = parts["top-center"] {
            place(part, CGPoint(x: snap(rect.midX - size(part).width / 2), y: rect.minY), context, pixel)
        }
        if let part = parts["bottom-center"] {
            place(
                part, CGPoint(x: snap(rect.midX - size(part).width / 2), y: snap(rect.maxY - size(part).height)),
                context, pixel)
        }
        if let part = parts["left-center"] {
            place(part, CGPoint(x: rect.minX, y: snap(rect.midY - size(part).height / 2)), context, pixel)
        }
        if let part = parts["right-center"] {
            place(
                part, CGPoint(x: snap(rect.maxX - size(part).width), y: snap(rect.midY - size(part).height / 2)),
                context, pixel)
        }
        if let topLeft { place(topLeft, rect.origin, context, pixel) }
        if let topRight {
            place(topRight, CGPoint(x: snap(rect.maxX - size(topRight).width), y: rect.minY), context, pixel)
        }
        if let bottomLeft {
            place(bottomLeft, CGPoint(x: rect.minX, y: snap(rect.maxY - size(bottomLeft).height)), context, pixel)
        }
        if let bottomRight {
            place(
                bottomRight,
                CGPoint(
                    x: snap(rect.maxX - size(bottomRight).width),
                    y: snap(rect.maxY - size(bottomRight).height)), context, pixel)
        }
    }

    /// Whole tiles from the start of `span`, the last one clipped.
    private func tile(_ part: Part, along span: CGRect, _ direction: Direction, pixel: CGFloat, context: CGContext) {
        guard span.width > 0, span.height > 0 else { return }
        let length = CGFloat(direction == .horizontal ? part.width : part.height) * pixel
        guard length > 0 else { return }
        context.saveGState()
        context.clip(to: span)
        var offset: CGFloat = 0
        let total = direction == .horizontal ? span.width : span.height
        while offset < total {
            let origin =
                direction == .horizontal
                ? CGPoint(x: span.minX + offset, y: span.minY)
                : CGPoint(x: span.minX, y: span.minY + offset)
            draw(part, at: origin, centredIn: span, direction, pixel: pixel, context: context)
            offset += length
        }
        context.restoreGState()
    }

    /// A part at `origin` along a rule, centred across `band`.
    private func draw(
        _ part: Part, at origin: CGPoint, centredIn band: CGRect, _ direction: Direction,
        pixel: CGFloat, context: CGContext
    ) {
        let snap = { (value: CGFloat) in (value / pixel).rounded(.down) * pixel }
        let point =
            direction == .horizontal
            ? CGPoint(x: origin.x, y: snap(band.midY - CGFloat(part.height) * pixel / 2))
            : CGPoint(x: snap(band.midX - CGFloat(part.width) * pixel / 2), y: origin.y)
        place(part, point, context, pixel)
    }

    /// Draws a part with its top-left at `origin`, in a flipped context.
    private func place(_ part: Part, _ origin: CGPoint, _ context: CGContext, _ pixel: CGFloat) {
        let size = CGSize(width: CGFloat(part.width) * pixel, height: CGFloat(part.height) * pixel)
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y + size.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(part.image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }
}

/// The window's frame, drawn over everything but the window's sprite.
///
/// Decoration only: it takes no clicks, and like the rings it is an overlay
/// the renderer never sees, so a capture composites it separately.
@MainActor
public final class OrnamentFrameView: NSView {
    var ornament: Ornament? {
        didSet { needsDisplay = true }
    }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    var pixel: CGFloat {
        ornament?.pixel(backing: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2) ?? 1
    }

    /// What the frame reserves at each edge, for the window to lay out in.
    var insets: NSEdgeInsets {
        ornament?.frameInsets(pixel: pixel) ?? NSEdgeInsets()
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ornament, let context = NSGraphicsContext.current?.cgContext else { return }
        ornament.drawFrame(in: bounds, pixel: pixel, context: context)
    }
}
