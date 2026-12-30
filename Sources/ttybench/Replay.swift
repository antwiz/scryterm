import Darwin
import Foundation
import Metal
import TTYApp
import TTYRender
import TTYTheme
import TTYVT

/// Draws a recorded program again, once keeping the rows that did not change
/// and once building every row, and says what each cost.
///
/// The recording's own times decide what a frame is: output that arrived
/// within one 120 Hz tick is one frame, and a theme with a glow is drawn
/// thirty times a second until the glow has faded, as `TerminalView`'s loop
/// does. The ticks are stepped through without waiting, under the
/// recording's clock.
@MainActor
struct Replay {
    let columns: Int
    let rows: Int
    /// What each tick wrote, and nil where only the glow asked for a frame.
    let ticks: [(time: Double, bytes: [UInt8]?)]
    let theme: ResolvedTheme
    let options: TerminalRenderer.Options
    let resources: RenderResources

    static let hz = 120.0
    /// Ticks from any frame to the next the glow asks for by itself.
    static let glowTicks = 4

    init(path: String, theme: ResolvedTheme, device: MTLDevice, fonts: FontStack) throws {
        struct Recording: Decodable {
            var columns: Int
            var rows: Int
            var times: [Double]
            var chunks: [Data]
        }
        let recording = try JSONDecoder().decode(
            Recording.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        columns = recording.columns
        rows = recording.rows
        self.theme = theme
        options = ThemeBridge.rendererOptions(for: theme)
        resources = try RenderResources(device: device, glyphs: fonts)

        // `TerminalView.effectTail`.
        let tail =
            options.effectsEnabled && options.glowStrength > 0
            ? 5.6 / Double(max(0.1, options.glowDecay)) : 0
        var ticks: [(time: Double, bytes: [UInt8]?)] = []
        var next = 0
        var lastOutput = -Double.infinity
        var lastFrame = 0
        var isFading = false
        let last = Int(((recording.times.last ?? 0) + tail) * Self.hz) + 1
        for tick in 0...last {
            let time = Double(tick) / Self.hz
            var bytes: [UInt8] = []
            while next < recording.times.count, recording.times[next] <= time {
                bytes += recording.chunks[next]
                next += 1
            }
            if !bytes.isEmpty {
                lastOutput = time
                ticks.append((time, bytes))
            } else if isFading, tick - lastFrame >= Self.glowTicks || time - lastOutput >= tail {
                ticks.append((time, nil))
            } else {
                continue
            }
            lastFrame = tick
            isFading = time - lastOutput < tail
        }
        self.ticks = ticks
    }

    @MainActor
    private final class Pane {
        let terminal: Terminal
        let state: RenderState
        let renderer: TerminalRenderer
        var time = 0.0

        init(_ replay: Replay) throws {
            terminal = try Terminal(columns: replay.columns, rows: replay.rows)
            terminal.setScrollbackLimit(bytes: 50_000_000)
            ThemeBridge.applyColors(replay.theme, to: terminal)
            state = try RenderState()
            renderer = try TerminalRenderer(
                resources: replay.resources, options: replay.options)
            renderer.clock = { [unowned self] in time }
        }

        func take(_ tick: (time: Double, bytes: [UInt8]?)) throws {
            time = tick.time
            if let bytes = tick.bytes { terminal.write(bytes) }
            try state.update(from: terminal)
        }
    }

    /// Instructions and nanoseconds of CPU this process has used.
    private static func used() -> (instructions: UInt64, cpu: UInt64) {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return (info.ri_instructions, clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
    }

    func measure() throws {
        // What asking costs, which is taken off every answer.
        var asking = UInt64.max
        for _ in 0..<200 {
            let before = Self.used()
            asking = min(asking, Self.used().instructions - before.instructions)
        }
        /// One pass over the recording: each frame's build, and all of it.
        func pass(keeping: Bool) throws -> (build: [UInt64], buildCPU: UInt64, all: UInt64, built: Int) {
            let pane = try Pane(self)
            var build: [UInt64] = []
            var (buildCPU, all, built): (UInt64, UInt64, Int) = (0, 0, 0)
            for tick in ticks {
                let start = Self.used()
                try pane.take(tick)
                if !keeping { pane.renderer.forgetFrame() }
                let before = Self.used()
                try pane.renderer.prepareFrame(pane.state)
                let after = Self.used()
                build.append(
                    after.instructions - before.instructions - min(asking, after.instructions - before.instructions))
                buildCPU += after.cpu - before.cpu
                all += after.instructions - start.instructions - 2 * asking
                built += pane.renderer.rowsBuilt
            }
            return (build, buildCPU, all, built)
        }
        // Once through first, so every glyph is in the atlas both share.
        _ = try pass(keeping: false)
        var answer: [String: Any] = [
            "columns": columns, "rows": rows, "frames": ticks.count,
            "output": ticks.count { $0.bytes != nil },
        ]
        for keeping in [false, true] {
            let best = try pass(keeping: keeping)
            let sorted = best.build.sorted()
            let outputs = zip(ticks, best.build).filter { $0.0.bytes != nil }.map(\.1).sorted()
            answer[keeping ? "kept" : "whole"] =
                [
                    "build": Double(sorted.reduce(0, +)) / Double(sorted.count),
                    "output_median": Double(outputs[outputs.count / 2]),
                    "worst": Double(sorted[sorted.count - 1]),
                    "all": Double(best.all) / Double(sorted.count),
                    "cpu_us": Double(best.buildCPU) / 1000 / Double(sorted.count),
                    "rows": Double(best.built) / Double(sorted.count),
                ] as [String: Double]
        }
        print(String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self))
    }

    /// The most any byte differs by, and how many do. Off the actor and over raw buffers: a
    /// window is millions of bytes and a recording is hundreds of frames.
    nonisolated private static func difference(_ a: [UInt8], _ b: [UInt8]) -> (furthest: Int, count: Int) {
        a.withUnsafeBytes { a in
            b.withUnsafeBytes { b in
                guard memcmp(a.baseAddress!, b.baseAddress!, a.count) != 0 else { return (0, 0) }
                var (furthest, count): (UInt8, Int) = (0, 0)
                for index in 0..<a.count {
                    let (one, other) = (a[index], b[index])
                    furthest = max(furthest, one > other ? one &- other : other &- one)
                    count += one == other ? 0 : 1
                }
                return (Int(furthest), count)
            }
        }
    }

    /// Builds every frame both ways and compares the pixels.
    func check() throws {
        let (kept, whole) = (try Pane(self), try Pane(self))
        let surface = kept.renderer.surfaceSize(columns: columns, rows: rows)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: surface.width, height: surface.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let one = resources.device.makeTexture(descriptor: descriptor),
            let other = resources.device.makeTexture(descriptor: descriptor)
        else { throw RendererError.textureAllocationFailed(size: surface.width, format: .bgra8Unorm) }
        let stride = surface.width * 4
        var a = [UInt8](repeating: 0, count: stride * surface.height)
        var b = a
        func read(_ texture: MTLTexture, into pixels: inout [UInt8]) {
            texture.getBytes(
                &pixels, bytesPerRow: stride,
                from: MTLRegionMake2D(0, 0, surface.width, surface.height), mipmapLevel: 0)
        }
        var (compared, differing, furthest, pixels) = (0, 0, 0, 0)
        for (index, tick) in ticks.enumerated() {
            try kept.take(tick)
            try whole.take(tick)
            whole.renderer.forgetFrame()
            // A glow fading changes the same few cells tick after tick, so one
            // tick in eight is read back; every other is built all the same.
            guard tick.bytes != nil || index % 8 == 0 else {
                try whole.renderer.prepareFrame(whole.state)
                try kept.renderer.prepareFrame(kept.state)
                continue
            }
            compared += 1
            try whole.renderer.draw(whole.state, into: other, waitForCompletion: true)
            try kept.renderer.draw(kept.state, into: one, waitForCompletion: true)
            read(one, into: &a)
            read(other, into: &b)
            let (distance, count) = Self.difference(a, b)
            guard distance > 0 else { continue }
            differing += 1
            furthest = max(furthest, distance)
            pixels = max(pixels, count)
        }
        let answer: [String: Any] = [
            "frames": compared, "differing": differing, "furthest": furthest, "pixels": pixels,
            "of": surface.width * surface.height,
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self))
    }
}
