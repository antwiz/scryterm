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
    guard drew else { return [] }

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
    #expect(BoxDrawing.handles("\u{2500}"))   // ─
    #expect(BoxDrawing.handles("\u{253C}"))   // ┼
    #expect(BoxDrawing.handles("\u{2588}"))   // █
    #expect(BoxDrawing.handles("\u{259F}"))   // ▟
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
    #expect(rowsCovered(mask("\u{2580}")) == Array(0..<16))   // ▀ upper half
    #expect(columnsCovered(mask("\u{2590}")) == Array(8..<16)) // ▐ right half
    #expect(rowsCovered(mask("\u{2594}")) == Array(0..<4))     // ▔ upper eighth
    #expect(columnsCovered(mask("\u{2595}")) == Array(14..<16)) // ▕ right eighth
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
    #expect(mask("\u{2591}", threshold: 100).isEmpty
        || !mask("\u{2591}", threshold: 100)[0][0])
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
