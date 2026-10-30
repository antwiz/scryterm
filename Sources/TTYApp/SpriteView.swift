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
                frames[name] = animation.frames.compactMap { image($0, width: sheet.width, height: sheet.height) }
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
/// go. It takes no clicks. It schedules its own redraws, and only for
/// changes: a sprite at rest, or out of sight, runs no timer at all, which
/// keeps the app's demand-driven drawing intact.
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

    /// Replaces the clock, for tests.
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }

    private var started: Double = 0
    private var timer: Timer?
    /// Where a pacing sprite has walked to, in points from the start of its
    /// edge, and which way it is facing. Nil until it first moves: it starts
    /// from where its position puts it.
    private var paced: CGFloat?
    private var facingBack = false
    private var lastStep: Double?

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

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
        started = clock()
        lastStep = nil
        needsDisplay = true
        schedule()
    }

    /// The frame showing now, for tests and capture.
    var currentFrame: Int? { player?.frame(at: clock()) }

    // MARK: - Timing

    private func schedule() {
        timer?.invalidate()
        timer = nil
        // Hidden -- a background tab, a closed window -- means no timer: a
        // sprite no one can see must not keep the app awake.
        guard window != nil, !isHiddenOrHasHiddenAncestor, let player,
              let next = player.nextChange(after: clock())
        else { return }
        let timer = Timer(timeInterval: max(0.01, next - clock()), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.step()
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
        travel = (travel / CGFloat(style.scale)).rounded() * CGFloat(style.scale)
        var walked = (paced ?? 0) + travel
        if walked >= room { walked = room; facingBack = true }
        if walked <= 0 { walked = 0; facingBack = false }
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

    private var spriteSize: CGSize? {
        guard let style, let sheet = loaded?.sheet else { return nil }
        return CGSize(width: sheet.width * style.scale, height: sheet.height * style.scale)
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
        return CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: size)
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let style, let player, let name = act?.animation,
              let frames = loaded?.frames[name], !frames.isEmpty,
              let rect = spriteFrame(), let context = NSGraphicsContext.current?.cgContext
        else { return }
        let image = frames[min(player.frame(at: clock()), frames.count - 1)]
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .none
        context.setAlpha(style.opacity)
        // The view is flipped and an image draws top-up; a sprite walking
        // back faces back.
        context.translateBy(x: facingBack ? rect.maxX : rect.minX, y: rect.maxY)
        context.scaleBy(x: facingBack ? -1 : 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    }
}
