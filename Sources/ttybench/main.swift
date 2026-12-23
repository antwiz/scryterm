// Performance baseline for the terminal's hot paths.
//
//   scripts/bench.sh                         # run and print
//   scripts/bench.sh --record                # write benchmarks/baseline.json
//   scripts/bench.sh --compare               # fail on regression vs. baseline
//
// Always run in release. Debug Swift is an order of magnitude slower and not
// uniformly so, which makes a debug comparison worse than no comparison.

import Foundation
import Metal
import TTYApp
import TTYRender
import TTYTheme
import TTYVT

// MARK: - Options

var recordPath: String?
var comparePath: String?
var filter: String?
var quick = false
/// A recording to replay with rows kept and with every row built, for
/// `bench-replay.py`; see `Replay`.
var replayPath: String?
var replayChecks = false
var themePath = "themes/cyberpunk.css"

var arguments = Array(CommandLine.arguments.dropFirst())
while let argument = arguments.first {
    arguments.removeFirst()
    switch argument {
    case "--record": recordPath = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--compare": comparePath = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--filter": filter = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--theme": themePath = arguments.isEmpty ? themePath : arguments.removeFirst()
    case "--quick": quick = true
    case "--replay": replayPath = arguments.isEmpty ? nil : arguments.removeFirst()
    case "--check": replayChecks = true
    default:
        FileHandle.standardError.write(Data("unknown option \(argument)\n".utf8))
        exit(2)
    }
}

#if DEBUG
    FileHandle.standardError.write(
        Data(
            """
            warning: this is a debug build. Timings are not comparable to a release
            baseline; use scripts/bench.sh.\n
            """.utf8))
#endif

/// A prefix, not a substring: `--filter theme` must not also select
/// `frame.prepare.themed`, or a filtered `--record` silently re-baselines a
/// frame benchmark nobody meant to touch.
@MainActor
func included(_ name: String) -> Bool {
    guard let filter else { return true }
    return name.hasPrefix(filter)
}

let scale = quick ? 0.2 : 1.0
@MainActor
func iterations(_ count: Int) -> Int { max(3, Int(Double(count) * scale)) }

// MARK: - Workloads

/// The grid a large window shows: big enough that per-cell cost dominates.
let columns = 200
let rows = 60

/// A screenful of representative output: SGR colours, bold, box drawing, a
/// wide character, and OSC 133 marks so roles have something to style. Built
/// deterministically, so two runs draw exactly the same frame.
func screenful(rows: Int, columns: Int) -> String {
    var out = ""
    let words = ["build", "test", "ok", "warning", "src/main.swift", "42", "→", "日本"]
    for row in 0..<rows {
        if row % 6 == 0 {
            out += "\u{1b}]133;A\u{7}user@sublevel ~/projects $ \u{1b}]133;B\u{7}"
            out += "cargo build --release --workspace"
            out += "\u{1b}]133;C\u{7}\r\n"
            continue
        }
        var line = ""
        var column = 0
        var index = row
        while column < columns - 12 {
            let word = words[index % words.count]
            let color = 31 + (index % 7)
            let bold = index % 5 == 0 ? "1;" : ""
            line += "\u{1b}[\(bold)\(color)m\(word)\u{1b}[0m \u{2502} "
            column += word.count + 3
            index += 3
        }
        out += line + "\r\n"
    }
    return out
}

@MainActor
func filledTerminal() throws -> Terminal {
    let terminal = try Terminal(columns: columns, rows: rows)
    terminal.write(screenful(rows: rows, columns: columns))
    return terminal
}

/// The one place the theme format is named. When the format changes, this is
/// the only line in the benchmark that does, so `theme.load` stays comparable.
func loadTheme(_ path: String) throws -> ResolvedTheme {
    try ResolvedTheme(Cascade.load(contentsOf: path))
}

func gpuAllocated(_ device: MTLDevice) -> Double {
    Double(device.currentAllocatedSize) / 1_048_576
}

// MARK: - Run

Harness.pinToPerformanceCores()

guard let device = MTLCreateSystemDefaultDevice() else {
    FileHandle.standardError.write(Data("no Metal device\n".utf8))
    exit(1)
}

let theme = try loadTheme(themePath)
let fonts = FontStack(families: ["Menlo"], pointSize: 13, scale: 2)
var results: [Measurement] = []

@MainActor
func run(_ name: String, _ make: () throws -> Measurement) rethrows {
    guard included(name) else { return }
    let measurement = try make()
    results.append(measurement)
    let figure = String(format: "%10.2f %-6@", measurement.median, measurement.unit)
    print(
        "  \(name.padding(toLength: 28, withPad: " ", startingAt: 0)) \(figure)  (p90 \(String(format: "%.2f", measurement.p90)))"
    )
}

if let replayPath {
    let replay = try Replay(path: replayPath, theme: theme, device: device, fonts: fonts)
    try replayChecks ? replay.check() : replay.measure()
    exit(0)
}

print("ttybench — \(Harness.machine()), \(Harness.os())")
print("grid \(columns)x\(rows), theme \(theme.name)\n")

// Bytes through the parser. Untouched by theme work: a guard that nothing
// upstream of the renderer regressed.
let stream = Array(screenful(rows: rows * 40, columns: columns).utf8)
try run("vt.write") {
    try Harness.throughput("vt.write", bytes: stream.count, iterations: iterations(20)) {
        let terminal = try Terminal(columns: columns, rows: rows)
        terminal.write(stream)
    }
}

// The same stream with an event handler installed, as every pane in the app
// has one. The stream's OSC 133 marks raise real command events, so this is
// what attention costs the parser: callbacks on events, nothing per byte.
try run("vt.write.handled") {
    try Harness.throughput(
        "vt.write.handled", bytes: stream.count, iterations: iterations(20)
    ) {
        let terminal = try Terminal(columns: columns, rows: rows)
        var events = 0
        terminal.setEventHandler { _ in events += 1 }
        terminal.write(stream)
        withExtendedLifetime(events) {}
    }
}

// Snapshotting the viewport, which happens under the terminal lock and so
// directly costs the pty reader.
try run("renderstate.update") {
    let terminal = try filledTerminal()
    let state = try RenderState()
    return try Harness.time("renderstate.update", iterations: iterations(200)) {
        // Touch a row so every update has something to capture.
        terminal.write("\u{1b}[1;1Hx")
        try state.update(from: terminal)
    }
}

// The CPU half of a frame, with nothing a theme adds.
try run("frame.prepare.plain") {
    let terminal = try filledTerminal()
    let state = try RenderState()
    try state.update(from: terminal)
    let renderer = try TerminalRenderer(device: device, glyphs: fonts)
    return try Harness.time("frame.prepare.plain", iterations: iterations(200)) {
        renderer.forgetFrame()
        try renderer.prepareFrame(state)
    }
}

// The same frame with a theme's roles, effects and contrast adjustment: the
// number theme work must not move.
try run("frame.prepare.themed") {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    try state.update(from: terminal)
    let renderer = try TerminalRenderer(
        device: device, glyphs: fonts, options: ThemeBridge.rendererOptions(for: theme)
    )
    return try Harness.time("frame.prepare.themed", iterations: iterations(200)) {
        renderer.forgetFrame()
        try renderer.prepareFrame(state)
    }
}

// One character typed into a full screen: the frame that is drawn most, and
// where a row that has not changed must cost next to nothing.
try run("frame.prepare.typing") {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    let renderer = try TerminalRenderer(
        device: device, glyphs: fonts, options: ThemeBridge.rendererOptions(for: theme)
    )
    var typed = false
    return try Harness.time("frame.prepare.typing", iterations: iterations(200)) {
        typed.toggle()
        terminal.write(typed ? "\u{1b}[1;1Hx" : "\u{1b}[1;1Hy")
        try state.update(from: terminal)
        try renderer.prepareFrame(state)
    }
}

// The themed frame split into its parts, so a regression -- or the existing
// cost -- can be attributed rather than guessed at.
@MainActor
func themedVariant(
    _ name: String,
    _ adjust: (inout TerminalRenderer.Options) -> Void
) throws -> Measurement {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    try state.update(from: terminal)
    var options = TerminalRenderer.Options()
    adjust(&options)
    let renderer = try TerminalRenderer(device: device, glyphs: fonts, options: options)
    return try Harness.time(name, iterations: iterations(200)) {
        renderer.forgetFrame()
        try renderer.prepareFrame(state)
    }
}

let themed = ThemeBridge.rendererOptions(for: theme)
try run("frame.prepare.roles") {
    try themedVariant("frame.prepare.roles") { $0.roleStyles = themed.roleStyles }
}
try run("frame.prepare.recency") {
    try themedVariant("frame.prepare.recency") {
        $0.effectsEnabled = true
        $0.glowStrength = themed.glowStrength
        $0.glowDecay = themed.glowDecay
    }
}
try run("frame.prepare.contrast") {
    try themedVariant("frame.prepare.contrast") {
        $0.minimumContrast = themed.minimumContrast
    }
}

// A whole frame including the GPU, waited on, into a texture that is reused
// the way a drawable is. No readback: the live path never reads pixels back,
// and including a 3 MB copy to the CPU measured the copy, not the frame.
try run("frame.draw.themed") {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    try state.update(from: terminal)
    let renderer = try TerminalRenderer(
        device: device, glyphs: fonts, options: ThemeBridge.rendererOptions(for: theme)
    )
    let surface = renderer.surfaceSize(columns: columns, rows: rows)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: surface.width, height: surface.height,
        mipmapped: false
    )
    descriptor.usage = [.renderTarget]
    descriptor.storageMode = .private
    guard let target = device.makeTexture(descriptor: descriptor) else {
        throw RendererError.textureAllocationFailed(size: surface.width, format: .bgra8Unorm)
    }
    return try Harness.time("frame.draw.themed", iterations: iterations(100), tolerance: 0.25) {
        renderer.forgetFrame()
        try renderer.draw(state, into: target, waitForCompletion: true)
    }
}

// The same frame on paper with an aged edge, so the difference from
// frame.draw.themed is what the surface shader costs. It runs per pixel, not
// per cell, so it is the one theme feature that scales with window size.
try run("frame.draw.paper") {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    try state.update(from: terminal)
    var options = ThemeBridge.rendererOptions(for: theme)
    options.surface.texture = .paper
    options.surface.vignette = 0.4
    let renderer = try TerminalRenderer(device: device, glyphs: fonts, options: options)
    let surface = renderer.surfaceSize(columns: columns, rows: rows)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: surface.width, height: surface.height,
        mipmapped: false
    )
    descriptor.usage = [.renderTarget]
    descriptor.storageMode = .private
    guard let target = device.makeTexture(descriptor: descriptor) else {
        throw RendererError.textureAllocationFailed(size: surface.width, format: .bgra8Unorm)
    }
    return try Harness.time("frame.draw.paper", iterations: iterations(100), tolerance: 0.25) {
        renderer.forgetFrame()
        try renderer.draw(state, into: target, waitForCompletion: true)
    }
}

// The themed frame with a particle storm on screen -- 1024 alive, far more
// than typing produces -- so the gap to frame.draw.themed is the worst a
// theme's particles can cost a frame. With none alive there is no pass at all.
@MainActor
func particleRenderer() throws -> TerminalRenderer {
    var options = ThemeBridge.rendererOptions(for: theme)
    var emitter = TerminalRenderer.Options.ParticleEmitter()
    emitter.count = 16
    emitter.lifetime = 5  // outlives the measurement
    emitter.colors = [SIMD4(255, 46, 136, 255), SIMD4(125, 249, 255, 255)]
    emitter.shape = .dot
    options.particles[.typing] = emitter
    return try TerminalRenderer(device: device, glyphs: fonts, options: options)
}

try run("frame.draw.particles") {
    let terminal = try filledTerminal()
    ThemeBridge.applyColors(theme, to: terminal)
    let state = try RenderState()
    try state.update(from: terminal)
    let renderer = try particleRenderer()
    for index in 0..<64 {
        renderer.emitParticles(.typing, atCell: (index % columns, index % rows))
    }
    let surface = renderer.surfaceSize(columns: columns, rows: rows)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: surface.width, height: surface.height,
        mipmapped: false
    )
    descriptor.usage = [.renderTarget]
    descriptor.storageMode = .private
    guard let target = device.makeTexture(descriptor: descriptor) else {
        throw RendererError.textureAllocationFailed(size: surface.width, format: .bgra8Unorm)
    }
    return try Harness.time("frame.draw.particles", iterations: iterations(100), tolerance: 0.25) {
        renderer.forgetFrame()
        try renderer.draw(state, into: target, waitForCompletion: true)
    }
}

// What a keystroke's burst costs the main thread.
try run("particles.emit") {
    let renderer = try particleRenderer()
    return Harness.time(
        "particles.emit", iterations: iterations(200), batch: 20, tolerance: 0.5
    ) {
        renderer.emitParticles(.typing, atCell: (10, 10))
    }
}

// Reading a theme from disk to the form consumers use. Startup and every hot
// reload pay this.
try run("theme.load") {
    try Harness.time("theme.load", iterations: iterations(200), tolerance: 0.25) {
        _ = try loadTheme(themePath)
    }
}

// theme.load split into its halves, so a regression there can be placed.
let themeSource = (try? String(contentsOfFile: themePath, encoding: .utf8)) ?? ""
try run("theme.parse") {
    try Harness.time("theme.parse", iterations: iterations(200), tolerance: 0.25) {
        _ = try StyleSheetParser.parse(themeSource, file: themePath)
    }
}
try run("theme.resolve") {
    let cascade = Cascade([try StyleSheetParser.parse(themeSource, file: themePath)])
    return Harness.time("theme.resolve", iterations: iterations(200), tolerance: 0.25) {
        _ = ResolvedTheme(cascade)
    }
}

// Checking a theme against the vocabulary, which the app does on every load
// so a typo is reported rather than silently ignored.
try run("theme.validate") {
    let cascade = try Cascade.load(contentsOf: themePath)
    return Harness.time("theme.validate", iterations: iterations(200), tolerance: 0.25) {
        _ = ThemeVocabulary.validate(cascade)
    }
}

// Turning a resolved theme into renderer options, which every pane does on
// every theme change.
run("theme.options") {
    Harness.time("theme.options", iterations: iterations(200), batch: 100, tolerance: 0.25) {
        _ = ThemeBridge.rendererOptions(for: theme)
    }
}

// What a new typography costs the renderer: atlas allocation and shader
// compilation. Paid once per typography, not per pane.
try run("renderer.create") {
    try Harness.time("renderer.create", warmup: 2, iterations: iterations(20), tolerance: 0.25) {
        _ = try TerminalRenderer(device: device, glyphs: fonts)
    }
}

// What opening a pane costs once its typography is in use elsewhere.
let sharedResources = try RenderResources(device: device, glyphs: fonts)
try run("renderer.create.shared") {
    try Harness.time(
        "renderer.create.shared", warmup: 2, iterations: iterations(200), batch: 100,
        tolerance: 0.5
    ) {
        _ = try TerminalRenderer(resources: sharedResources)
    }
}

// GPU memory one pane holds, with a frame's worth of glyphs rasterized.
try run("gpu.renderer") {
    let terminal = try filledTerminal()
    let state = try RenderState()
    try state.update(from: terminal)
    let before = gpuAllocated(device)
    let renderer = try TerminalRenderer(device: device, glyphs: fonts)
    try renderer.prepareFrame(state)
    _ = try renderer.renderImage(state)
    let after = gpuAllocated(device)
    withExtendedLifetime(renderer) {}
    return Harness.value("gpu.renderer", unit: "MiB", after - before)
}

// And eight of them, which is what a split-heavy window looks like. Built the
// way the app builds panes: one typography, so one set of resources.
try run("gpu.panes.8") {
    let terminal = try filledTerminal()
    let state = try RenderState()
    try state.update(from: terminal)
    let before = gpuAllocated(device)
    let resources = try RenderResources(device: device, glyphs: fonts)
    var renderers: [TerminalRenderer] = []
    for _ in 0..<8 {
        let renderer = try TerminalRenderer(resources: resources)
        try renderer.prepareFrame(state)
        renderers.append(renderer)
    }
    let after = gpuAllocated(device)
    withExtendedLifetime(renderers) {}
    return Harness.value("gpu.panes.8", unit: "MiB", after - before)
}

// MARK: - Report

let report = Report(
    machine: Harness.machine(),
    os: Harness.os(),
    commit: Harness.commit(),
    date: ISO8601DateFormatter().string(from: Date()),
    measurements: results
)

if let recordPath {
    var written = report
    // A filtered recording updates only the metrics it ran and keeps the
    // rest of the baseline. Re-recording everything to accept one deliberate
    // change would also accept whatever drift the others picked up -- which
    // is how a baseline stops guarding anything.
    if filter != nil,
        let data = FileManager.default.contents(atPath: recordPath),
        var existing = try? JSONDecoder().decode(Report.self, from: data)
    {
        let updated = Dictionary(uniqueKeysWithValues: results.map { ($0.name, $0) })
        existing.measurements = existing.measurements.map { updated[$0.name] ?? $0 }
        let known = Set(existing.measurements.map(\.name))
        existing.measurements += results.filter { !known.contains($0.name) }
        written = existing
        print("\nmerged \(results.count) measurements into \(recordPath)")
    } else {
        print("\nrecorded \(results.count) measurements to \(recordPath)")
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(written).write(to: URL(fileURLWithPath: recordPath))
}

if let comparePath {
    guard let data = FileManager.default.contents(atPath: comparePath),
        let baseline = try? JSONDecoder().decode(Report.self, from: data)
    else {
        FileHandle.standardError.write(Data("cannot read baseline \(comparePath)\n".utf8))
        exit(2)
    }

    if baseline.machine != report.machine {
        print("\nnote: baseline was recorded on \(baseline.machine); numbers are indicative only")
    }

    print("\ncompared with \(baseline.commit) (\(baseline.date))\n")
    let verdicts = Harness.compare(report, against: baseline)
    for verdict in verdicts {
        let sign = verdict.regression >= 0 ? "+" : ""
        let change = String(format: "%@%.1f%%", sign, verdict.regression * 100)
        let mark = verdict.failed ? "REGRESSED" : (verdict.improved ? "improved" : "ok")
        let line = String(
            format: "  %-28@ %10.2f → %10.2f %-6@ %8@  %@",
            verdict.name, verdict.baseline, verdict.current, verdict.unit, change, mark
        )
        print(line)
    }

    let unsettled = verdicts.filter { Harness.controls.contains($0.name) && $0.failed }
    if !unsettled.isEmpty {
        print(
            """

            control benchmark moved (\(unsettled.map(\.name).joined(separator: ", "))): the
            machine changed between runs, so these comparisons are not trustworthy.
            Re-run on an idle machine before reading anything into them.
            """)
        exit(3)
    }

    let failures = verdicts.filter(\.failed)
    if !failures.isEmpty {
        print("\n\(failures.count) regression(s) beyond tolerance")
        exit(1)
    }
    print("\nno regressions beyond tolerance")
}
