import AppKit

/// A shape the chrome draws, as an outline that can be grown or shrunk.
///
/// Everything is a polygon in the end, because that is what a pixel-art
/// painter can rasterize itself: curves become enough segments that sampling
/// each art pixel's centre finds the same staircase a hand-drawn one would.
enum ChromeShape {
    case rect(CGRect, radius: CGFloat = 0)
    case ellipse(CGRect)
    case diamond(CGRect)
    /// A band with a notch cut into each end, like a scroll's ribbon.
    case ribbon(CGRect, notch: CGFloat)

    /// The same shape grown by `distance` on every side; negative shrinks.
    func outset(_ distance: CGFloat) -> ChromeShape {
        switch self {
        case .rect(let rect, let radius):
            // A square corner stays square as it grows, so a pixel-art
            // halo around a plate is a stepped rectangle, not a blob.
            .rect(
                rect.insetBy(dx: -distance, dy: -distance),
                radius: radius > 0 ? max(0, radius + distance) : 0)
        case .ellipse(let rect): .ellipse(rect.insetBy(dx: -distance, dy: -distance))
        case .diamond(let rect): .diamond(rect.insetBy(dx: -distance, dy: -distance))
        case .ribbon(let rect, let notch): .ribbon(rect.insetBy(dx: -distance, dy: -distance), notch: notch)
        }
    }

    var bounds: CGRect {
        switch self {
        case .rect(let rect, _), .ellipse(let rect), .diamond(let rect), .ribbon(let rect, _): rect
        }
    }

    var polygon: [CGPoint] {
        switch self {
        case .rect(let rect, let radius):
            let radius = min(radius, rect.width / 2, rect.height / 2)
            guard radius > 0 else {
                return [
                    CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
                ]
            }
            let steps = max(2, min(12, Int(radius / 2)))
            let centres = [
                CGPoint(x: rect.maxX - radius, y: rect.minY + radius),
                CGPoint(x: rect.maxX - radius, y: rect.maxY - radius),
                CGPoint(x: rect.minX + radius, y: rect.maxY - radius),
                CGPoint(x: rect.minX + radius, y: rect.minY + radius),
            ]
            var points: [CGPoint] = []
            for (corner, centre) in centres.enumerated() {
                let start = CGFloat(corner - 1) * .pi / 2
                for step in 0...steps {
                    let angle = start + CGFloat(step) / CGFloat(steps) * .pi / 2
                    points.append(
                        CGPoint(
                            x: centre.x + cos(angle) * radius,
                            y: centre.y + sin(angle) * radius))
                }
            }
            return points
        case .ellipse(let rect):
            return (0..<48).map { step in
                let angle = CGFloat(step) / 48 * 2 * .pi
                return CGPoint(
                    x: rect.midX + cos(angle) * rect.width / 2,
                    y: rect.midY + sin(angle) * rect.height / 2)
            }
        case .diamond(let rect):
            return [
                CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY),
            ]
        case .ribbon(let rect, let notch):
            return [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX - notch, y: rect.midY), CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX + notch, y: rect.midY),
            ]
        }
    }
}

/// Draws chrome either smoothly or as pixel art, from the same calls.
///
/// Pixel art here means a lattice of art pixels `pixel` points square,
/// anchored at the view's origin and shared by every shape, each art pixel
/// filled or not by whether its centre is inside: no antialiasing, no
/// partial cover, and glows as bands of flat colour rather than blur. The
/// caller supplies a context with antialiasing already off.
struct ChromePainter {
    /// Text held back from a pixel-art bitmap, to be drawn over it at the
    /// display's own resolution. Aliased at one bitmap pixel a point, text
    /// is legible only as large as a pixel font would be; shapes keep the
    /// look, and the words stay readable.
    final class DeferredText {
        struct Run {
            let text: NSAttributedString
            let rect: CGRect
            let glow: NSColor?
            let radius: CGFloat
        }
        private(set) var runs: [Run] = []

        func append(_ run: Run) { runs.append(run) }

        /// Draws every run through `painter`, which should be smooth.
        func replay(through painter: ChromePainter) {
            for run in runs { painter.draw(run.text, in: run.rect, glow: run.glow, radius: run.radius) }
        }
    }

    let context: CGContext
    /// Points per art pixel; zero draws smoothly.
    let pixel: CGFloat
    /// Where text goes instead of this context, when it is drawn later.
    var deferredText: DeferredText? = nil

    var isPixelArt: Bool { pixel > 0 }

    func fill(_ shape: ChromeShape, _ color: NSColor) {
        fill([shape.polygon], color)
    }

    /// The band between a shape's edge and `width` inside it.
    func stroke(_ shape: ChromeShape, width: CGFloat, _ color: NSColor) {
        fill([shape.polygon, shape.outset(-width).polygon], color)
    }

    /// A halo around a shape, `radius` points wide. Smoothly, a blurred
    /// shadow; as pixel art, flat bands an art pixel wide, each fainter.
    /// Drawn before the shape, which covers its middle.
    func glow(_ shape: ChromeShape, radius: CGFloat, _ color: NSColor) {
        guard radius > 0 else { return }
        guard isPixelArt else {
            context.saveGState()
            context.setShadow(offset: .zero, blur: radius, color: color.cgColor)
            fill(shape, color)
            context.restoreGState()
            return
        }
        let bands = max(1, Int((radius / pixel).rounded()))
        for band in 1...bands {
            let fade = 1 - CGFloat(band - 1) / CGFloat(bands)
            fill(
                [
                    shape.outset(CGFloat(band) * pixel).polygon,
                    shape.outset(CGFloat(band - 1) * pixel).polygon,
                ],
                color.withAlphaComponent(color.alphaComponent * fade * fade)
            )
        }
    }

    /// A glow on both sides of an outline: a neon tube lights the wall
    /// behind it and the inside of its own loop.
    func glow(outline shape: ChromeShape, width: CGFloat, radius: CGFloat, _ color: NSColor) {
        guard radius > 0 else { return }
        guard isPixelArt else {
            context.saveGState()
            context.setShadow(offset: .zero, blur: radius, color: color.cgColor)
            stroke(shape, width: width, color)
            context.restoreGState()
            return
        }
        glow(shape, radius: radius, color)
        // Inside, one faint band: the loop is small and holds the text.
        fill(
            [shape.outset(-width).polygon, shape.outset(-width - pixel).polygon],
            color.withAlphaComponent(color.alphaComponent * 0.3)
        )
    }

    /// Text, optionally haloed. Smoothly the halo is a shadow; as pixel art
    /// it is copies of the text an art pixel out in each direction, which
    /// outlines every glyph in a flat, fainter colour.
    func draw(_ text: NSAttributedString, in rect: CGRect, glow: NSColor? = nil, radius: CGFloat = 0) {
        if let deferredText {
            deferredText.append(.init(text: text, rect: rect, glow: glow, radius: radius))
            return
        }
        guard let glow, radius > 0 else {
            text.draw(in: rect)
            return
        }
        guard isPixelArt else {
            // Softer than the glow's own colour: a halo as strong as the
            // letters fills their counters and smears the word.
            let shadow = NSShadow()
            shadow.shadowColor = glow.withAlphaComponent(glow.alphaComponent * 0.55)
            shadow.shadowBlurRadius = radius
            shadow.shadowOffset = .zero
            let haloed = NSMutableAttributedString(attributedString: text)
            haloed.addAttribute(.shadow, value: shadow, range: NSRange(location: 0, length: haloed.length))
            haloed.draw(in: rect)
            return
        }
        // One point out, not one art pixel: a glyph's strokes are a point
        // wide, and a copy any further away reads as a second letter.
        let copy = NSMutableAttributedString(attributedString: text)
        copy.addAttribute(
            .foregroundColor, value: glow.withAlphaComponent(glow.alphaComponent * 0.35),
            range: NSRange(location: 0, length: copy.length)
        )
        for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1)] {
            copy.draw(in: rect.offsetBy(dx: dx, dy: dy))
        }
        text.draw(in: rect)
    }

    /// Pixel art that is already pixel art: an ornament draws its own parts,
    /// on whole pixels and with nearest sampling, into this context. Through
    /// the painter all the same, so a pixel-art bar's lattice is the one it
    /// lands on.
    @MainActor
    func ornament(_ ornament: Ornament, _ draw: (CGContext) -> Void) {
        context.saveGState()
        context.interpolationQuality = .none
        draw(context)
        context.restoreGState()
    }

    /// Fills the even-odd union of `polygons`.
    private func fill(_ polygons: [[CGPoint]], _ color: NSColor) {
        context.setFillColor(color.cgColor)
        guard isPixelArt else {
            let path = CGMutablePath()
            for polygon in polygons where polygon.count > 2 {
                path.addLines(between: polygon)
                path.closeSubpath()
            }
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            return
        }

        // Scanline, one row of art pixels at a time, sampling at centres.
        let points = polygons.joined()
        guard let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return }
        var rects: [CGRect] = []
        for row in Int(floor(top / pixel))..<Int(ceil(bottom / pixel)) {
            let y = (CGFloat(row) + 0.5) * pixel
            var crossings: [CGFloat] = []
            for polygon in polygons where polygon.count > 2 {
                for index in polygon.indices {
                    let a = polygon[index]
                    let b = polygon[(index + 1) % polygon.count]
                    if (a.y <= y) != (b.y <= y) {
                        crossings.append(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x))
                    }
                }
            }
            crossings.sort()
            for pair in stride(from: 0, to: crossings.count - 1, by: 2) {
                let first = ceil(crossings[pair] / pixel - 0.5)
                let last = floor(crossings[pair + 1] / pixel - 0.5)
                guard last >= first else { continue }
                rects.append(
                    CGRect(
                        x: first * pixel, y: CGFloat(row) * pixel,
                        width: (last - first + 1) * pixel, height: pixel))
            }
        }
        context.fill(rects)
    }
}
