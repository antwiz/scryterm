import Metal
import TTYVT
import Testing

@testable import TTYRender

// One screen can hold more distinct glyphs than an atlas does. Starting the
// atlas again does not help then, and a frame that cannot be built leaves
// the pane showing its last one for good.

private let emoji: [String] = (0x1F300...0x1FAFF).compactMap(Unicode.Scalar.init)
    .filter(\.properties.isEmojiPresentation).map { String($0) }

private func renderer(pointSize: Double) throws -> TerminalRenderer? {
    guard let device = MTLCreateSystemDefaultDevice() else { return nil }
    let fonts = FontStack(families: ["Menlo"], pointSize: pointSize, scale: 2)
    return try TerminalRenderer(resources: RenderResources(device: device, glyphs: fonts), options: .init())
}

@Test func aScreenOfMoreEmojiThanTheAtlasHoldsIsDrawn() throws {
    guard let renderer = try renderer(pointSize: 24) else { return }
    let terminal = try Terminal(columns: 100, rows: 30)
    let state = try RenderState()
    let shown = 900
    try #require(emoji.count > shown)
    terminal.write(emoji.prefix(shown).joined())
    try state.update(from: terminal)
    let before = renderer.atlas.colorSize
    try renderer.prepareFrame(state)
    #expect(renderer.atlas.colorSize > before)
    #expect(renderer.atlas.count >= shown, "each has a place of its own")

    // Drawn from the grown atlas, the picture is what a fresh one gives.
    let again = try #require(try freshPicture(of: terminal, pointSize: 24))
    #expect(try renderer.renderImage(state).dataProvider?.data == again)
}

/// The same screen from a renderer of its own.
private func freshPicture(of terminal: Terminal, pointSize: Double) throws -> CFData? {
    guard let other = try renderer(pointSize: pointSize) else { return nil }
    let state = try RenderState()
    try state.update(from: terminal)
    return try other.renderImage(state).dataProvider?.data
}

@Test func anAtlasAsLargeAsItGetsSaysSo() throws {
    guard let renderer = try renderer(pointSize: 13) else { return }
    let atlas = renderer.atlas
    var generation = atlas.generation
    while atlas.grow(.color) {
        #expect(atlas.generation > generation, "places kept from before are void")
        generation = atlas.generation
    }
    #expect(atlas.colorSize == GlyphAtlas.largestSize)
    #expect(atlas.colorTexture.width == atlas.colorSize)
    #expect(atlas.grayscaleSize == atlas.grayscaleTexture.width)
}
