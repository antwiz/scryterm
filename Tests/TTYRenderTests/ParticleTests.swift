import GhosttyVt
import Metal
import Testing
import TTYVT
@testable import TTYRender

// Particles are bursts: a trigger spawns them, the shader moves them from
// their spawn values and the frame's time, and they die on schedule. Nothing
// here may make the frame loop run when no particle is alive.

private let red = SIMD4<UInt8>(255, 0, 0, 255)

/// Big, still, red squares, so a frame shows exactly where they were born.
private func still(_ count: Int = 1, lifetime: Float = 1) -> TerminalRenderer.Options.ParticleEmitter {
    var emitter = TerminalRenderer.Options.ParticleEmitter()
    emitter.count = count
    emitter.colors = [red]
    emitter.size = 0.8
    emitter.lifetime = lifetime
    emitter.speed = 0
    emitter.variation = 0
    return emitter
}

private func makeRenderer(
    _ configure: (inout TerminalRenderer.Options) -> Void = { _ in }
) throws -> (TerminalRenderer, FontStack)? {
    guard MTLCreateSystemDefaultDevice() != nil else { return nil }
    var options = TerminalRenderer.Options()
    options.padding = 0
    configure(&options)
    let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
    return (try TerminalRenderer(glyphs: fonts, options: options), fonts)
}

private func blankState(columns: Int = 20, rows: Int = 5) throws -> RenderState {
    let terminal = try Terminal(columns: columns, rows: rows)
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 0, g: 0, b: 0),
        foreground: GhosttyColorRgb(r: 200, g: 200, b: 200),
        cursor: nil, palette: []
    )
    terminal.write("\u{1b}[?25l")
    let state = try RenderState()
    try state.update(from: terminal)
    return state
}

private func redPixels(_ frame: Frame) -> Int {
    stride(from: 0, to: frame.pixels.count, by: 4).filter {
        frame.pixels[$0] > 200 && frame.pixels[$0 + 1] < 60 && frame.pixels[$0 + 2] < 60
    }.count
}

@Test func particleVerticesMatchTheShaderLayout() {
    #expect(MemoryLayout<ParticleVertex>.stride == 40)
}

@Test func withNoEmitterABurstSpawnsNothing() throws {
    guard let (renderer, _) = try makeRenderer() else { return }
    #expect(!renderer.emitParticles(.typing, atCell: (2, 2)))
    #expect(renderer.liveParticles == 0)
    #expect(!renderer.particlesAnimating)
}

@Test func aBurstSpawnsItsCountAndAnimatesUntilItDies() throws {
    guard let (renderer, _) = try makeRenderer({ $0.particles[.typing] = still(6, lifetime: 0.5) })
    else { return }
    var now = 10.0
    renderer.clock = { now }
    #expect(renderer.emitParticles(.typing, atCell: (2, 2)))
    #expect(renderer.liveParticles == 6)
    #expect(renderer.particlesAnimating)
    now = 10.6
    #expect(!renderer.particlesAnimating, "past its lifetime the loop may rest")
}

@Test func particlesAreDrawnWhereTheyWereBorn() throws {
    guard let (renderer, fonts) = try makeRenderer({ $0.particles[.bell] = still() })
    else { return }
    var now = 0.0
    renderer.clock = { now }
    let state = try blankState()
    renderer.emitParticles(.bell, atCell: (3, 1))

    let frame = Frame(try renderer.renderImage(state), metrics: fonts.metrics)
    #expect(frame.background(column: 3, row: 1) == SIMD3(255, 0, 0))
    #expect(frame.background(column: 10, row: 3) == SIMD3(0, 0, 0))

    // Dead particles are pruned and drawn nowhere.
    now = 5
    let later = Frame(try renderer.renderImage(state), metrics: fonts.metrics)
    #expect(redPixels(later) == 0)
    #expect(renderer.liveParticles == 0)
}

@Test func particlesFadeAsTheyAge() throws {
    guard let (renderer, fonts) = try makeRenderer({ $0.particles[.bell] = still(lifetime: 1) })
    else { return }
    var now = 0.0
    renderer.clock = { now }
    let state = try blankState()
    renderer.emitParticles(.bell, atCell: (3, 1))
    now = 0.75
    let frame = Frame(try renderer.renderImage(state), metrics: fonts.metrics)
    let center = frame.pixel(
        x: Int(3.5 * Double(fonts.metrics.cellWidth)), y: Int(1.5 * Double(fonts.metrics.cellHeight))
    )
    #expect(center.x > 20 && center.x < 200, "three quarters through, a quarter is left")
}

@Test func particlesMoveWithTheirVelocity() throws {
    guard let (renderer, fonts) = try makeRenderer({
        var emitter = still(lifetime: 10)
        emitter.speed = 4          // cells per second
        emitter.spread = 0
        emitter.direction = 0      // rightwards
        emitter.size = 0.5
        $0.particles[.typing] = emitter
    }) else { return }
    var now = 0.0
    renderer.clock = { now }
    let state = try blankState()
    renderer.emitParticles(.typing, atCell: (2, 2))
    now = 1
    let frame = Frame(try renderer.renderImage(state), metrics: fonts.metrics)
    // Four cell heights of distance, rightwards from the centre of (2, 2).
    let width = Double(fonts.metrics.cellWidth), height = Double(fonts.metrics.cellHeight)
    let there = frame.pixel(x: Int(2.5 * width + 4 * height), y: Int(2.5 * height))
    let birthplace = frame.pixel(x: Int(2.5 * width), y: Int(2.5 * height))
    #expect(there.x > 150 && there.y < 60, "a tenth through its life, still mostly opaque")
    #expect(birthplace == SIMD3(0, 0, 0))
}

@Test func aBurstDefaultsToTheCursor() throws {
    guard let (renderer, fonts) = try makeRenderer({ $0.particles[.typing] = still() })
    else { return }
    renderer.clock = { 0 }
    let terminal = try Terminal(columns: 20, rows: 5)
    terminal.setDefaultColors(
        background: GhosttyColorRgb(r: 0, g: 0, b: 0),
        foreground: GhosttyColorRgb(r: 200, g: 200, b: 200),
        cursor: GhosttyColorRgb(r: 0, g: 0, b: 0), palette: []
    )
    terminal.write("\u{1b}[3;6H")   // row 2, column 5
    let state = try RenderState()
    try state.update(from: terminal)
    _ = try renderer.renderImage(state)          // learns where the cursor is
    renderer.emitParticles(.typing)
    let frame = Frame(try renderer.renderImage(state), metrics: fonts.metrics)
    #expect(frame.background(column: 5, row: 2) == SIMD3(255, 0, 0))
}

@Test func theNumberAliveIsBounded() throws {
    guard let (renderer, _) = try makeRenderer({ $0.particles[.typing] = still(64, lifetime: 100) })
    else { return }
    renderer.clock = { 0 }
    for _ in 0..<200 { renderer.emitParticles(.typing, atCell: (1, 1)) }
    #expect(renderer.liveParticles == TerminalRenderer.particleLimit)
}

@Test func magnifiedParticlesAreMagnifiedPixels() throws {
    guard let (renderer, fonts) = try makeRenderer({
        $0.pixelScale = 3
        $0.particles[.bell] = still()
    }) else { return }
    renderer.clock = { 0 }
    let state = try blankState()
    renderer.emitParticles(.bell, atCell: (3, 1))
    let image = try renderer.renderImage(state)
    let frame = Frame(image, metrics: CellMetrics(
        cellWidth: fonts.metrics.cellWidth * 3, cellHeight: fonts.metrics.cellHeight * 3,
        baseline: 0, underlinePosition: 0, underlineThickness: 1, strikethroughPosition: 0
    ))
    #expect(frame.background(column: 3, row: 1) == SIMD3(255, 0, 0))
}
