import Metal
import Testing

@testable import TTYRender

// Frames are committed and not waited for, so what one draws from has to stay
// as it was until the GPU is done, whatever is drawn meanwhile.

/// Draws `first`, then runs `then` before the GPU has started on it, and
/// returns what `first` came out as. The queue is held on an event, which is
/// what a busy GPU does by chance.
private func pixels(
    of first: TTYVTTerminalStub, by renderer: TerminalRenderer, then: () throws -> Void
) throws -> [UInt8] {
    let size = renderer.surfaceSize(columns: first.state.columns, rows: first.state.rows)
    let target = try texture(renderer, size)
    let event = try #require(renderer.device.makeSharedEvent())
    let gate = try #require(renderer.resources.commandQueue.makeCommandBuffer())
    gate.encodeWaitForEvent(event, value: 1)
    gate.commit()

    do {
        // Opened however this ends, or the queue would wait for good.
        defer { event.signaledValue = 1 }
        try renderer.draw(first.state, into: target)
        try then()
    }
    let last = try #require(renderer.resources.commandQueue.makeCommandBuffer())
    last.commit()
    last.waitUntilCompleted()

    var bytes = [UInt8](repeating: 0, count: size.width * size.height * 4)
    target.getBytes(
        &bytes, bytesPerRow: size.width * 4, from: MTLRegionMake2D(0, 0, size.width, size.height), mipmapLevel: 0)
    return bytes
}

private func texture(_ renderer: TerminalRenderer, _ size: (width: Int, height: Int)) throws -> MTLTexture {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: size.width, height: size.height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    return try #require(renderer.device.makeTexture(descriptor: descriptor))
}

private func makeRenderer() throws -> TerminalRenderer {
    try TerminalRenderer(glyphs: FontStack(families: ["Menlo"], pointSize: 13, scale: 2))
}

@Test func aFrameIsNotChangedByTheOneDrawnAfterIt() throws {
    guard MTLCreateSystemDefaultDevice() != nil else { return }
    let first = try TTYVTTerminalStub(content: "the first frame")
    let second = try TTYVTTerminalStub(content: "\u{1b}[41mSOMETHING ELSE")
    let renderer = try makeRenderer()
    let alone = try pixels(of: first, by: renderer) {}
    let followed = try pixels(of: first, by: renderer) {
        let size = renderer.surfaceSize(columns: second.state.columns, rows: second.state.rows)
        try renderer.draw(second.state, into: texture(renderer, size))
    }
    #expect(Set(alone).count > 2, "something was drawn")
    #expect(followed == alone)
}

@Test func aFrameKeepsItsGlyphsWhenTheAtlasStartsAgain() throws {
    guard MTLCreateSystemDefaultDevice() != nil else { return }
    let first = try TTYVTTerminalStub(content: "the first frame")
    let second = try TTYVTTerminalStub(content: "QUITE OTHER 123")
    let renderer = try makeRenderer()
    let alone = try pixels(of: first, by: renderer) {}
    let followed = try pixels(of: first, by: renderer) {
        renderer.atlas.reset()
        try renderer.prepareFrame(second.state)
    }
    #expect(followed == alone)
}

@Test func buffersAreReusedOnceTheirFrameIsDone() {
    let pool = FrameBufferPool()
    let first = pool.take()
    let second = pool.take()
    #expect(first !== second, "both are in use")
    pool.giveBack(first)
    #expect(pool.take() === first)
    // A burst of frames does not leave its buffers behind.
    let burst = (0..<5).map { _ in pool.take() }
    burst.forEach(pool.giveBack)
    let kept = (0..<5).map { _ in pool.take() }.filter { buffers in burst.contains { $0 === buffers } }
    #expect(kept.count == FrameBufferPool.idleLimit)
}
