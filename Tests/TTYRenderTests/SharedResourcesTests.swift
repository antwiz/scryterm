import Metal
import TTYVT
import Testing

@testable import TTYRender

// Panes drawing the same glyphs share one atlas and one set of pipelines.
// What matters is that sharing is invisible: each renderer draws exactly what
// it would have drawn alone.

@Test func renderersBuiltFromOneSetOfResourcesShareTheAtlas() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let resources = try RenderResources(device: device, glyphs: fonts)

    let first = try TerminalRenderer(resources: resources)
    let second = try TerminalRenderer(resources: resources)
    #expect(first.atlas === second.atlas)

    // A glyph one pane rasterized is a cache hit for the other.
    let terminal = try TTYVTTerminalStub(content: "shared glyphs")
    try first.prepareFrame(terminal.state)
    let resident = first.atlas.count
    #expect(resident > 0)
    try second.prepareFrame(terminal.state)
    #expect(second.atlas.count == resident)
}

@Test func sharingDoesNotChangeWhatAFrameLooksLike() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let terminal = try TTYVTTerminalStub(content: "same pixels either way")

    let alone = try TerminalRenderer(device: device, glyphs: fonts)
    let resources = try RenderResources(device: device, glyphs: fonts)
    // Warm the shared atlas from a different screen first, so the shared
    // renderer's glyphs land at different atlas positions than the lone one's.
    let other = try TTYVTTerminalStub(content: "QXZ unrelated 123")
    try TerminalRenderer(resources: resources).prepareFrame(other.state)
    let shared = try TerminalRenderer(resources: resources)

    let a = try alone.renderImage(terminal.state)
    let b = try shared.renderImage(terminal.state)
    #expect(a.width == b.width && a.height == b.height)
    #expect(a.dataProvider?.data != nil)
    #expect(a.dataProvider?.data == b.dataProvider?.data)
}

@Test func aRendererRecoversWhenAnotherEvictsItsGlyphs() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    let resources = try RenderResources(device: device, glyphs: fonts)
    let terminal = try TTYVTTerminalStub(content: "before and after")

    let first = try TerminalRenderer(resources: resources)
    let second = try TerminalRenderer(resources: resources)
    let expected = try first.renderImage(terminal.state)

    // What another pane does when the shared atlas fills mid-frame.
    try second.prepareFrame(terminal.state)
    resources.atlas.reset()

    // The next frame rebuilds its instances, so nothing stale is drawn.
    let after = try first.renderImage(terminal.state)
    #expect(after.dataProvider?.data == expected.dataProvider?.data)
}
