import CoreGraphics

/// A binary tree of panes.
///
/// Keeping it a pure value type generic over its leaf means the interesting
/// parts -- splitting, collapsing, layout, directional focus -- are testable
/// without a window, a GPU or a process.
public indirect enum SplitTree<Leaf: Hashable>: Hashable {
    case leaf(Leaf)
    case split(Split)

    /// Which way a split divides its space.
    public enum Axis: Hashable, Sendable, Codable {
        /// Children sit side by side, divided by a vertical line.
        case horizontal
        /// Children sit stacked, divided by a horizontal line.
        case vertical
    }

    public struct Split: Hashable {
        public var axis: Axis
        /// Fraction of the available space given to `first`, 0-1.
        public var ratio: Double
        public var first: SplitTree
        public var second: SplitTree

        public init(axis: Axis, ratio: Double = 0.5, first: SplitTree, second: SplitTree) {
            self.axis = axis
            self.ratio = min(max(ratio, 0.05), 0.95)
            self.first = first
            self.second = second
        }
    }

    // MARK: - Contents

    /// Every leaf, left to right and top to bottom.
    public var leaves: [Leaf] {
        switch self {
        case .leaf(let leaf): return [leaf]
        case .split(let split): return split.first.leaves + split.second.leaves
        }
    }

    public var count: Int { leaves.count }

    public func contains(_ leaf: Leaf) -> Bool {
        switch self {
        case .leaf(let existing): return existing == leaf
        case .split(let split):
            return split.first.contains(leaf) || split.second.contains(leaf)
        }
    }

    // MARK: - Editing

    /// Replaces `target` with a split holding it and `newLeaf`.
    ///
    /// - Parameter before: put the new pane first, which is what splitting
    ///   "left" or "up" means.
    /// - Returns: the new tree, or nil when `target` is not in it.
    public func splitting(
        _ target: Leaf,
        with newLeaf: Leaf,
        axis: Axis,
        before: Bool = false,
        ratio: Double = 0.5
    ) -> SplitTree? {
        switch self {
        case .leaf(let existing):
            guard existing == target else { return nil }
            return .split(
                Split(
                    axis: axis,
                    ratio: ratio,
                    first: before ? .leaf(newLeaf) : .leaf(existing),
                    second: before ? .leaf(existing) : .leaf(newLeaf)
                ))

        case .split(let split):
            if let replaced = split.first.splitting(
                target, with: newLeaf, axis: axis, before: before, ratio: ratio
            ) {
                var updated = split
                updated.first = replaced
                return .split(updated)
            }
            if let replaced = split.second.splitting(
                target, with: newLeaf, axis: axis, before: before, ratio: ratio
            ) {
                var updated = split
                updated.second = replaced
                return .split(updated)
            }
            return nil
        }
    }

    /// Removes a leaf, collapsing the split that held it.
    ///
    /// - Returns: the new tree, or nil when removing the last pane -- there
    ///   is no such thing as an empty tree, so the caller closes the window.
    public func removing(_ target: Leaf) -> SplitTree? {
        switch self {
        case .leaf(let existing):
            return existing == target ? nil : self

        case .split(let split):
            // A split whose child collapses is replaced by its sibling, which
            // is what keeps the tree from filling with one-child splits.
            if split.first.contains(target) {
                guard let remaining = split.first.removing(target) else {
                    return split.second
                }
                var updated = split
                updated.first = remaining
                return .split(updated)
            }
            if split.second.contains(target) {
                guard let remaining = split.second.removing(target) else {
                    return split.first
                }
                var updated = split
                updated.second = remaining
                return .split(updated)
            }
            return self
        }
    }

    /// Changes the ratio of one split, identified by its position in a
    /// depth-first walk.
    ///
    /// Addressed by index rather than by a leaf inside it: a leaf can sit
    /// under several splits on the same axis, so "the split that divides this
    /// pane horizontally" is ambiguous as soon as the tree is more than one
    /// level deep. A divider knows exactly which split it draws.
    public func resizing(splitAt index: Int, to ratio: Double) -> SplitTree {
        var counter = 0
        return resizing(splitAt: index, to: ratio, counter: &counter)
    }

    private func resizing(
        splitAt index: Int,
        to ratio: Double,
        counter: inout Int
    ) -> SplitTree {
        guard case .split(var split) = self else { return self }

        // Depth-first, matching the order dividers are emitted in: a split is
        // numbered before its second child but after its first.
        split.first = split.first.resizing(splitAt: index, to: ratio, counter: &counter)
        let own = counter
        counter += 1
        if own == index { split.ratio = min(max(ratio, 0.05), 0.95) }
        split.second = split.second.resizing(splitAt: index, to: ratio, counter: &counter)

        return .split(split)
    }

    /// The same arrangement over other leaves: what a saved layout's panes
    /// become when they are started again, and what live panes become when
    /// they are saved.
    public func map<Other: Hashable>(_ transform: (Leaf) throws -> Other) rethrows -> SplitTree<Other> {
        switch self {
        case .leaf(let leaf):
            return SplitTree<Other>.leaf(try transform(leaf))
        case .split(let split):
            // Each tree has its own nested Axis type, generic or not.
            let axis: SplitTree<Other>.Axis = split.axis == .horizontal ? .horizontal : .vertical
            return SplitTree<Other>.split(
                SplitTree<Other>.Split(
                    axis: axis, ratio: split.ratio,
                    first: try split.first.map(transform), second: try split.second.map(transform)
                ))
        }
    }

    /// How many splits the tree has, which is one fewer than its leaves.
    public var splitCount: Int {
        switch self {
        case .leaf: return 0
        case .split(let split): return 1 + split.first.splitCount + split.second.splitCount
        }
    }
}

// A saved layout is a tree of what each pane needs to start again.
extension SplitTree: Codable where Leaf: Codable {}
extension SplitTree.Split: Codable where Leaf: Codable {}
extension SplitTree: Sendable where Leaf: Sendable {}
extension SplitTree.Split: Sendable where Leaf: Sendable {}
