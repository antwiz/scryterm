import CoreGraphics
import Foundation
import Testing

@testable import TTYRender

/// Renders one character into a coverage mask and returns it as a grid of
/// booleans, indexed `[row][column]` from the top-left. Eyeballing a PNG can
/// tell you a table looks right; this can tell you a stroke is one pixel off.
private func mask(
    _ scalar: Unicode.Scalar,
    width: Int = 16,
    height: Int = 32,
    threshold: UInt8 = 128
) -> [[Bool]] {
    var pixels = [UInt8](repeating: 0, count: width * height)
    var drew = false
    pixels.withUnsafeMutableBytes { buffer in
        guard let base = buffer.baseAddress,
            let context = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            )
        else { return }
        context.setShouldAntialias(false)
        drew = BoxDrawing.draw(scalar, into: context, cellWidth: width, cellHeight: height)
    }
    // Recorded, because an empty mask satisfies every `allSatisfy`.
    guard drew else {
        Issue.record("U+\(String(scalar.value, radix: 16)) was not drawn")
        return Array(repeating: Array(repeating: false, count: width), count: height)
    }

    // A CGBitmapContext's *coordinate system* has its origin bottom-left, but
    // its backing memory is top-down: the first row of bytes is the top of the
    // image. BoxDrawing already converts its top-left geometry when filling, so
    // reading the buffer in order gives rows from the top with no second flip.
    return (0..<height).map { row in
        (0..<width).map { column in
            pixels[row * width + column] >= threshold
        }
    }
}

private func rowsCovered(_ mask: [[Bool]]) -> [Int] {
    mask.indices.filter { mask[$0].contains(true) }
}

private func columnsCovered(_ mask: [[Bool]]) -> [Int] {
    guard let width = mask.first?.count else { return [] }
    return (0..<width).filter { column in mask.contains { $0[column] } }
}

@Test func handlesOnlyTheRangesItDraws() {
    #expect(BoxDrawing.handles("\u{2500}"))  // ─
    #expect(BoxDrawing.handles("\u{253C}"))  // ┼
    #expect(BoxDrawing.handles("\u{2588}"))  // █
    #expect(BoxDrawing.handles("\u{259F}"))  // ▟
    // Double lines and arcs still come from the font.
    #expect(!BoxDrawing.handles("\u{2550}"))  // ═
    #expect(!BoxDrawing.handles("\u{256D}"))  // ╭
    #expect(!BoxDrawing.handles("A"))
}

@Test func horizontalRuleSpansTheFullCellWidth() {
    let light = mask("\u{2500}")
    // A run of these must form an unbroken line, so every column must be
    // covered -- a single uncovered column is a visible seam in a table.
    #expect(columnsCovered(light).count == 16)
    // And it must be a band near the vertical middle, not the whole cell.
    let rows = rowsCovered(light)
    #expect(!rows.isEmpty)
    #expect(rows.allSatisfy { $0 > 8 && $0 < 24 })
}

@Test func verticalRuleSpansTheFullCellHeight() {
    let light = mask("\u{2502}")
    #expect(rowsCovered(light).count == 32)
    let columns = columnsCovered(light)
    #expect(!columns.isEmpty)
    #expect(columns.allSatisfy { $0 > 2 && $0 < 13 })
}

@Test func heavyStrokesAreThickerThanLight() {
    #expect(rowsCovered(mask("\u{2501}")).count > rowsCovered(mask("\u{2500}")).count)
    #expect(columnsCovered(mask("\u{2503}")).count > columnsCovered(mask("\u{2502}")).count)
}

@Test func cornersReachOnlyTheirOwnEdges() {
    // ┌ turns down and right, so it must touch the right and bottom edges and
    // neither the left nor the top. Getting this wrong is what makes a table
    // look like it has stray ticks.
    let corner = mask("\u{250C}")
    let lastRow = corner.count - 1
    let lastColumn = corner[0].count - 1

    #expect(corner[lastRow].contains(true), "should reach the bottom edge")
    #expect(corner.contains { $0[lastColumn] }, "should reach the right edge")
    #expect(!corner[0].contains(true), "should not reach the top edge")
    #expect(!corner.contains { $0[0] }, "should not reach the left edge")
}

@Test func junctionsReachEveryEdgeTheyClaim() {
    // ┼ is all four arms; ├ is everything but left.
    let cross = mask("\u{253C}")
    #expect(cross[0].contains(true))
    #expect(cross[cross.count - 1].contains(true))
    #expect(cross.contains { $0[0] })
    #expect(cross.contains { $0[cross[0].count - 1] })

    let tee = mask("\u{251C}")
    #expect(tee[0].contains(true))
    #expect(tee[tee.count - 1].contains(true))
    #expect(!tee.contains { $0[0] }, "left arm is absent from a right-facing tee")
    #expect(tee.contains { $0[tee[0].count - 1] })
}

@Test func adjacentCellsJoinWithoutASeam() {
    // The real invariant: the rows a horizontal rule covers at its right edge
    // must be the rows the next cell covers at its left edge. Since every cell
    // snaps identically this is exact, and it is what lets tables tile.
    let rule = mask("\u{2500}")
    let tee = mask("\u{252C}")
    let width = rule[0].count

    let ruleRight = rule.indices.filter { rule[$0][width - 1] }
    let teeLeft = tee.indices.filter { tee[$0][0] }
    #expect(ruleRight == teeLeft)
    #expect(!ruleRight.isEmpty)
}

@Test func fullBlockCoversEverything() {
    let block = mask("\u{2588}")
    #expect(block.allSatisfy { $0.allSatisfy { $0 } })
}

@Test func lowerBlocksFillFromTheBottomInEighths() {
    // ▄ is the lower half: the bottom 16 rows of 32 and nothing above.
    let half = mask("\u{2584}")
    #expect(rowsCovered(half) == Array(16..<32))

    // ▁ is one eighth: the bottom 4 rows.
    let eighth = mask("\u{2581}")
    #expect(rowsCovered(eighth) == Array(28..<32))

    // The series must be monotonic, or a bar chart drawn with them steps
    // backwards somewhere.
    let heights = (0x2581...0x2588).map {
        rowsCovered(mask(Unicode.Scalar($0)!)).count
    }
    #expect(heights == heights.sorted())
    #expect(heights.first == 4)
    #expect(heights.last == 32)
}

@Test func leftBlocksFillFromTheLeftInEighths() {
    // ▌ is the left half.
    let half = mask("\u{258C}")
    #expect(columnsCovered(half) == Array(0..<8))
    // ▏ is the leftmost eighth.
    let eighth = mask("\u{258F}")
    #expect(columnsCovered(eighth) == Array(0..<2))
}

@Test func halvesAndEighthsCoverTheirOwnEdges() {
    #expect(rowsCovered(mask("\u{2580}")) == Array(0..<16))  // ▀ upper half
    #expect(columnsCovered(mask("\u{2590}")) == Array(8..<16))  // ▐ right half
    #expect(rowsCovered(mask("\u{2594}")) == Array(0..<4))  // ▔ upper eighth
    #expect(columnsCovered(mask("\u{2595}")) == Array(14..<16))  // ▕ right eighth
}

@Test func quadrantsLandInTheirOwnCorners() {
    // ▘ upper left
    let upperLeft = mask("\u{2598}")
    #expect(rowsCovered(upperLeft) == Array(0..<16))
    #expect(columnsCovered(upperLeft) == Array(0..<8))

    // ▗ lower right
    let lowerRight = mask("\u{2597}")
    #expect(rowsCovered(lowerRight) == Array(16..<32))
    #expect(columnsCovered(lowerRight) == Array(8..<16))

    // ▚ is upper-left plus lower-right, so the other two stay clear.
    let diagonal = mask("\u{259A}")
    #expect(diagonal[0][0])
    #expect(diagonal[31][15])
    #expect(!diagonal[0][15])
    #expect(!diagonal[31][0])
}

@Test func shadesAreUniformAndOrdered() {
    // Uniform coverage rather than a dither: a dither pattern at cell scale
    // aliases against the pixel grid. Thresholding at their own levels, each
    // shade covers the whole cell.
    #expect(mask("\u{2591}", threshold: 60).allSatisfy { $0.allSatisfy { $0 } })
    #expect(mask("\u{2592}", threshold: 120).allSatisfy { $0.allSatisfy { $0 } })
    #expect(mask("\u{2593}", threshold: 180).allSatisfy { $0.allSatisfy { $0 } })
    // And they are ordered light to dark.
    #expect(!mask("\u{2591}", threshold: 100)[0][0])
    #expect(mask("\u{2593}", threshold: 100)[0][0])
}

@Test func strokesTileAtAnyCellSize() {
    // Whatever the cell size, a rule still spans the full width and a corner
    // still reaches exactly two edges. Cell sizes vary with font and scale,
    // so this cannot hold only at the size we happened to develop against.
    for (width, height) in [(6, 10), (7, 15), (9, 19), (16, 31), (40, 80)] {
        let rule = mask("\u{2500}", width: width, height: height)
        #expect(columnsCovered(rule).count == width, "rule broken at \(width)x\(height)")

        let corner = mask("\u{2518}", width: width, height: height)  // ┘ up+left
        #expect(corner[0].contains(true), "┘ lost its top arm at \(width)x\(height)")
        #expect(corner.contains { $0[0] }, "┘ lost its left arm at \(width)x\(height)")
        #expect(!corner[height - 1].contains(true), "┘ grew a bottom arm at \(width)x\(height)")
    }
}

// MARK: - Powerline

private let powerlineSizes = [(6, 10), (7, 15), (9, 19), (16, 31), (40, 80)]

@Test func powerlineSeparatorsAreDrawnNotTakenFromAFont() {
    for value in UInt32(0xE0B0)...0xE0BF {
        #expect(BoxDrawing.handles(Unicode.Scalar(value)!), "U+\(String(value, radix: 16))")
    }
    // Neighbours in the same block are icons, which a font draws better.
    #expect(!BoxDrawing.handles("\u{E0A0}"))  // branch
    #expect(!BoxDrawing.handles("\u{E0C0}"))
}

@Test func solidSeparatorsFillTheEdgeTheyContinue() {
    // ▶ continues the segment on its left into a point on its right, so its
    // whole left column must be ink or a seam shows between the two. The
    // first and last rows are where the slanted edges start, and only
    // partly covered at any size.
    for (width, height) in powerlineSizes {
        let size = "\(width)x\(height)"
        let right = mask("\u{E0B0}", width: width, height: height)
        #expect((1..<height - 1).allSatisfy { right[$0][0] }, "▶ left edge broken at \(size)")
        #expect(!right[0][width - 1] && !right[height - 1][width - 1], "▶ corners at \(size)")
        // A tip is a point, so the pixel it lands in is only partly inked;
        // what matters is that some ink reaches the far edge, leaving no gap
        // before the next segment.
        let rightTip = mask("\u{E0B0}", width: width, height: height, threshold: 8)
        #expect(
            rightTip[height / 2][width - 1] || rightTip[height / 2 - 1][width - 1],
            "▶ tip short of the edge at \(size)")

        let left = mask("\u{E0B2}", width: width, height: height)
        #expect((1..<height - 1).allSatisfy { left[$0][width - 1] }, "◀ right edge at \(size)")
        #expect(!left[0][0] && !left[height - 1][0], "◀ corners at \(size)")
        let leftTip = mask("\u{E0B2}", width: width, height: height, threshold: 8)
        #expect(leftTip[height / 2][0] || leftTip[height / 2 - 1][0], "◀ tip at \(size)")
    }
}

@Test func roundedCapsFillTheirFlatEdge() {
    for (width, height) in powerlineSizes {
        let size = "\(width)x\(height)"
        let right = mask("\u{E0B4}", width: width, height: height)
        #expect((1..<height - 1).allSatisfy { right[$0][0] }, "right cap at \(size)")
        #expect(!right[0][width - 1] && !right[height - 1][width - 1], "right cap corners at \(size)")

        let left = mask("\u{E0B6}", width: width, height: height)
        #expect((1..<height - 1).allSatisfy { left[$0][width - 1] }, "left cap at \(size)")
        #expect(!left[0][0] && !left[height - 1][0], "left cap corners at \(size)")
    }
}

@Test func thinSeparatorsAreOutlinesThatReachTheirTip() {
    for (width, height) in powerlineSizes {
        let size = "\(width)x\(height)"
        let right = mask("\u{E0B1}", width: width, height: height, threshold: 64)
        #expect(!right[height / 2][0], "\u{E0B1} is an outline, not a fill, at \(size)")
        #expect(
            right[height / 2][width - 1] || right[height / 2 - 1][width - 1],
            "\u{E0B1} tip at \(size)")
        #expect(right[1][0] || right[1][1], "\u{E0B1} upper arm reaches the corner at \(size)")
        #expect(right[height - 2][0] || right[height - 2][1], "\u{E0B1} lower arm at \(size)")

        let left = mask("\u{E0B3}", width: width, height: height, threshold: 64)
        #expect(!left[height / 2][width - 1], "\u{E0B3} outline at \(size)")
        #expect(left[height / 2][0] || left[height / 2 - 1][0], "\u{E0B3} tip at \(size)")
    }
}

@Test func diagonalTrianglesFillTheirOwnHalf() {
    // Named by the corner holding the right angle, which is fully inked; the
    // corner opposite it is empty.
    for (width, height) in powerlineSizes {
        let size = "\(width)x\(height)"
        let lowerLeft = mask("\u{E0B8}", width: width, height: height)
        #expect(lowerLeft[height - 1][0] && !lowerLeft[0][width - 1], "◣ at \(size)")
        let lowerRight = mask("\u{E0BA}", width: width, height: height)
        #expect(lowerRight[height - 1][width - 1] && !lowerRight[0][0], "◢ at \(size)")
        let upperLeft = mask("\u{E0BC}", width: width, height: height)
        #expect(upperLeft[0][0] && !upperLeft[height - 1][width - 1], "◤ at \(size)")
        let upperRight = mask("\u{E0BE}", width: width, height: height)
        #expect(upperRight[0][width - 1] && !upperRight[height - 1][0], "◥ at \(size)")
    }
}

@Test func diagonalSeparatorsRunCornerToCorner() {
    for (width, height) in powerlineSizes {
        let size = "\(width)x\(height)"
        // Upper-left to lower-right.
        let back = mask("\u{E0B9}", width: width, height: height, threshold: 64)
        #expect(back[0][0] && back[height - 1][width - 1], "╲ ends at \(size)")
        #expect(!back[0][width - 1] && !back[height - 1][0], "╲ other corners at \(size)")
        // Upper-right to lower-left.
        let forward = mask("\u{E0BB}", width: width, height: height, threshold: 64)
        #expect(forward[0][width - 1] && forward[height - 1][0], "╱ ends at \(size)")
        #expect(!forward[0][0] && !forward[height - 1][width - 1], "╱ other corners at \(size)")
    }
}
