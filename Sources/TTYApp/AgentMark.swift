import AppKit

/// An agent's mark: its colour, and the pixel creature that goes with it.
///
/// Every surface that says "this agent" draws this one value -- its tab, the
/// file it wrote last, the directory bar of a pane it shares a checkout
/// with, the Worktrees section -- so there is one thing to recognise.
public struct AgentMark: Equatable {
    var colour: NSColor
    /// Which creature; nil for a plain square, as `agent-marks = squares`
    /// asks.
    var emblem: Int?

    /// Points per art pixel: three device pixels on a Retina display.
    static let cell: CGFloat = 1.5
    static let squareSize: CGFloat = 8

    /// The creature's rows, `x` drawn.
    var art: [String]? { emblem.map { Self.emblems[$0 % Self.emblems.count] } }

    var size: CGSize {
        art == nil
            ? CGSize(width: Self.squareSize, height: Self.squareSize)
            : CGSize(width: CGFloat(Self.columns) * Self.cell, height: CGFloat(Self.rows) * Self.cell)
    }

    /// Draws it from `x`, centred on `midY`, a square at `side` points where
    /// a surface keeps its squares smaller.
    func draw(x: CGFloat, midY: CGFloat, alpha: CGFloat = 1, square side: CGFloat = squareSize) {
        colour.withAlphaComponent(colour.alphaComponent * alpha).setFill()
        guard let art else {
            let box = CGRect(x: x, y: (midY - side / 2).rounded(), width: side, height: side)
            NSBezierPath(roundedRect: box, xRadius: side / 4, yRadius: side / 4).fill()
            return
        }
        Self.fill(art, at: CGPoint(x: x, y: midY - size.height / 2))
    }

    /// Fills the art's pixels in the current colour, a run at a time.
    static func fill(_ art: [String], at origin: CGPoint) {
        let origin = CGPoint(x: (origin.x * 2).rounded() / 2, y: (origin.y * 2).rounded() / 2)
        for (row, pixels) in art.enumerated() {
            for run in runs(pixels) {
                CGRect(
                    x: origin.x + CGFloat(run.start) * cell, y: origin.y + CGFloat(row) * cell,
                    width: CGFloat(run.length) * cell, height: cell
                ).fill()
            }
        }
    }

    /// The stretches of drawn pixels in a row.
    static func runs(_ pixels: String) -> [(start: Int, length: Int)] {
        var found: [(start: Int, length: Int)] = []
        for (column, pixel) in pixels.enumerated() where pixel == "x" {
            if let last = found.last, last.start + last.length == column {
                found[found.count - 1].length += 1
            } else {
                found.append((column, 1))
            }
        }
        return found
    }

    static let columns = 7
    static let rows = 6

    /// The creatures, in the order agents get them. Each is told from the
    /// others by its outline, without its colour, and all are one size, so
    /// names line up. Two more than there are colours, so a seventh agent
    /// shares a colour with the first but not a shape.
    static let emblems: [[String]] = [
        // Squid.
        ["..x.x..", ".xxxxx.", "xx.x.xx", "xxxxxxx", ".x.x.x.", "x.....x"],
        // Cat.
        ["x.....x", "xx...xx", "xxxxxxx", "x.xxx.x", "xxxxxxx", "..xxx.."],
        // Mushroom.
        ["..xxx..", ".xxxxx.", "xx.x.xx", "xxxxxxx", "..x.x..", "..xxx.."],
        // Robot.
        ["...x...", "xxxxxxx", "x.xxx.x", "xxxxxxx", ".x...x.", "xx...xx"],
        // Ghost.
        [".xxxxx.", "xx.x.xx", "xx.x.xx", "xxxxxxx", "xxxxxxx", "x.x.x.x"],
        // Crab.
        ["x.....x", "x.x.x.x", ".xxxxx.", ".xxxxx.", "x.x.x.x", "x.....x"],
        // Bird.
        ["..xx...", ".x.xx..", "xxxxx.x", "..xxxxx", "..xxxx.", "...x.x."],
        // Beetle.
        [".x...x.", "..xxx..", "x.xxx.x", ".xx.xx.", "x.xxx.x", ".x...x."],
    ]
}
