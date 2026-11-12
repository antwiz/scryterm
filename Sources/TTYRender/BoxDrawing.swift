import CoreGraphics
import Foundation

/// Draws box-drawing and block-element characters as geometry instead of
/// taking them from the font.
///
/// These characters are the one place where a font is the wrong source. They
/// are meant to *tile*: a run of U+2500 must form one unbroken rule, and a
/// U+250C must meet the U+2500 beside it exactly. A font's glyphs are designed
/// for the font's own advance and line metrics, not for our cell, so at any
/// cell size that does not happen to match, the pieces land a pixel or two off
/// and every table and progress bar in every TUI shows seams.
///
/// Drawing them ourselves makes them exact by construction: strokes are placed
/// relative to the cell, so they line up at any cell size, font, or scale
/// factor. Every terminal that looks right does this.
///
/// Coverage is U+2500-U+254B (light and heavy box drawing), U+2580-U+259F
/// (blocks, shades and quadrants) and the powerline separators U+E0B0-U+E0BF.
/// The separators are private-use codepoints, but a prompt theme puts one
/// between every pair of segments and expects it to meet both exactly, which
/// is the same tiling problem: a symbol font's triangle is cut for that
/// font's line height, not this cell's. Double-line characters (U+2550-U+256C) and
/// arcs (U+256D-U+2570) still come from the font: their junctions need the
/// strokes clipped per-arm rather than run to the cell centre, and they are
/// rare enough to wait.
enum BoxDrawing {
    /// How heavy an arm of a junction is.
    private enum Weight: UInt8 {
        case none = 0
        case light = 1
        case heavy = 2
    }

    /// Powerline separators: triangles, rounded caps and diagonals, each
    /// meeting the cell's edges exactly.
    private static func drawPowerline(
        _ value: UInt32,
        into context: CGContext,
        width: Double,
        height: Double
    ) -> Bool {
        context.saveGState()
        defer { context.restoreGState() }
        // Top-left coordinates, like the rest of this file.
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        // Unlike the rectangles above, these have slanted and curved edges,
        // which alias into stairs without antialiasing. Their straight edges
        // lie on the cell's own, so nothing that has to tile is softened.
        context.setShouldAntialias(true)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(max(1.0, (height * 0.055).rounded()))
        context.setLineCap(.butt)
        context.setLineJoin(.miter)

        func point(_ x: Double, _ y: Double, mirrored: Bool = false) -> CGPoint {
            CGPoint(x: mirrored ? width - x : x, y: y)
        }
        func fill(_ points: CGPoint...) {
            context.addLines(between: points)
            context.closePath()
            context.fillPath()
        }
        func stroke(_ points: CGPoint...) {
            context.addLines(between: points)
            context.strokePath()
        }
        /// A half disc against the left edge, or the right when mirrored: the
        /// cap on a rounded segment.
        func cap(mirrored: Bool, filled: Bool) {
            // Control-point distance that makes a cubic approximate a
            // quarter circle.
            let k = (2.0.squareRoot() - 1) * 4 / 3
            let r = min(width, height / 2)
            context.move(to: point(0, 0, mirrored: mirrored))
            context.addCurve(
                to: point(r, r, mirrored: mirrored),
                control1: point(r * k, 0, mirrored: mirrored),
                control2: point(r, r - r * k, mirrored: mirrored)
            )
            context.addLine(to: point(r, height - r, mirrored: mirrored))
            context.addCurve(
                to: point(0, height, mirrored: mirrored),
                control1: point(r, height - r + r * k, mirrored: mirrored),
                control2: point(r * k, height, mirrored: mirrored)
            )
            if filled {
                context.closePath()
                context.fillPath()
            } else {
                context.strokePath()
            }
        }

        switch value {
        case 0xE0B0: fill(point(0, 0), point(width, height / 2), point(0, height))
        case 0xE0B2: fill(point(width, 0), point(0, height / 2), point(width, height))
        case 0xE0B1: stroke(point(0, 0), point(width, height / 2), point(0, height))
        case 0xE0B3: stroke(point(width, 0), point(0, height / 2), point(width, height))
        case 0xE0B4: cap(mirrored: false, filled: true)
        case 0xE0B5: cap(mirrored: false, filled: false)
        case 0xE0B6: cap(mirrored: true, filled: true)
        case 0xE0B7: cap(mirrored: true, filled: false)
        case 0xE0B8: fill(point(0, 0), point(width, height), point(0, height))
        case 0xE0BA: fill(point(width, 0), point(width, height), point(0, height))
        case 0xE0BC: fill(point(0, 0), point(width, 0), point(0, height))
        case 0xE0BE: fill(point(0, 0), point(width, 0), point(width, height))
        case 0xE0B9, 0xE0BF: stroke(point(0, 0), point(width, height))
        case 0xE0BB, 0xE0BD: stroke(point(width, 0), point(0, height))
        default: return false
        }
        return true
    }

    /// Arms of a junction, clockwise from the top.
    private struct Arms {
        var up: Weight
        var right: Weight
        var down: Weight
        var left: Weight

        init(_ up: UInt8, _ right: UInt8, _ down: UInt8, _ left: UInt8) {
            self.up = Weight(rawValue: up)!
            self.right = Weight(rawValue: right)!
            self.down = Weight(rawValue: down)!
            self.left = Weight(rawValue: left)!
        }
    }

    /// True when this scalar is drawn here rather than taken from the font.
    static func handles(_ scalar: Unicode.Scalar) -> Bool {
        junctions[scalar.value] != nil
            || (0x2580...0x259F).contains(scalar.value)
            || powerline.contains(scalar.value)
    }

    private static let powerline: ClosedRange<UInt32> = 0xE0B0...0xE0BF

    /// Draws `scalar` filling the whole cell.
    ///
    /// The context is an alpha-only mask with a bottom-left origin; all
    /// geometry below is expressed top-left and flipped on the way out, since
    /// "upper half block" is much easier to reason about that way.
    static func draw(
        _ scalar: Unicode.Scalar,
        into context: CGContext,
        cellWidth: Int,
        cellHeight: Int
    ) -> Bool {
        let width = Double(cellWidth)
        let height = Double(cellHeight)
        context.setFillColor(CGColor(gray: 1, alpha: 1))

        if powerline.contains(scalar.value) {
            return drawPowerline(scalar.value, into: context, width: width, height: height)
        }

        /// Fills a rectangle given in top-left coordinates.
        func fill(x: Double, y: Double, w: Double, h: Double, alpha: Double = 1) {
            guard w > 0, h > 0 else { return }
            context.setAlpha(alpha)
            context.fill(CGRect(x: x, y: height - y - h, width: w, height: h))
            context.setAlpha(1)
        }

        if let arms = junctions[scalar.value] {
            // A light stroke is a fraction of the cell rather than a fixed
            // pixel count, so the weight scales with the font size.
            let light = max(1.0, (height * 0.055).rounded())
            let heavy = max(light + 1, (light * 2).rounded())

            func thickness(_ weight: Weight) -> Double {
                switch weight {
                case .none: return 0
                case .light: return light
                case .heavy: return heavy
                }
            }

            // The centre of the cell, snapped so that the stroke covers whole
            // pixels. Every cell snaps the same way, which is what makes runs
            // of these characters join without seams.
            func center(_ extent: Double, _ stroke: Double) -> Double {
                ((extent - stroke) / 2).rounded()
            }

            // Horizontal arms share the vertical stroke's thickness so a tee
            // meets its stem squarely, and vice versa.
            let horizontalWeight = max(arms.left.rawValue, arms.right.rawValue)
            let verticalWeight = max(arms.up.rawValue, arms.down.rawValue)
            let horizontal = thickness(Weight(rawValue: horizontalWeight)!)
            let vertical = thickness(Weight(rawValue: verticalWeight)!)

            let midY = center(height, horizontal)
            let midX = center(width, vertical)

            // Each arm runs from the far edge to the *far* side of the
            // junction, so the centre is covered once and corners close.
            if arms.left != .none {
                fill(x: 0, y: midY, w: midX + vertical, h: horizontal)
            }
            if arms.right != .none {
                fill(x: midX, y: midY, w: width - midX, h: horizontal)
            }
            if arms.up != .none {
                fill(x: midX, y: 0, w: vertical, h: midY + horizontal)
            }
            if arms.down != .none {
                fill(x: midX, y: midY, w: vertical, h: height - midY)
            }
            return true
        }

        switch scalar.value {
        // Lower blocks, one eighth through eight eighths.
        case 0x2581...0x2588:
            let eighths = Double(scalar.value - 0x2580)
            let blockHeight = (height * eighths / 8).rounded()
            fill(x: 0, y: height - blockHeight, w: width, h: blockHeight)

        // Left blocks, seven eighths down to one eighth.
        case 0x2589...0x258F:
            let eighths = Double(0x2590 - scalar.value)
            let blockWidth = (width * eighths / 8).rounded()
            fill(x: 0, y: 0, w: blockWidth, h: height)

        case 0x2580:  // upper half
            fill(x: 0, y: 0, w: width, h: (height / 2).rounded())
        case 0x2590:  // right half
            let half = (width / 2).rounded()
            fill(x: half, y: 0, w: width - half, h: height)
        case 0x2594:  // upper one eighth
            fill(x: 0, y: 0, w: width, h: (height / 8).rounded())
        case 0x2595:  // right one eighth
            let eighth = (width / 8).rounded()
            fill(x: width - eighth, y: 0, w: eighth, h: height)

        // Shades. A flat alpha rather than the dither pattern the glyphs use:
        // at terminal sizes a dither aliases badly against the pixel grid,
        // while a uniform coverage reads as the intended density at any size.
        case 0x2591: fill(x: 0, y: 0, w: width, h: height, alpha: 0.25)
        case 0x2592: fill(x: 0, y: 0, w: width, h: height, alpha: 0.50)
        case 0x2593: fill(x: 0, y: 0, w: width, h: height, alpha: 0.75)

        // Quadrants. Bit 0 upper-left, 1 upper-right, 2 lower-left,
        // 3 lower-right.
        case 0x2596...0x259F:
            guard let mask = quadrants[scalar.value] else { return false }
            let midX = (width / 2).rounded()
            let midY = (height / 2).rounded()
            if mask & 0b0001 != 0 { fill(x: 0, y: 0, w: midX, h: midY) }
            if mask & 0b0010 != 0 { fill(x: midX, y: 0, w: width - midX, h: midY) }
            if mask & 0b0100 != 0 { fill(x: 0, y: midY, w: midX, h: height - midY) }
            if mask & 0b1000 != 0 {
                fill(x: midX, y: midY, w: width - midX, h: height - midY)
            }

        default:
            return false
        }
        return true
    }

    private static let quadrants: [UInt32: UInt8] = [
        0x2596: 0b0100,  // ▖ lower left
        0x2597: 0b1000,  // ▗ lower right
        0x2598: 0b0001,  // ▘ upper left
        0x2599: 0b1101,  // ▙
        0x259A: 0b1001,  // ▚
        0x259B: 0b0111,  // ▛
        0x259C: 0b1011,  // ▜
        0x259D: 0b0010,  // ▝ upper right
        0x259E: 0b0110,  // ▞
        0x259F: 0b1110,  // ▟
    ]

    /// Arm weights per codepoint, as (up, right, down, left).
    ///
    /// U+2504-U+250B are the dashed variants; they are drawn solid, which is
    /// the same compromise most terminals make -- a dash pattern at cell scale
    /// reads as noise.
    private static let junctions: [UInt32: Arms] = [
        0x2500: Arms(0, 1, 0, 1), 0x2501: Arms(0, 2, 0, 2),
        0x2502: Arms(1, 0, 1, 0), 0x2503: Arms(2, 0, 2, 0),
        0x2504: Arms(0, 1, 0, 1), 0x2505: Arms(0, 2, 0, 2),
        0x2506: Arms(1, 0, 1, 0), 0x2507: Arms(2, 0, 2, 0),
        0x2508: Arms(0, 1, 0, 1), 0x2509: Arms(0, 2, 0, 2),
        0x250A: Arms(1, 0, 1, 0), 0x250B: Arms(2, 0, 2, 0),
        0x250C: Arms(0, 1, 1, 0), 0x250D: Arms(0, 2, 1, 0),
        0x250E: Arms(0, 1, 2, 0), 0x250F: Arms(0, 2, 2, 0),
        0x2510: Arms(0, 0, 1, 1), 0x2511: Arms(0, 0, 1, 2),
        0x2512: Arms(0, 0, 2, 1), 0x2513: Arms(0, 0, 2, 2),
        0x2514: Arms(1, 1, 0, 0), 0x2515: Arms(1, 2, 0, 0),
        0x2516: Arms(2, 1, 0, 0), 0x2517: Arms(2, 2, 0, 0),
        0x2518: Arms(1, 0, 0, 1), 0x2519: Arms(1, 0, 0, 2),
        0x251A: Arms(2, 0, 0, 1), 0x251B: Arms(2, 0, 0, 2),
        0x251C: Arms(1, 1, 1, 0), 0x251D: Arms(1, 2, 1, 0),
        0x251E: Arms(2, 1, 1, 0), 0x251F: Arms(1, 1, 2, 0),
        0x2520: Arms(2, 1, 2, 0), 0x2521: Arms(2, 2, 1, 0),
        0x2522: Arms(1, 2, 2, 0), 0x2523: Arms(2, 2, 2, 0),
        0x2524: Arms(1, 0, 1, 1), 0x2525: Arms(1, 0, 1, 2),
        0x2526: Arms(2, 0, 1, 1), 0x2527: Arms(1, 0, 2, 1),
        0x2528: Arms(2, 0, 2, 1), 0x2529: Arms(2, 0, 1, 2),
        0x252A: Arms(1, 0, 2, 2), 0x252B: Arms(2, 0, 2, 2),
        0x252C: Arms(0, 1, 1, 1), 0x252D: Arms(0, 1, 1, 2),
        0x252E: Arms(0, 2, 1, 1), 0x252F: Arms(0, 2, 1, 2),
        0x2530: Arms(0, 1, 2, 1), 0x2531: Arms(0, 1, 2, 2),
        0x2532: Arms(0, 2, 2, 1), 0x2533: Arms(0, 2, 2, 2),
        0x2534: Arms(1, 1, 0, 1), 0x2535: Arms(1, 1, 0, 2),
        0x2536: Arms(1, 2, 0, 1), 0x2537: Arms(1, 2, 0, 2),
        0x2538: Arms(2, 1, 0, 1), 0x2539: Arms(2, 1, 0, 2),
        0x253A: Arms(2, 2, 0, 1), 0x253B: Arms(2, 2, 0, 2),
        0x253C: Arms(1, 1, 1, 1), 0x253D: Arms(1, 1, 1, 2),
        0x253E: Arms(1, 2, 1, 1), 0x253F: Arms(1, 2, 1, 2),
        0x2540: Arms(2, 1, 1, 1), 0x2541: Arms(1, 1, 2, 1),
        0x2542: Arms(2, 1, 2, 1), 0x2543: Arms(2, 1, 1, 2),
        0x2544: Arms(2, 2, 1, 1), 0x2545: Arms(1, 1, 2, 2),
        0x2546: Arms(1, 2, 2, 1), 0x2547: Arms(2, 2, 1, 2),
        0x2548: Arms(1, 2, 2, 2), 0x2549: Arms(2, 1, 2, 2),
        0x254A: Arms(2, 2, 2, 1), 0x254B: Arms(2, 2, 2, 2),
    ]
}
