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
    public enum Axis: Hashable, Sendable {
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
            return .split(Split(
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

    /// Changes the ratio of the split that directly divides `target` along
    /// `axis`, which is what dragging a divider does.
    public func resizing(
        _ target: Leaf,
        axis: Axis,
        to ratio: Double
    ) -> SplitTree {
        guard case .split(var split) = self else { return self }

        let inFirst = split.first.contains(target)
        let inSecond = split.second.contains(target)
        // The split that owns this pane along this axis is the deepest one
        // matching the axis, so recurse first and only adjust here if no
        // deeper split claimed it.
        if split.axis == axis, case .leaf = split.first, inFirst {
            split.ratio = min(max(ratio, 0.05), 0.95)
            return .split(split)
        }
        if split.axis == axis, case .leaf = split.second, inSecond {
            split.ratio = min(max(1 - ratio, 0.05), 0.95)
            return .split(split)
        }

        if inFirst { split.first = split.first.resizing(target, axis: axis, to: ratio) }
        if inSecond { split.second = split.second.resizing(target, axis: axis, to: ratio) }
        return .split(split)
    }
}
