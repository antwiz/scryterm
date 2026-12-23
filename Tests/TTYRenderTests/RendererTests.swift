import CoreText
import Metal
import TTYVT
import Testing
import simd

@testable import TTYRender

// MARK: - Font metrics

@Test func fontStackResolvesAndProducesUsableMetrics() {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    #expect(fonts.familyName == "Menlo")

    let metrics = fonts.metrics
    #expect(metrics.cellWidth > 0)
    #expect(metrics.cellHeight > metrics.cellWidth, "a monospace cell is taller than it is wide")
    #expect(metrics.baseline > 0)
    #expect(metrics.baseline < metrics.cellHeight, "the baseline sits inside the cell")
    // Decorations have to stay inside the cell or they bleed into the row below.
    #expect(metrics.underlinePosition + metrics.underlineThickness <= metrics.cellHeight)
    #expect(metrics.strikethroughPosition < metrics.baseline)
}

@Test func metricsScaleWithPointSizeAndScaleFactor() {
    let small = FontStack(families: ["Menlo"], pointSize: 10, scale: 1)
    let large = FontStack(families: ["Menlo"], pointSize: 20, scale: 1)
    #expect(large.metrics.cellWidth > small.metrics.cellWidth)
    #expect(large.metrics.cellHeight > small.metrics.cellHeight)

    // A 2x surface gets twice the pixels, not a scaled-up bitmap.
    let retina = FontStack(families: ["Menlo"], pointSize: 10, scale: 2)
    #expect(retina.metrics.cellHeight >= small.metrics.cellHeight * 2 - 1)
}

@Test func missingFamilyFallsBackRatherThanFailing() {
    // CoreText substitutes silently, so resolution checks the result actually
    // claims the requested family. A bogus name must still yield a usable font.
    let fonts = FontStack(families: ["No Such Font 12345"], pointSize: 13, scale: 1)
    #expect(fonts.metrics.cellWidth > 0)
    #expect(fonts.metrics.cellHeight > 0)
}

@Test func boldNeverOverflowsTheCellRegularFits() {
    // Cell width is the widest advance across all four faces; if it were
    // measured on regular alone, bold text could spill into the next column.
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    for (bold, italic) in [(false, false), (true, false), (false, true), (true, true)] {
        let font = fonts.font(for: FontStack.Face(bold: bold, italic: italic))
        for character in "MW@m0" {
            var units = Array(String(character).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            #expect(CTFontGetGlyphsForCharacters(font, &units, &glyphs, units.count))
            let advance = CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, glyphs.count)
            #expect(advance > 0 && advance <= Double(fonts.metrics.cellWidth) + 0.5, "\(character) bold \(bold)")
        }
    }
}

// MARK: - Contrast

@Test func contrastRatioMatchesKnownValues() {
    let black = SIMD4<UInt8>(0, 0, 0, 255)
    let white = SIMD4<UInt8>(255, 255, 255, 255)
    // The WCAG extremes are exactly 21:1.
    #expect(abs(TerminalRenderer.contrast(black, white) - 21.0) < 0.01)
    #expect(abs(TerminalRenderer.contrast(black, black) - 1.0) < 0.01)
}

@Test func minimumContrastRescuesUnreadableText() {
    // The case this exists for: a program picks dark grey on a dark
    // background, which is legal and unreadable.
    let background = SIMD4<UInt8>(0, 0, 0, 255)
    let foreground = SIMD4<UInt8>(40, 40, 44, 255)
    #expect(TerminalRenderer.contrast(foreground, background) < 2)

    let fixed = TerminalRenderer.enforceContrast(foreground, on: background, ratio: 4.5)
    #expect(TerminalRenderer.contrast(fixed, background) >= 4.5)
    // Brightened, since the background is dark.
    #expect(fixed.x > foreground.x)
}

@Test func minimumContrastDarkensAgainstLightBackgrounds() {
    let background = SIMD4<UInt8>(255, 255, 255, 255)
    let foreground = SIMD4<UInt8>(230, 230, 230, 255)
    let fixed = TerminalRenderer.enforceContrast(foreground, on: background, ratio: 4.5)
    #expect(TerminalRenderer.contrast(fixed, background) >= 4.5)
    #expect(fixed.x < foreground.x)
}

@Test func minimumContrastLeavesReadableTextAlone() {
    // Adjusting colors that already pass would distort every theme.
    let background = SIMD4<UInt8>(0, 0, 0, 255)
    let foreground = SIMD4<UInt8>(200, 200, 210, 255)
    let fixed = TerminalRenderer.enforceContrast(foreground, on: background, ratio: 4.5)
    #expect(fixed == foreground)
}

@Test func minimumContrastPreservesAlpha() {
    let fixed = TerminalRenderer.enforceContrast(
        SIMD4<UInt8>(40, 40, 44, 200), on: SIMD4<UInt8>(0, 0, 0, 255), ratio: 7
    )
    #expect(fixed.w == 200)
}

// MARK: - GPU layout

@Test func gpuStructsMatchTheShaderLayout() throws {
    // Swift and Metal agree on these only by construction. A mismatch is not a
    // compile error -- it is a frame of garbage -- so pin the sizes.
    #expect(MemoryLayout<CellVertex>.size == 36)
    #expect(MemoryLayout<CellVertex>.stride == 36)
    #expect(MemoryLayout<CellBackground>.size == 16)
    #expect(MemoryLayout<CellBackground>.stride == 16)
    #expect(MemoryLayout<Uniforms>.size == 64)
    #expect(MemoryLayout<Uniforms>.stride == 64)
}

@Test func cellVertexCarriesEffects() {
    // The whole reason this renderer exists: room in each cell's vertex for
    // content-derived state, and this asserts the room is actually used.
    #expect(MemoryLayout<CellVertex>.size > 32)

    var effects = CellEffects()
    effects.role = .prompt
    effects.emphasis = 200
    effects.age = 0.25
    effects.depth = 0.5

    let vertex = CellVertex(
        gridPosition: SIMD2(3, 4),
        color: SIMD4(1, 2, 3, 255),
        effects: effects
    )
    #expect(vertex.attributes.z == CellEffects.Role.prompt.rawValue)
    #expect(vertex.attributes.w == 200)
    #expect(vertex.age == 0.25)
    #expect(vertex.depth == 0.5)
}

// MARK: - Atlas

@Test func atlasCachesAndReportsPlacements() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    let key = GlyphKey(text: "A", face: .regular)
    let first = try #require(try atlas.placement(for: key))
    #expect(first.kind == .grayscale)
    #expect(first.width > 0 && first.height > 0)
    #expect(atlas.count == 1)

    // A second request is a cache hit, not a second rasterization.
    let second = try #require(try atlas.placement(for: key))
    #expect(second == first)
    #expect(atlas.count == 1)

    // Different faces are different glyphs.
    _ = try atlas.placement(for: GlyphKey(text: "A", face: FontStack.Face(bold: true)))
    #expect(atlas.count == 2)
}

@Test func blankCellsProduceNoGlyph() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    // A space has no ink. Caching that fact matters: a mostly-empty screen
    // would otherwise attempt a rasterization per blank cell per frame.
    #expect(try atlas.placement(for: GlyphKey(text: " ", face: .regular)) == nil)
    #expect(try atlas.placement(for: GlyphKey(text: " ", face: .regular)) == nil)
    #expect(atlas.count == 0)
}

@Test func atlasPacksDistinctGlyphsWithoutOverlap() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    var boxes: [GlyphPlacement] = []
    for scalar in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" {
        if let placement = try atlas.placement(for: GlyphKey(text: String(scalar), face: .regular)) {
            boxes.append(placement)
        }
    }
    #expect(boxes.count > 50)

    for (index, a) in boxes.enumerated() {
        for b in boxes[(index + 1)...] {
            let disjoint =
                Int(a.atlasX) + Int(a.width) <= Int(b.atlasX)
                || Int(b.atlasX) + Int(b.width) <= Int(a.atlasX)
                || Int(a.atlasY) + Int(a.height) <= Int(b.atlasY)
                || Int(b.atlasY) + Int(b.height) <= Int(a.atlasY)
            #expect(disjoint, "glyphs overlap in the atlas")
        }
    }
}

@Test func emojiGoToTheColorAtlas() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    // Menlo has no emoji, so this only lands in the color atlas if the
    // *substituted* font is inspected rather than the requested one.
    let placement = try #require(try atlas.placement(for: GlyphKey(text: "🔥", face: .regular)))
    #expect(placement.kind == .color)

    let letter = try #require(try atlas.placement(for: GlyphKey(text: "A", face: .regular)))
    #expect(letter.kind == .grayscale)
}

@Test func boxDrawingGlyphsFillExactlyOneCell() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    // Procedural glyphs are cell-sized by construction; that is what makes
    // them tile. A font-sourced glyph would be whatever the font decided.
    let placement = try #require(try atlas.placement(for: GlyphKey(text: "\u{2500}", face: .regular)))
    #expect(Int(placement.width) == fonts.metrics.cellWidth)
    #expect(Int(placement.height) == fonts.metrics.cellHeight)
    #expect(placement.bearingX == 0)
    #expect(Int(placement.bearingY) == -fonts.metrics.baseline)
}

@Test func resetDropsEverything() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let atlas = try GlyphAtlas(provider: fonts, device: device)

    _ = try atlas.placement(for: GlyphKey(text: "A", face: .regular))
    #expect(atlas.count == 1)
    atlas.reset()
    #expect(atlas.count == 0)
    // And it still works afterwards, since the renderer resets to recover
    // from a full atlas mid-frame.
    #expect(try atlas.placement(for: GlyphKey(text: "A", face: .regular)) != nil)
}

// MARK: - Renderer geometry

@Test func gridAndSurfaceSizesRoundTrip() throws {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let renderer = try TerminalRenderer(glyphs: fonts)

    let surface = renderer.surfaceSize(columns: 80, rows: 24)
    let grid = renderer.gridSize(width: surface.width, height: surface.height)
    #expect(grid.columns == 80)
    #expect(grid.rows == 24)
}

@Test func gridSizeNeverCollapsesToZero() throws {
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let renderer = try TerminalRenderer(glyphs: fonts)

    // A window dragged smaller than one cell still has to produce a legal
    // terminal size; a zero-column terminal is a crash waiting to happen.
    let grid = renderer.gridSize(width: 1, height: 1)
    #expect(grid.columns >= 1)
    #expect(grid.rows >= 1)
}
