import AppKit
import TTYTheme

/// Which frame a sprite shows, and when that next changes.
///
/// Pure, so the timing is testable, and so the view can sleep exactly until
/// the next change: a sprite holding still asks for nothing.
struct SpritePlayer {
    let animation: SpriteSheet.Animation
    let act: SpriteStyle.Act
    /// When the current mood began.
    let start: Double

    var frameCount: Int { animation.frames.count }
    private var duration: Double { Double(frameCount) / animation.fps }

    /// The frame to show at `now`. A one-shot holds its last frame when it
    /// ends; one that rests between plays holds its first while it rests,
    /// its pose between, say, blinks.
    func frame(at now: Double) -> Int {
        guard frameCount > 1 else { return 0 }
        let elapsed = max(0, now - start)
        let step = Int(elapsed * animation.fps)
        if act.loop { return step % frameCount }
        if act.rest > 0 {
            let phase = elapsed.truncatingRemainder(dividingBy: duration + act.rest)
            return phase < duration ? min(Int(phase * animation.fps), frameCount - 1) : 0
        }
        return min(step, frameCount - 1)
    }

    /// When the frame next changes, or nil when it never will.
    func nextChange(after now: Double) -> Double? {
        guard frameCount > 1 else { return nil }
        let elapsed = max(0, now - start)
        let tick = 1 / animation.fps
        if act.loop {
            return start + (floor(elapsed / tick) + 1) * tick
        }
        if act.rest > 0 {
            let cycle = duration + act.rest
            let began = start + floor(elapsed / cycle) * cycle
            let phase = now - began
            // Resting: nothing happens until the next play.
            if phase >= duration { return began + cycle }
            return began + (floor(phase / tick) + 1) * tick
        }
        return elapsed < duration ? start + (floor(elapsed / tick) + 1) * tick : nil
    }

    /// Whether it is moving now, for a sprite that paces while it plays.
    func isPlaying(at now: Double) -> Bool {
        guard frameCount > 1 else { return act.loop }
        if act.loop { return true }
        let elapsed = max(0, now - start)
        if act.rest > 0 { return elapsed.truncatingRemainder(dividingBy: duration + act.rest) < duration }
        return elapsed < duration
    }
}

/// Sprite sheets, loaded once each and rasterized to images.
@MainActor
enum SpriteSheets {
    struct Loaded {
        let sheet: SpriteSheet
        let frames: [String: [CGImage]]
        let modified: Date?
    }

    private static var cache: [String: Loaded] = [:]

    /// The sheet at `path`, reloaded when the file has changed since, so a
    /// theme reload picks up edited art.
    static func load(_ path: String) -> Loaded? {
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if let cached = cache[path], cached.modified == modified { return cached }
        do {
            let sheet = try SpriteSheet(contentsOf: path)
            var frames: [String: [CGImage]] = [:]
            for (name, animation) in sheet.animations {
                frames[name] = animation.frames.compactMap {
                    image($0, width: animation.width, height: animation.height)
                }
            }
            let loaded = Loaded(sheet: sheet, frames: frames, modified: modified)
            cache[path] = loaded
            return loaded
        } catch {
            NSLog("sprite \(path): \(error)")
            return nil
        }
    }

    private static func image(_ pixels: [ThemeColor?], width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for (index, pixel) in pixels.enumerated() {
            guard let pixel else { continue }
            bytes[index * 4] = pixel.red
            bytes[index * 4 + 1] = pixel.green
            bytes[index * 4 + 2] = pixel.blue
            bytes[index * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

/// A sprite, drawn over part of the window.
///
/// Covers the region it lives in -- a tab, a pane, the window's content --
/// and places itself within it, so a sprite that paces knows how far it can
/// go. Only a click on the sprite itself reaches it -- the rest of its
/// region passes clicks through -- and a clicked sprite speaks. It
/// schedules its own redraws, and only for changes: a sprite at rest, or
/// out of sight, runs no timer at all, which keeps the app's demand-driven
/// drawing intact.
@MainActor
public final class SpriteView: NSView {
    public var style: SpriteStyle? {
        didSet { if style != oldValue { restart() } }
    }
    public var mood: SpriteMood = .idle {
        didSet { if mood != oldValue { restart() } }
    }
    /// For a sprite that tracks progress: 0-1, or nil for none reported.
    public var progress: Double? {
        didSet { if progress != oldValue { needsDisplay = true } }
    }

    /// What it can say about what it watches, asked when it is clicked.
    var facts: (() -> SpriteSpeech.Facts)?
    /// Whether it only says lines that report a fact: a tab's sprite is
    /// there to tell you how the tab is doing.
    var factual = false
    /// The line it said last, so a second click says something else.
    private var lastLine: String?

    /// Replaces the clock, for tests.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }

    private var started: Double = 0
    private var timer: Timer?
    /// Bursts thrown so far, flying on their own clock.
    private(set) var particles = SpriteParticles()
    /// The frame that last threw its bursts, so a frame throws once each
    /// time it comes round rather than on every redraw.
    private var thrownFrame: (animation: String, frame: Int, cycle: Int)?
    /// Where a pacing sprite has walked to, in points from the start of its
    /// edge, and which way it is facing. Nil until it first moves: it starts
    /// from where its position puts it.
    private var paced: CGFloat?
    private var facingBack = false
    private var lastStep: Double?

    public override var isFlipped: Bool { true }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = visibleFrame else { return nil }
        return rect.contains(convert(point, from: superview)) ? self : nil
    }

    /// Where the sprite is drawn, or nil when nothing is: a sprite whose
    /// mood has no animation -- cyberpunk's tab ghost, outside work -- is
    /// not there to click.
    private var visibleFrame: CGRect? {
        guard !isHiddenOrHasHiddenAncestor, player != nil else { return nil }
        return spriteFrame()
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) { speak() }

    public override func resetCursorRects() {
        if let rect = visibleFrame { addCursorRect(rect, cursor: .pointingHand) }
    }

    // MARK: - Speech

    /// Says a line for its mood in the window's cloud, and returns it.
    @discardableResult
    func speak() -> String? {
        guard let sheet = loaded?.sheet, let rect = visibleFrame else { return nil }
        let host = sequence(first: superview, next: { $0?.superview }).lazy
            .compactMap { $0 as? TabbedPaneHost }.first
        var facts = self.facts?() ?? [:]
        if let host, host.tabCount > 1 { facts[.tabs] = "\(host.tabCount)" }
        guard let line = SpriteSpeech.line(
            from: sheet.says, mood: mood, facts: facts, factual: factual, avoiding: lastLine
        ) else { return nil }
        lastLine = line
        host?.say(line, from: convert(rect, to: host))
        return line
    }

    // MARK: - State

    private var loaded: SpriteSheets.Loaded? {
        style.flatMap { SpriteSheets.load($0.source) }
    }

    private var act: SpriteStyle.Act? { style?.acts[mood] }

    var player: SpritePlayer? {
        guard let act, let name = act.animation, let animation = loaded?.sheet.animations[name]
        else { return nil }
        return SpritePlayer(animation: animation, act: act, start: started)
    }

    private func restart() {
        window?.invalidateCursorRects(for: self)
        started = clock()
        lastStep = nil
        thrownFrame = nil
        if style == nil { particles.removeAll() }
        throwBursts()
        needsDisplay = true
        schedule()
    }

    /// The frame showing now, for tests and capture.
    var currentFrame: Int? { player?.frame(at: clock()) }

    // MARK: - Particles

    /// Particles move every frame of their short lives; a tick this coarse
    /// suits art that moves a whole pixel at a time.
    static let particleTick = 1.0 / 24

    /// Throws the bursts of the frame showing now, if it has not yet.
    private func throwBursts() {
        let now = clock()
        particles.prune(at: now)
        guard let style, style.particles, let player, let name = act?.animation,
              let sheet = loaded?.sheet, let rect = spriteFrame()
        else { return }
        let frame = player.frame(at: now)
        // A loop comes back to the same frame; the cycle tells the visits apart.
        let cycle = Int(max(0, now - started) * player.animation.fps) / max(1, player.frameCount)
        let shown = (name, frame, player.act.loop ? cycle : 0)
        if let thrown = thrownFrame, thrown == shown { return }
        thrownFrame = shown
        for emit in player.animation.emits(at: frame) {
            guard let emitter = sheet.emitters[emit.emitter] else { continue }
            let x = facingBack ? Double(sheet.width - 1 - emit.x) : Double(emit.x)
            particles.emit(emitter, x: x, y: Double(emit.y),
                           anchor: (Double(rect.minX), Double(rect.minY)), at: now, mirrored: facingBack)
        }
    }

    // MARK: - Timing

    private func schedule() {
        timer?.invalidate()
        timer = nil
        // Hidden -- a background tab, a closed window -- means no timer: a
        // sprite no one can see must not keep the app awake.
        guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
        let now = clock()
        // Frames wake it when they change; live particles, every tick until
        // the last one dies. Neither, and it sleeps.
        let frameChange = player?.nextChange(after: now)
        let particleChange = particles.isEmpty ? nil : now + Self.particleTick
        guard let next = [frameChange, particleChange].compactMap({ $0 }).min() else { return }
        let timer = Timer(timeInterval: max(0.01, next - clock()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.step()
                self.throwBursts()
                self.needsDisplay = true
                self.schedule()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Advances a pacing sprite by the time since its last step, turning at
    /// either end.
    private func step() {
        let now = clock()
        defer { lastStep = now }
        guard let style, style.track == .pace, let player, player.isPlaying(at: now),
              let last = lastStep, let size = spriteSize
        else { return }
        let room = max(0, along(bounds.size) - along(size) - 2 * CGFloat(style.inset))
        guard room > 0 else { return }
        if paced == nil {
            // From its own spot, heading for the far side.
            let start = naturalOffset(room: room)
            paced = start
            facingBack = start > room / 2
        }
        var travel = CGFloat(style.speed * (now - last)) * (facingBack ? -1 : 1)
        // Whole sprite pixels, so a pixel-art walker steps rather than glides.
        travel = (travel / pixelSize).rounded() * pixelSize
        var walked = (paced ?? 0) + travel
        if walked >= room { walked = room; facingBack = true }
        if walked <= 0 { walked = 0; facingBack = false }
        if walked != paced { window?.invalidateCursorRects(for: self) }
        paced = walked
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        schedule()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        schedule()
    }

    public override func viewDidHide() {
        super.viewDidHide()
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Drawing

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    /// Points per sprite pixel as drawn: the style's scale rounded to whole
    /// device pixels -- never fewer than one -- and then shrunk, a device
    /// pixel at a time, until the sprite fits where it lives. A tab is only
    /// so tall, and a sprite cut off at its edge is worse than a smaller one.
    var pixelSize: CGFloat {
        guard let style, let sheet = loaded?.sheet else { return 1 }
        let device = backingScale
        var pixels = max(1, (CGFloat(style.scale) * device).rounded())
        let room = bounds.insetBy(dx: CGFloat(style.inset), dy: CGFloat(style.inset)).size
        if room.width > 0, room.height > 0 {
            let fits = floor(min(room.width / CGFloat(sheet.width), room.height / CGFloat(sheet.height)) * device)
            pixels = max(1, min(pixels, fits))
        }
        return pixels / device
    }

    private var spriteSize: CGSize? {
        guard let sheet = loaded?.sheet else { return nil }
        let pixel = pixelSize
        return CGSize(width: CGFloat(sheet.width) * pixel, height: CGFloat(sheet.height) * pixel)
    }

    private func along(_ size: CGSize) -> CGFloat {
        switch style?.position {
        case .left, .right: size.height
        default: size.width
        }
    }

    /// How far along its edge a sprite's position puts it, within `room`.
    private func naturalOffset(room: CGFloat) -> CGFloat {
        switch style?.position {
        case .topLeft, .bottomLeft, nil: 0
        case .top, .bottom, .left, .right: room / 2
        case .topRight, .bottomRight: room
        }
    }

    /// Where the sprite sits in the view: its position, then any pacing or
    /// tracking along its edge.
    func spriteFrame() -> CGRect? {
        guard let style, let size = spriteSize else { return nil }
        let inset = CGFloat(style.inset)
        let room = bounds.insetBy(dx: inset, dy: inset)
        var origin: CGPoint = switch style.position {
        case .topLeft: CGPoint(x: room.minX, y: room.minY)
        case .top: CGPoint(x: room.midX - size.width / 2, y: room.minY)
        case .topRight: CGPoint(x: room.maxX - size.width, y: room.minY)
        case .left: CGPoint(x: room.minX, y: room.midY - size.height / 2)
        case .right: CGPoint(x: room.maxX - size.width, y: room.midY - size.height / 2)
        case .bottomLeft: CGPoint(x: room.minX, y: room.maxY - size.height)
        case .bottom: CGPoint(x: room.midX - size.width / 2, y: room.maxY - size.height)
        case .bottomRight: CGPoint(x: room.maxX - size.width, y: room.maxY - size.height)
        }

        // Tracking moves it along its edge, from the start of the room.
        let reach = max(0, along(room.size) - along(size))
        let offset: CGFloat? = switch style.track {
        case .none: nil
        case .pace: paced
        case .progress: progress.map { CGFloat(min(max($0, 0), 1)) * reach }
        }
        if let offset {
            switch style.position {
            case .left, .right: origin.y = room.minY + min(offset, reach)
            default: origin.x = room.minX + min(offset, reach)
            }
        }
        // On the device-pixel grid, so every sprite pixel lands on whole
        // device pixels however the origin falls.
        let device = backingScale
        return CGRect(origin: CGPoint(x: (origin.x * device).rounded() / device,
                                      y: (origin.y * device).rounded() / device), size: size)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let style, let context = NSGraphicsContext.current?.cgContext else { return }
        let now = clock()
        let flying = particles.particles(at: now)
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .none
        context.setAlpha(style.opacity)

        drawParticles(flying.filter { $0.particle.behind }, in: context)
        if let player, let name = act?.animation, let frames = loaded?.frames[name], !frames.isEmpty,
           let rect = spriteFrame() {
            let image = frames[min(player.frame(at: now), frames.count - 1)]
            context.saveGState()
            // The view is flipped and an image draws top-up; a sprite walking
            // back faces back.
            context.translateBy(x: facingBack ? rect.maxX : rect.minX, y: rect.maxY)
            context.scaleBy(x: facingBack ? -1 : 1, y: -1)
            let pixel = pixelSize
            context.draw(image, in: CGRect(x: 0, y: rect.height - CGFloat(player.animation.height) * pixel,
                                           width: CGFloat(player.animation.width) * pixel,
                                           height: CGFloat(player.animation.height) * pixel))
            context.restoreGState()
        }
        drawParticles(flying.filter { !$0.particle.behind }, in: context)
    }

    /// Particles as squares on the sprite's lattice, anchored where the
    /// sprite stood when it threw them.
    private func drawParticles(_ flying: [(burst: SpriteParticles.Burst, particle: SpriteParticles.Particle)],
                               in context: CGContext) {
        guard !flying.isEmpty else { return }
        let pixel = pixelSize
        for (burst, particle) in flying {
            let color = particle.color
            context.setFillColor(red: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                                 blue: CGFloat(color.blue) / 255, alpha: 1)
            for (x, y) in particle.pixels {
                context.fill(CGRect(x: CGFloat(burst.anchor.x) + CGFloat(x) * pixel,
                                    y: CGFloat(burst.anchor.y) + CGFloat(y) * pixel,
                                    width: pixel, height: pixel))
            }
        }
    }
}
