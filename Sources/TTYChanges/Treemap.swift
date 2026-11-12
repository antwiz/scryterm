import CoreGraphics
import Foundation

/// Lays changed files out as nested rectangles: one per folder, holding
/// one per file, each sized by how much it changed.
///
/// Squarified (Bruls, Huizing and van Wijk): rows are filled while adding
/// a rectangle makes the row's worst aspect ratio better, so tiles come
/// out near square, which is what makes their areas comparable by eye. A
/// strip of slivers is the slice-and-dice layout's failure.
public enum Treemap {
    public struct Tile: Equatable, Sendable {
        public var path: String
        public var rect: CGRect
    }

    public struct Group: Equatable, Sendable {
        /// The folder, relative to the root; empty at the root.
        public var directory: String
        public var rect: CGRect
    }

    /// How a file's change becomes area. Proportional to the square root of
    /// the lines, not the lines: a two-thousand-line new file beside a
    /// three-line fix would leave the fix a hairline, and the fix is often
    /// the change that matters.
    public static func area(of file: FileChange) -> Double { Double(file.weight).squareRoot() }

    public static func layout(
        _ files: [FileChange], in bounds: CGRect, groupInset: CGFloat = 2, gap: CGFloat = 1,
        labelHeight: CGFloat = 0
    ) -> (groups: [Group], tiles: [Tile]) {
        guard !files.isEmpty, bounds.width > 0, bounds.height > 0 else { return ([], []) }
        var byDirectory: [String: [FileChange]] = [:]
        for file in files { byDirectory[file.directory, default: []].append(file) }
        let directories = byDirectory.keys.sorted()
        let weights = directories.map { byDirectory[$0]!.reduce(0) { $0 + area(of: $1) } }
        let groupRects = squarify(weights, in: bounds)

        var groups: [Group] = []
        var tiles: [Tile] = []
        for (directory, rect) in zip(directories, groupRects) {
            groups.append(Group(directory: directory, rect: rect))
            let members = byDirectory[directory]!.sorted { $0.path < $1.path }
            var inner = rect.insetBy(dx: min(groupInset, rect.width / 4), dy: min(groupInset, rect.height / 4))
            // Room for the folder's name, where the folder is big enough to
            // spare it; a small one is named by its tooltip instead.
            if labelHeight > 0, inner.height > labelHeight * 2.5, inner.width > 48 {
                inner = CGRect(
                    x: inner.minX, y: inner.minY + labelHeight,
                    width: inner.width, height: inner.height - labelHeight)
            }
            for (file, tile) in zip(members, squarify(members.map(area(of:)), in: inner)) {
                let inset = tile.insetBy(dx: min(gap / 2, tile.width / 4), dy: min(gap / 2, tile.height / 4))
                tiles.append(Tile(path: file.path, rect: inset))
            }
        }
        return (groups, tiles)
    }

    /// Rectangles for `weights`, in the same order, filling `bounds`.
    public static func squarify(_ weights: [Double], in bounds: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.zero, count: weights.count)
        let total = weights.reduce(0) { $0 + max($1, 0) }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return result }
        let scale = Double(bounds.width * bounds.height) / total
        // Largest first: the greedy rows only come out square that way.
        let order = weights.indices.sorted { weights[$0] != weights[$1] ? weights[$0] > weights[$1] : $0 < $1 }
        var areas = order.map { max(weights[$0], 0) * scale }
        var indices = order
        var free = bounds

        func worst(_ row: ArraySlice<Double>, side: Double) -> Double {
            let sum = row.reduce(0, +)
            guard sum > 0, let largest = row.max(), let smallest = row.min(), smallest > 0 else { return .infinity }
            let s2 = sum * sum
            let side2 = side * side
            return max(side2 * largest / s2, s2 / (side2 * smallest))
        }

        while !areas.isEmpty {
            let side = Double(min(free.width, free.height))
            var count = 1
            while count < areas.count,
                worst(areas[0..<(count + 1)], side: side) <= worst(areas[0..<count], side: side)
            {
                count += 1
            }
            let row = areas[0..<count]
            let sum = row.reduce(0, +)
            if free.width >= free.height {
                // A column down the left edge.
                let width = free.height > 0 ? CGFloat(sum / Double(free.height)) : 0
                var y = free.minY
                for (offset, area) in row.enumerated() {
                    let height = width > 0 ? CGFloat(area) / width : 0
                    result[indices[offset]] = CGRect(x: free.minX, y: y, width: width, height: height)
                    y += height
                }
                free = CGRect(
                    x: free.minX + width, y: free.minY, width: max(0, free.width - width), height: free.height)
            } else {
                // A row across the top.
                let height = free.width > 0 ? CGFloat(sum / Double(free.width)) : 0
                var x = free.minX
                for (offset, area) in row.enumerated() {
                    let width = height > 0 ? CGFloat(area) / height : 0
                    result[indices[offset]] = CGRect(x: x, y: free.minY, width: width, height: height)
                    x += width
                }
                free = CGRect(
                    x: free.minX, y: free.minY + height, width: free.width, height: max(0, free.height - height))
            }
            areas.removeFirst(count)
            indices.removeFirst(count)
        }
        return result
    }
}
