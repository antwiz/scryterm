import AppKit
import Foundation
import CoreGraphics
import ImageIO
import Metal
import QuartzCore
import UniformTypeIdentifiers
import TTYPty
import TTYRender
import TTYSession
import TTYVT

/// A live terminal surface: a Metal layer, a display link, and keyboard input.
///
/// The frame loop is demand-driven rather than free-running. A terminal is
/// idle almost all the time, and a pane redrawing at the display's rate while
/// nothing changes is pure battery drain. Here a frame is drawn when output has arrived, when
/// an effect is still animating, or when something structural changed.
@MainActor
public final class TerminalView: NSView {
    public let session: TerminalSession
    public private(set) var renderer: TerminalRenderer
    private let renderState: RenderState
    private let keyEncoder: KeyEncoder
    private let mouseEncoder: MouseEncoder
    /// Fractional scroll accumulated from a trackpad, which delivers motion
    /// in pixels rather than lines.
    private var scrollAccumulator: CGFloat = 0

    private var displayLink: CADisplayLink?
    /// Where glyphs come from. Kept alongside ``fonts`` because a bitmap or
    /// pixelized provider is not the CoreText stack and must survive a
    /// scale-factor rebuild unchanged.
    private var glyphs: any GlyphProvider
    private var fonts: FontStack
    private let pointSize: CGFloat

    /// Set from the pty's read queue when output has been applied, cleared on
    /// the main thread when a frame is drawn.
    private let outputPending = Flag()
    /// When the last content change happened, so effects can keep animating
    /// for their own duration after the terminal goes quiet.
    private var lastChange = Date.distantPast
    private var needsRedraw = true

    /// How long to keep drawing after the last change when effects are on.
    /// Past this the recency term has decayed to nothing and there is nothing
    /// left to animate.
    private var effectTail: TimeInterval {
        guard renderer.options.effectsEnabled, renderer.options.glowStrength > 0
        else { return 0 }
        // exp(-decay * t) below ~1/255 is invisible at 8-bit colour.
        return TimeInterval(5.6 / max(0.1, renderer.options.glowDecay))
    }

    private var metalLayer: CAMetalLayer {
        layer as! CAMetalLayer
    }

    /// Device pixels per point for the display this view is on.
    ///
    /// Not the font stack's scale: those agree for an outline font rasterized
    /// for Retina, but a bitmap or pixelized provider rasterizes at 1x on
    /// purpose and is magnified afterwards. Using the font's scale to convert
    /// points then sizes the window as if the display were 1x, and the grid
    /// comes out twice as wide as asked for.
    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    public init(
        session: TerminalSession,
        glyphs: any GlyphProvider,
        fonts: FontStack,
        pointSize: CGFloat,
        options: TerminalRenderer.Options
    ) throws {
        self.session = session
        self.fonts = fonts
        self.pointSize = pointSize
        self.glyphs = glyphs
        self.renderer = try TerminalRenderer(glyphs: glyphs, options: options)
        self.renderState = try RenderState()
        self.keyEncoder = try KeyEncoder()
        self.mouseEncoder = try MouseEncoder()

        let surface = renderer.surfaceSize(
            columns: session.size.columns, rows: session.size.rows
        )
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        super.init(frame: NSRect(
            x: 0, y: 0,
            width: Double(surface.width) / scale,
            height: Double(surface.height) / scale
        ))

        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize

        let pending = outputPending
        session.setOutputAppliedHandler { pending.set() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: - Layer

    public override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = renderer.device
        layer.pixelFormat = .bgra8Unorm
        // We only ever write the drawable, never read it back, which lets
        // Metal skip preserving its contents between frames.
        layer.framebufferOnly = true
        layer.isOpaque = true
        return layer
    }

    public override var wantsUpdateLayer: Bool { true }
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            displayLink?.invalidate()
            displayLink = nil
            return
        }
        updateScaleFactor()
        synchronizeSize()

        // CADisplayLink from the view, so the cadence follows whichever
        // display the window is actually on.
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScaleFactor()
    }

    /// Rebuilds the font stack and renderer when the window moves between
    /// displays with different scale factors. Glyphs are rasterized at device
    /// pixels, so a stale atlas would be visibly soft on a Retina display and
    /// chunky going the other way.
    ///
    /// Only applies when glyphs come from the CoreText stack. A bitmap font
    /// has one true size -- re-rasterizing it for a Retina display is exactly
    /// the blurry enlargement pixel art exists to avoid.
    private func updateScaleFactor() {
        guard let window else { return }
        let scale = window.backingScaleFactor
        metalLayer.contentsScale = scale
        guard glyphs === fonts, scale != fonts.scale else { return }

        do {
            let rebuilt = FontStack(
                families: [fonts.familyName], pointSize: pointSize, scale: scale
            )
            let rebuiltRenderer = try TerminalRenderer(
                glyphs: rebuilt, options: renderer.options
            )
            fonts = rebuilt
            glyphs = rebuilt
            renderer = rebuiltRenderer
            synchronizeSize()
        } catch {
            // Keep the old renderer; a wrong scale factor is much better than
            // no terminal.
            NSLog("could not rebuild the renderer for scale \(scale): \(error)")
        }
    }

    // MARK: - Sizing

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        synchronizeSize()
    }

    /// Matches the drawable, the terminal and the tty to the view's size.
    private func synchronizeSize() {
        guard window != nil else { return }
        let scale = backingScale
        let pixelWidth = max(1, Int((bounds.width * scale).rounded()))
        let pixelHeight = max(1, Int((bounds.height * scale).rounded()))

        let drawableSize = CGSize(width: pixelWidth, height: pixelHeight)
        if metalLayer.drawableSize != drawableSize {
            metalLayer.drawableSize = drawableSize
        }

        let grid = renderer.gridSize(width: pixelWidth, height: pixelHeight)
        let metrics = glyphs.metrics
        let size = PtySize(
            columns: grid.columns,
            rows: grid.rows,
            cellWidthPx: metrics.cellWidth,
            cellHeightPx: metrics.cellHeight
        )
        if session.size != size {
            do {
                try session.resize(
                    size,
                    cellWidthPx: metrics.cellWidth,
                    cellHeightPx: metrics.cellHeight
                )
            } catch {
                NSLog("resize failed: \(error)")
            }
        }
        needsRedraw = true
    }

    /// The window size that exactly fits the current grid, in points.
    public func fittingSize(columns: Int, rows: Int) -> NSSize {
        let surface = renderer.surfaceSize(columns: columns, rows: rows)
        return NSSize(
            width: Double(surface.width) / backingScale,
            height: Double(surface.height) / backingScale
        )
    }

    /// One cell's size in points, which is what the window snaps resizes to.
    public var cellSizeInPoints: NSSize {
        let cell = renderer.scaledCellSize
        return NSSize(
            width: Double(cell.width) / backingScale,
            height: Double(cell.height) / backingScale
        )
    }

    // MARK: - Frame loop

    @objc private func tick() {
        let hadOutput = outputPending.takeIfSet()
        if hadOutput { lastChange = Date() }

        let animating = Date().timeIntervalSince(lastChange) < effectTail
        guard hadOutput || needsRedraw || animating else { return }
        needsRedraw = false

        do {
            // The only part that needs the terminal. The pty's reader is
            // blocked for exactly this long.
            try session.withTerminal { try renderState.beginUpdate(from: $0) }
            try renderState.endUpdate()

            guard let drawable = metalLayer.nextDrawable() else { return }
            try renderer.draw(renderState, into: drawable.texture, drawable: drawable)
            try renderState.markClean()
        } catch {
            NSLog("frame failed: \(error)")
        }
    }

    // MARK: - Input

    public override func keyDown(with event: NSEvent) {
        handle(event, action: event.isARepeat ? .repeatKey : .press)
    }

    public override func keyUp(with event: NSEvent) {
        // Only reaches the program under the Kitty keyboard protocol; the
        // encoder returns nothing otherwise.
        handle(event, action: .release)
    }

    /// Encodes one key event and sends it to the program.
    ///
    /// Public so the input path can be exercised without a window: a test can
    /// synthesize an NSEvent and assert what the program received, which is
    /// the only way to check this end to end short of driving a real keyboard.
    @discardableResult
    public func handle(_ event: NSEvent, action: KeyEncoder.Action) -> Bool {
        // Command combinations belong to the app's menus, not the terminal.
        guard !event.modifierFlags.contains(.command) else { return false }

        // Sync inside the lock: a program can switch application cursor mode
        // between one keystroke and the next, and the encoding depends on it.
        let bytes: [UInt8]? = session.withTerminal { terminal in
            keyEncoder.sync(with: terminal)
            return keyEncoder.encode(event, action: action)
        }
        guard let bytes, !bytes.isEmpty else { return false }

        do {
            // Straight to the pty. The program decides what gets echoed --
            // painting keystrokes locally is how a terminal shows text that a
            // password prompt meant to hide.
            try session.send(bytes)
            return true
        } catch {
            NSLog("could not send input: \(error)")
            return false
        }
    }

    /// Renders the current terminal contents to an image, offscreen.
    ///
    /// Not a screen capture: the app draws itself with the same renderer the
    /// window uses, so this works with no screen-recording permission and
    /// captures exactly the surface rather than whatever is composited over it.
    public func captureImage() throws -> CGImage {
        try session.withTerminal { try renderState.beginUpdate(from: $0) }
        try renderState.endUpdate()
        return try renderer.renderImage(renderState)
    }

    /// Writes ``captureImage()`` to a PNG.
    public func capturePNG(to path: String) throws {
        let image = try captureImage()
        let url = URL(fileURLWithPath: path)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { throw CaptureError.couldNotWrite(path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.couldNotWrite(path)
        }
    }

    public enum CaptureError: Error {
        case couldNotWrite(String)
    }

    // MARK: - Mouse

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        sendMouse(event, action: .press, button: .left)
    }

    public override func mouseDragged(with event: NSEvent) {
        sendMouse(event, action: .motion, button: .left)
    }

    public override func mouseUp(with event: NSEvent) {
        sendMouse(event, action: .release, button: .left)
    }

    public override func rightMouseDown(with event: NSEvent) {
        sendMouse(event, action: .press, button: .right)
    }

    public override func rightMouseUp(with event: NSEvent) {
        sendMouse(event, action: .release, button: .right)
    }

    public override func otherMouseDown(with event: NSEvent) {
        sendMouse(event, action: .press, button: .middle)
    }

    public override func otherMouseUp(with event: NSEvent) {
        sendMouse(event, action: .release, button: .middle)
    }

    public override func scrollWheel(with event: NSEvent) {
        // A trackpad reports pixels; a wheel reports lines. Accumulate either
        // way and act on whole lines, so a slow trackpad drag still scrolls
        // smoothly rather than not at all.
        let delta: CGFloat = event.hasPreciseScrollingDeltas
            ? event.scrollingDeltaY / max(1, CGFloat(renderer.scaledCellSize.height) / backingScale)
            : event.scrollingDeltaY
        scrollAccumulator += delta

        let lines = Int(scrollAccumulator.rounded(.towardZero))
        guard lines != 0 else { return }
        scrollAccumulator -= CGFloat(lines)

        let handled = session.withTerminal { terminal -> Bool in
            // A program that asked for mouse events owns the wheel: that is
            // how vim scrolls its own buffer rather than the scrollback.
            if terminal.isMouseTrackingEnabled {
                mouseEncoder.sync(with: terminal)
                syncMouseGeometry()
                let button: MouseEncoder.Button = lines > 0 ? .scrollUp : .scrollDown
                var bytes: [UInt8] = []
                for _ in 0..<abs(lines) {
                    guard let encoded = mouseEncoder.encode(
                        action: .press,
                        button: button,
                        position: surfacePosition(of: event),
                        modifiers: event.modifierFlags
                    ) else { break }
                    bytes += encoded
                }
                guard !bytes.isEmpty else { return true }
                try? session.send(bytes)
                return true
            }

            // The alternate screen has no scrollback, so a wheel there is
            // conventionally translated into arrow keys for pagers like less
            // that never asked for mouse events.
            if terminal.isAlternateScreen {
                let sequence = lines > 0 ? "\u{1b}[A" : "\u{1b}[B"
                let repeated = String(repeating: sequence, count: min(abs(lines), 10))
                try? session.send(repeated)
                return true
            }

            terminal.scrollViewport(.delta(-lines))
            return false
        }

        // Scrolling the viewport changes what is visible without any output
        // arriving, so the frame loop has to be told.
        if !handled { needsRedraw = true }
    }

    /// An event's location in raw surface pixels.
    ///
    /// Just points to device pixels: padding and cell size are the encoder's
    /// business, and it is given the magnified geometry so this needs no
    /// further conversion.
    private func surfacePosition(of event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x * backingScale, y: local.y * backingScale)
    }

    /// Hands the mouse encoder the geometry it converts positions against.
    private func syncMouseGeometry() {
        let cell = renderer.scaledCellSize
        mouseEncoder.setSurfaceGeometry(
            screenWidth: Int(metalLayer.drawableSize.width),
            screenHeight: Int(metalLayer.drawableSize.height),
            cellWidth: cell.width,
            cellHeight: cell.height,
            padding: renderer.options.padding
        )
    }

    private func sendMouse(_ event: NSEvent, action: MouseEncoder.Action, button: MouseEncoder.Button?) {
        let bytes: [UInt8]? = session.withTerminal { terminal in
            // Without tracking the program wants nothing, and these events
            // will drive selection instead once that exists.
            guard terminal.isMouseTrackingEnabled else { return nil }
            mouseEncoder.sync(with: terminal)
            syncMouseGeometry()
            return mouseEncoder.encode(
                action: action,
                button: button,
                position: surfacePosition(of: event),
                modifiers: event.modifierFlags
            )
        }
        guard let bytes, !bytes.isEmpty else { return }
        try? session.send(bytes)
    }
}

/// A one-shot flag settable from any thread.
///
/// The pty's read queue sets it; the display link clears it. An actor would
/// need an await on the render path, and this carries no data -- only "there
/// is something to draw".
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    /// Returns true if the flag was set, and clears it.
    func takeIfSet() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard value else { return false }
        value = false
        return true
    }
}
