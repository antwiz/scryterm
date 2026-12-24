import CoreGraphics
import Foundation
import Testing

@testable import TTYPanes

private typealias Tree = SplitTree<String>

private let screen = CGRect(x: 0, y: 0, width: 800, height: 600)

// MARK: - Structure

@Test func aSingleLeafIsATree() {
    let tree = Tree.leaf("a")
    #expect(tree.leaves == ["a"])
    #expect(tree.count == 1)
    #expect(tree.contains("a"))
    #expect(!tree.contains("b"))
}

@Test func splittingReplacesALeafWithAPair() throws {
    let tree = try #require(
        Tree.leaf("a").splitting("a", with: "b", axis: .horizontal)
    )
    #expect(tree.leaves == ["a", "b"])
    #expect(tree.count == 2)
}

@Test func splittingBeforePutsTheNewPaneFirst() throws {
    // Splitting "left" or "up" means the new pane takes the leading half.
    let tree = try #require(
        Tree.leaf("a").splitting("a", with: "b", axis: .horizontal, before: true)
    )
    #expect(tree.leaves == ["b", "a"])
}

@Test func splittingAnAbsentLeafChangesNothing() {
    #expect(Tree.leaf("a").splitting("zzz", with: "b", axis: .horizontal) == nil)
}

@Test func splittingNestsArbitrarilyDeep() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))
    tree = try #require(tree.splitting("c", with: "d", axis: .horizontal))
    #expect(tree.leaves == ["a", "b", "c", "d"])
}

@Test func removingCollapsesTheSplitThatHeldIt() throws {
    var tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.removing("b"))
    // The sibling replaces the split rather than leaving a one-child split
    // behind, which is what stops the tree filling with degenerate nodes.
    #expect(tree == .leaf("a"))
}

@Test func removingTheLastPaneYieldsNoTree() {
    // There is no empty tree; the caller closes the window instead.
    #expect(Tree.leaf("a").removing("a") == nil)
}

@Test func removingFromDeepNestingKeepsTheRest() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))
    tree = try #require(tree.splitting("c", with: "d", axis: .horizontal))

    let without = try #require(tree.removing("c"))
    #expect(without.leaves == ["a", "b", "d"])
    #expect(!without.contains("c"))
}

@Test func removingAnAbsentLeafChangesNothing() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    #expect(tree.removing("zzz") == tree)
}

@Test func ratiosAreClampedAwayFromCollapse() throws {
    // A pane at ratio 0 is invisible and unreachable, so the extremes are
    // clamped rather than honoured.
    let tree = try #require(
        Tree.leaf("a").splitting("a", with: "b", axis: .horizontal, ratio: 0)
    )
    guard case .split(let split) = tree else {
        Issue.record("expected a split")
        return
    }
    #expect(split.ratio >= 0.05)

    let wide = try #require(
        Tree.leaf("a").splitting("a", with: "b", axis: .horizontal, ratio: 5)
    )
    guard case .split(let wideSplit) = wide else {
        Issue.record("expected a split")
        return
    }
    #expect(wideSplit.ratio <= 0.95)
}

// MARK: - Layout

@Test func oneLeafFillsTheContainer() {
    let layout = Tree.leaf("a").layout(in: screen)
    #expect(layout.panes.count == 1)
    #expect(layout.frame(of: "a") == screen)
    #expect(layout.dividers.isEmpty)
}

@Test func aHorizontalSplitDividesTheWidth() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    let layout = tree.layout(in: screen, dividerThickness: 2)

    let first = try #require(layout.frame(of: "a"))
    let second = try #require(layout.frame(of: "b"))
    #expect(first.height == screen.height)
    #expect(second.height == screen.height)
    // Both halves plus the divider account for the whole width, with nothing
    // left over -- a spare pixel is a visible seam.
    #expect(first.width + second.width + 2 == screen.width)
    #expect(first.maxX + 2 == second.minX)
}

@Test func aVerticalSplitDividesTheHeight() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .vertical))
    let layout = tree.layout(in: screen, dividerThickness: 2)

    let first = try #require(layout.frame(of: "a"))
    let second = try #require(layout.frame(of: "b"))
    #expect(first.width == screen.width)
    #expect(first.height + second.height + 2 == screen.height)
    #expect(first.maxY + 2 == second.minY)
}

@Test func panesNeverOverlap() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))
    tree = try #require(tree.splitting("a", with: "d", axis: .vertical))

    let panes = tree.layout(in: screen, dividerThickness: 1).panes
    for (index, pane) in panes.enumerated() {
        for other in panes[(index + 1)...] {
            #expect(!pane.frame.intersects(other.frame), "\(pane.leaf) overlaps \(other.leaf)")
        }
    }
}

@Test func frameAreaAddsUpToTheContainer() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))

    let layout = tree.layout(in: screen, dividerThickness: 1)
    let paneArea = layout.panes.reduce(0.0) { $0 + $1.frame.width * $1.frame.height }
    let dividerArea = layout.dividers.reduce(0.0) { $0 + $1.frame.width * $1.frame.height }
    // Dividers overlap where they cross, so allow a little slack; the point
    // is that no space is unaccounted for.
    #expect(paneArea + dividerArea >= screen.width * screen.height - 4)
}

@Test func framesAreWholePixels() throws {
    // A pane whose edge lands mid-pixel shows a seam against its neighbour.
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal, ratio: 0.333))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical, ratio: 0.777))

    for pane in tree.layout(in: CGRect(x: 0, y: 0, width: 801, height: 601)).panes {
        #expect(pane.frame.origin.x == pane.frame.origin.x.rounded())
        #expect(pane.frame.width == pane.frame.width.rounded())
        #expect(pane.frame.height == pane.frame.height.rounded())
    }
}

@Test func aContainerTooSmallStillProducesValidFrames() throws {
    // A window dragged tiny must not produce negative sizes.
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))

    for pane in tree.layout(
        in: CGRect(x: 0, y: 0, width: 2, height: 2),
        dividerThickness: 4
    ).panes {
        // `size`, since `CGRect.width` is the absolute value.
        #expect(pane.frame.size.width >= 0)
        #expect(pane.frame.size.height >= 0)
    }
}

@Test func eachSplitContributesOneDivider() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))

    let layout = tree.layout(in: screen)
    #expect(layout.dividers.count == 2)
    #expect(layout.dividers.contains { $0.axis == .horizontal })
    #expect(layout.dividers.contains { $0.axis == .vertical })
}

// MARK: - Resizing

@Test func resizingMovesTheDivider() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    let wider = tree.resizing(splitAt: 0, to: 0.75)

    let before = try #require(tree.layout(in: screen).frame(of: "a"))
    let after = try #require(wider.layout(in: screen).frame(of: "a"))
    #expect(after.width > before.width)
}

@Test func resizingAddressesOneSplitInANestedTree() throws {
    // The reason dividers carry an index rather than an adjacent pane: a leaf
    // can sit under several splits on the same axis, so "the split that
    // divides this pane horizontally" is ambiguous once the tree nests.
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .horizontal))
    #expect(tree.splitCount == 2)

    let outer = tree.layout(in: screen).frame(of: "a")!
    let inner = tree.layout(in: screen).frame(of: "b")!

    // Resizing the inner split must leave the outer one alone.
    let resized = tree.resizing(splitAt: 1, to: 0.8)
    #expect(resized.layout(in: screen).frame(of: "a")!.width == outer.width)
    #expect(resized.layout(in: screen).frame(of: "b")!.width != inner.width)
}

@Test func everyDividerAddressesADistinctSplit() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))
    tree = try #require(tree.splitting("a", with: "d", axis: .vertical))

    let dividers = tree.layout(in: screen).dividers
    #expect(dividers.count == tree.splitCount)
    #expect(Set(dividers.map(\.splitIndex)).count == dividers.count)
    // And each index is in range, so a drag can never address a split that
    // is not there.
    #expect(dividers.allSatisfy { (0..<tree.splitCount).contains($0.splitIndex) })
}

@Test func aDividersRatioMatchesItsSplit() throws {
    let tree = try #require(
        Tree.leaf("a").splitting("a", with: "b", axis: .horizontal, ratio: 0.3)
    )
    let divider = try #require(tree.layout(in: screen).dividers.first)
    #expect(abs(divider.ratio - 0.3) < 0.001)
    // The divider's bounds are the split's own rect, which is what turns a
    // dragged point back into a ratio.
    #expect(divider.bounds == screen)
}

@Test func resizingAnOutOfRangeSplitChangesNothing() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    #expect(tree.resizing(splitAt: 99, to: 0.9) == tree)
    #expect(tree.resizing(splitAt: -1, to: 0.9) == tree)
}

@Test func resizingClampsAwayFromCollapse() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    let collapsed = tree.resizing(splitAt: 0, to: 0)
    let frame = try #require(collapsed.layout(in: screen).frame(of: "a"))
    #expect(frame.width > 0, "a pane dragged to nothing would be unreachable")
}

// MARK: - Directional focus

@Test func focusMovesToThePaneActuallyThere() throws {
    // Resolved geometrically, not by walking the tree: in a three-pane
    // layout "the pane to the right" is whichever one is on the right, not
    // whichever shares a parent.
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .vertical))
    // a | b
    //   | c

    #expect(tree.neighbor(of: "a", direction: .right, in: screen) == "b")
    #expect(tree.neighbor(of: "b", direction: .left, in: screen) == "a")
    #expect(tree.neighbor(of: "c", direction: .left, in: screen) == "a")
    #expect(tree.neighbor(of: "b", direction: .down, in: screen) == "c")
    #expect(tree.neighbor(of: "c", direction: .up, in: screen) == "b")
}

@Test func focusStopsAtTheEdge() throws {
    let tree = try #require(Tree.leaf("a").splitting("a", with: "b", axis: .horizontal))
    #expect(tree.neighbor(of: "a", direction: .left, in: screen) == nil)
    #expect(tree.neighbor(of: "b", direction: .right, in: screen) == nil)
    #expect(tree.neighbor(of: "a", direction: .up, in: screen) == nil)
}

@Test func focusDoesNotJumpDiagonally() throws {
    // a | b
    // ------
    //   c
    var tree = Tree.leaf("top")
    tree = try #require(tree.splitting("top", with: "c", axis: .vertical))
    tree = try #require(tree.splitting("top", with: "b", axis: .horizontal))
    // "top" is now the left pane of the upper row.

    // Moving right from the left pane must not land on the full-width pane
    // below it, which is neither right nor adjacent.
    #expect(tree.neighbor(of: "top", direction: .right, in: screen) == "b")
}

@Test func cyclingWrapsInReadingOrder() throws {
    var tree = Tree.leaf("a")
    tree = try #require(tree.splitting("a", with: "b", axis: .horizontal))
    tree = try #require(tree.splitting("b", with: "c", axis: .horizontal))

    #expect(tree.leaf(after: "a") == "b")
    #expect(tree.leaf(after: "c") == "a", "cycling should wrap")
    #expect(tree.leaf(before: "a") == "c")
}

@Test func aSingleLeafCyclesToItself() {
    let tree = Tree.leaf("only")
    #expect(tree.leaf(after: "only") == "only")
    #expect(tree.neighbor(of: "only", direction: .right, in: screen) == nil)
}

@Test func aTreeMapsOntoOtherLeavesKeepingItsShape() {
    let tree = SplitTree<Int>.leaf(1)
        .splitting(1, with: 2, axis: .horizontal, ratio: 0.3)!
        .splitting(2, with: 3, axis: .vertical)!
    let mapped = tree.map { "pane \($0)" }
    #expect(mapped.leaves == ["pane 1", "pane 2", "pane 3"])
    guard case .split(let split) = mapped else {
        Issue.record("not a split")
        return
    }
    #expect(split.axis == .horizontal)
    #expect(split.ratio == 0.3)
}

@Test func aTreeOfCodableLeavesRoundTripsThroughJSON() throws {
    let tree = SplitTree<String>.leaf("a")
        .splitting("a", with: "b", axis: .vertical, ratio: 0.7)!
    let data = try JSONEncoder().encode(tree)
    #expect(try JSONDecoder().decode(SplitTree<String>.self, from: data) == tree)
}

// MARK: - Moving

private func beside(_ a: Tree, _ b: Tree, _ ratio: Double = 0.5) -> Tree {
    .split(.init(axis: .horizontal, ratio: ratio, first: a, second: b))
}
private func over(_ a: Tree, _ b: Tree, _ ratio: Double = 0.5) -> Tree {
    .split(.init(axis: .vertical, ratio: ratio, first: a, second: b))
}

@Test func insertingATreeSharesOnePanesRoom() {
    let tree = beside(.leaf("a"), .leaf("b"), 0.3)
    let other = over(.leaf("c"), .leaf("d"), 0.7)
    #expect(tree.inserting(other, beside: "b", toward: .up) == beside(.leaf("a"), over(other, .leaf("b")), 0.3))
    #expect(tree.inserting(other, beside: "a", toward: .right) == beside(beside(.leaf("a"), other), .leaf("b"), 0.3))
    #expect(tree.inserting(other, beside: "z", toward: .up) == nil)
}

@Test func joiningATreePutsItBesideEverything() {
    let tree = over(.leaf("a"), .leaf("b"))
    #expect(tree.joining(.leaf("c"), toward: .left) == beside(.leaf("c"), tree))
    #expect(tree.joining(.leaf("c"), toward: .down) == over(tree, .leaf("c")))
}

@Test func movingAPaneCollapsesTheSplitItLeaves() {
    let tree = beside(.leaf("a"), over(.leaf("b"), .leaf("c")), 0.3)
    #expect(tree.moving("c", beside: "a", toward: .left) == beside(beside(.leaf("c"), .leaf("a")), .leaf("b"), 0.3))
    #expect(tree.moving("a", beside: "a", toward: .left) == nil)
    #expect(tree.moving("z", beside: "a", toward: .left) == nil)
}

@Test func movingAPaneWhereItIsKeepsItsSize() {
    let tree = beside(.leaf("a"), .leaf("b"), 0.3)
    #expect(tree.moving("a", beside: "b", toward: .left) == tree)
    #expect(tree.moving("a", beside: "b", toward: .right) == beside(.leaf("b"), .leaf("a")))
}

@Test func swappingKeepsEverySplit() {
    let tree = beside(.leaf("a"), over(.leaf("b"), .leaf("c"), 0.8), 0.3)
    #expect(tree.swapping("a", "c") == beside(.leaf("c"), over(.leaf("b"), .leaf("a"), 0.8), 0.3))
}

@Test func aDropGoesToTheNearestSideInThePanesOwnProportions() {
    let wide = CGRect(x: 100, y: 50, width: 1000, height: 200)
    typealias Side = Tree.Direction
    #expect(Side(nearest: CGPoint(x: 250, y: 150), in: wide) == .left)
    #expect(Side(nearest: CGPoint(x: 1000, y: 150), in: wide) == .right)
    #expect(Side(nearest: CGPoint(x: 600, y: 70), in: wide) == .up)
    #expect(Side(nearest: CGPoint(x: 600, y: 240), in: wide) == .down)
    for side: Side in [.left, .right, .up, .down] {
        let half = side.half(of: wide)
        #expect(half.union(side.opposite.half(of: wide)) == wide)
        #expect(Side(nearest: CGPoint(x: half.midX, y: half.midY), in: wide) == side)
    }
}
