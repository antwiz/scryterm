import CoreGraphics

// Rearranging panes that already exist: what a drag does to the tree.

extension SplitTree.Direction {
    /// The split that puts something on this side.
    public var axis: SplitTree.Axis { self == .left || self == .right ? .horizontal : .vertical }
    /// Whether what goes on this side comes first in that split.
    public var isBefore: Bool { self == .left || self == .up }

    /// The side of `rect` that `point` is nearest, measured in the rect's
    /// own proportions, so a wide pane does not answer up or down for all but
    /// its ends. The y axis runs down, as the layout's does.
    public init(nearest point: CGPoint, in rect: CGRect) {
        let x = rect.width > 0 ? (point.x - rect.minX) / rect.width : 0.5
        let y = rect.height > 0 ? (point.y - rect.minY) / rect.height : 0.5
        let sides: [(SplitTree.Direction, CGFloat)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
        self = sides.min { $0.1 < $1.1 }!.0
    }

    /// The half of `rect` on this side: where something dropped here goes.
    public func half(of rect: CGRect) -> CGRect {
        var half = rect
        switch self {
        case .left: half.size.width /= 2
        case .right:
            half.size.width /= 2
            half.origin.x = rect.midX
        case .up: half.size.height /= 2
        case .down:
            half.size.height /= 2
            half.origin.y = rect.midY
        }
        return half
    }

    public var opposite: Self {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}

extension SplitTree {
    /// Puts a whole arrangement on one side of `target`, sharing its room.
    /// Nil when `target` is not in the tree.
    public func inserting(_ other: SplitTree, beside target: Leaf, toward side: Direction) -> SplitTree? {
        switch self {
        case .leaf(let leaf):
            return leaf == target ? joining(other, toward: side) : nil
        case .split(var split):
            if let first = split.first.inserting(other, beside: target, toward: side) {
                split.first = first
            } else if let second = split.second.inserting(other, beside: target, toward: side) {
                split.second = second
            } else {
                return nil
            }
            return .split(split)
        }
    }

    /// Puts a whole arrangement on one side of all of this one, with `share`
    /// of the room.
    public func joining(_ other: SplitTree, toward side: Direction, share: Double = 0.5) -> SplitTree {
        .split(
            Split(
                axis: side.axis, ratio: side.isBefore ? share : 1 - share, first: side.isBefore ? other : self,
                second: side.isBefore ? self : other))
    }

    /// Moves a pane to one side of another. The same tree, ratios and all,
    /// when it is there already. Nil when either is missing or they are one.
    public func moving(_ leaf: Leaf, beside target: Leaf, toward side: Direction) -> SplitTree? {
        guard leaf != target, contains(leaf),
            let moved = removing(leaf)?.inserting(.leaf(leaf), beside: target, toward: side)
        else { return nil }
        return moved.hasShape(of: self) ? self : moved
    }

    /// Two panes in each other's places; the splits stay as they are.
    public func swapping(_ a: Leaf, _ b: Leaf) -> SplitTree {
        map { $0 == a ? b : $0 == b ? a : $0 }
    }

    /// The same panes split the same ways, whatever the ratios.
    private func hasShape(of other: SplitTree) -> Bool {
        switch (self, other) {
        case (.leaf(let a), .leaf(let b)): return a == b
        case (.split(let a), .split(let b)):
            return a.axis == b.axis && a.first.hasShape(of: b.first) && a.second.hasShape(of: b.second)
        default: return false
        }
    }
}
