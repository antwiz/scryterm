import CoreGraphics

/// Where each pane and divider lands, in the container's coordinate space.
public struct SplitLayout<Leaf: Hashable> {
    public struct Pane {
        public let leaf: Leaf
        public let frame: CGRect
    }

    public struct Divider {
        public let frame: CGRect
        public let axis: SplitTree<Leaf>.Axis
        /// Which split this divider draws, in depth-first order. A drag
        /// resizes exactly this one; addressing it by an adjacent pane would
        /// be ambiguous as soon as the tree nests.
        public let splitIndex: Int
        /// Where the divider sits within the split's rect, 0-1.
        public let ratio: Double
        /// The split's rect, so a drag can turn a point back into a ratio.
        public let bounds: CGRect
    }

    public var panes: [Pane] = []
    public var dividers: [Divider] = []

    public func frame(of leaf: Leaf) -> CGRect? {
        panes.first { $0.leaf == leaf }?.frame
    }
}

extension SplitTree {
    /// Lays the tree out in `bounds`.
    ///
    /// Frames are snapped to whole pixels. A terminal grid is whole cells, and
    /// a fractional frame means a pane whose right edge lands mid-pixel --
    /// visible as a seam against its neighbour.
    public func layout(
        in bounds: CGRect,
        dividerThickness: CGFloat = 1
    ) -> SplitLayout<Leaf> {
        var result = SplitLayout<Leaf>()
        var counter = 0
        accumulate(
            into: &result,
            bounds: bounds.integral,
            dividerThickness: dividerThickness,
            counter: &counter
        )
        return result
    }

    private func accumulate(
        into result: inout SplitLayout<Leaf>,
        bounds: CGRect,
        dividerThickness: CGFloat,
        counter: inout Int
    ) {
        switch self {
        case .leaf(let leaf):
            result.panes.append(SplitLayout.Pane(leaf: leaf, frame: bounds))

        case .split(let split):
            let available: CGFloat
            switch split.axis {
            case .horizontal: available = bounds.width - dividerThickness
            case .vertical: available = bounds.height - dividerThickness
            }
            // A container too small for both panes and the divider still has
            // to produce non-negative frames.
            let usable = max(0, available)
            let firstExtent = (usable * split.ratio).rounded()
            let secondExtent = usable - firstExtent

            let firstBounds: CGRect
            let dividerFrame: CGRect
            let secondBounds: CGRect

            switch split.axis {
            case .horizontal:
                firstBounds = CGRect(
                    x: bounds.minX, y: bounds.minY,
                    width: firstExtent, height: bounds.height
                )
                dividerFrame = CGRect(
                    x: bounds.minX + firstExtent, y: bounds.minY,
                    width: dividerThickness, height: bounds.height
                )
                secondBounds = CGRect(
                    x: dividerFrame.maxX, y: bounds.minY,
                    width: secondExtent, height: bounds.height
                )
            case .vertical:
                firstBounds = CGRect(
                    x: bounds.minX, y: bounds.minY,
                    width: bounds.width, height: firstExtent
                )
                dividerFrame = CGRect(
                    x: bounds.minX, y: bounds.minY + firstExtent,
                    width: bounds.width, height: dividerThickness
                )
                secondBounds = CGRect(
                    x: bounds.minX, y: dividerFrame.maxY,
                    width: bounds.width, height: secondExtent
                )
            }

            // Numbered the same way `resizing(splitAt:to:)` walks, so a
            // divider's index addresses the split it draws.
            split.first.accumulate(
                into: &result,
                bounds: firstBounds,
                dividerThickness: dividerThickness,
                counter: &counter
            )
            let own = counter
            counter += 1
            result.dividers.append(
                SplitLayout.Divider(
                    frame: dividerFrame,
                    axis: split.axis,
                    splitIndex: own,
                    ratio: split.ratio,
                    bounds: bounds
                ))
            split.second.accumulate(
                into: &result,
                bounds: secondBounds,
                dividerThickness: dividerThickness,
                counter: &counter
            )
        }
    }
}

// MARK: - Directional focus

extension SplitTree {
    public enum Direction: Hashable, Sendable {
        case left, right, up, down
    }

    /// The pane a focus move lands on, or nil at the edge.
    ///
    /// Resolved geometrically rather than by walking the tree. Walking gives
    /// answers that are correct about structure and wrong about the screen --
    /// in a three-pane layout, "the pane to the right" is whichever one is
    /// actually there, not whichever one shares a parent.
    public func neighbor(
        of leaf: Leaf,
        direction: Direction,
        in bounds: CGRect,
        dividerThickness: CGFloat = 1
    ) -> Leaf? {
        let placed = layout(in: bounds, dividerThickness: dividerThickness)
        guard let origin = placed.frame(of: leaf) else { return nil }

        // Candidates are panes strictly beyond the origin's edge whose span
        // on the other axis overlaps it, so focus does not jump diagonally.
        var best: (leaf: Leaf, distance: CGFloat)?
        for pane in placed.panes where pane.leaf != leaf {
            let frame = pane.frame
            let distance: CGFloat
            let overlaps: Bool

            switch direction {
            case .left:
                guard frame.midX < origin.minX else { continue }
                distance = origin.minX - frame.maxX
                overlaps = frame.maxY > origin.minY && frame.minY < origin.maxY
            case .right:
                guard frame.midX > origin.maxX else { continue }
                distance = frame.minX - origin.maxX
                overlaps = frame.maxY > origin.minY && frame.minY < origin.maxY
            case .up:
                guard frame.midY < origin.minY else { continue }
                distance = origin.minY - frame.maxY
                overlaps = frame.maxX > origin.minX && frame.minX < origin.maxX
            case .down:
                guard frame.midY > origin.maxY else { continue }
                distance = frame.minY - origin.maxY
                overlaps = frame.maxX > origin.minX && frame.minX < origin.maxX
            }

            guard overlaps else { continue }
            if best == nil || distance < best!.distance {
                best = (pane.leaf, distance)
            }
        }
        return best?.leaf
    }

    /// The next leaf in reading order, wrapping. What a cycle-panes shortcut
    /// does.
    public func leaf(after leaf: Leaf) -> Leaf? {
        let all = leaves
        guard let index = all.firstIndex(of: leaf), !all.isEmpty else { return nil }
        return all[(index + 1) % all.count]
    }

    public func leaf(before leaf: Leaf) -> Leaf? {
        let all = leaves
        guard let index = all.firstIndex(of: leaf), !all.isEmpty else { return nil }
        return all[(index - 1 + all.count) % all.count]
    }
}
