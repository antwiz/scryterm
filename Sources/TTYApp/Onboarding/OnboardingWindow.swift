import AppKit
import SwiftUI
import TTYPty
import TTYTheme

/// Keeps the keyboard with the controls. A tab host gives its focused pane
/// the keyboard whenever it is laid out or shown, as it should in a terminal
/// window; here that pane would swallow Return and Escape.
private final class OnboardingWindow: NSWindow {
    weak var controls: NSView?
    weak var preview: NSView?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView, let preview, view.isDescendant(of: preview) else {
            return super.makeFirstResponder(responder)
        }
        return super.makeFirstResponder(controls)
    }
}

/// The first window a new user sees: a few choices beside a live preview,
/// which then becomes their terminal.
///
/// Three layers, back to front: the pixel field, the preview, and the
/// controls. The controls are one transparent SwiftUI view over the whole
/// window, which is also what keeps clicks from the preview's panes;
/// ``OnboardingWindow`` keeps the keyboard from them.
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    public let window: NSWindow
    /// Called as onboarding ends, to open the terminal window it turns into.
    /// Nil when there is one already, and onboarding just closes.
    public var openTerminal: (() -> NSWindow?)?
    /// Called once the window has gone.
    public var onClose: (() -> Void)?

    let model: OnboardingModel
    private let field: PixelFieldView
    private let preview: OnboardingPreview
    private let controls: NSHostingView<OnboardingView>
    private var isEnding = false

    static let size = NSSize(width: 1080, height: 680)
    /// Wider than the room beside the controls: it runs off the window's
    /// edge, which gives its panes a real width and says it goes on.
    private static let previewSize = NSSize(width: 700, height: 500)

    private var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// - Parameters:
    ///   - theme: the theme on screen now.
    ///   - makePane: builds the preview's panes, as the app builds its own.
    public init(
        settings: SettingsModel, theme: ResolvedTheme, step: OnboardingStep = .welcome,
        makePane: @MainActor (PtyProcess.Configuration) throws -> TerminalView
    ) throws {
        model = OnboardingModel(settings: settings, theme: theme, step: step)
        field = PixelFieldView(look: model.look)
        preview = try OnboardingPreview(makePane: makePane)
        controls = NSHostingView(rootView: OnboardingView(model: model, settings: settings))
        let window = OnboardingWindow(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.controls = controls
        window.preview = preview
        self.window = window
        super.init()

        window.title = "Welcome to Scry"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self

        let content = NSView(frame: NSRect(origin: .zero, size: Self.size))
        content.wantsLayer = true
        window.contentView = content
        field.frame = content.bounds
        field.autoresizingMask = [.width, .height]
        controls.frame = content.bounds
        controls.autoresizingMask = [.width, .height]
        // The window's size is its own, not what the controls would like.
        controls.sizingOptions = []
        controls.safeAreaRegions = []
        for layer in [field, preview, controls] { content.addSubview(layer) }
        window.initialFirstResponder = controls
        _ = window.makeFirstResponder(controls)
        placePreview(for: step)
        apply(theme)
        window.center()

        model.onMove = { [weak self] in self?.moved() }
        model.onFinish = { [weak self] in self?.end() }
    }

    public func present() {
        window.makeKeyAndOrderFront(nil)
        // The window arrives with the page plain, and the first wave lights
        // it, from behind the icon.
        guard model.step == .welcome, !reducesMotion else { return }
        field.send(to: .init(model.look, strength: 0), from: .zero)
        field.send(to: .init(model.look), from: CGPoint(x: Self.size.width / 2, y: Self.size.height * 0.68))
    }

    /// Takes up a theme: the app's, each time a choice here or an edit
    /// anywhere else changes it.
    public func apply(_ theme: ResolvedTheme) {
        let look = OnboardingLook(theme)
        preview.apply(theme, look: look)
        model.readMarks(of: theme)
        window.backgroundColor = look.page.appKit
        window.appearance = NSAppearance(named: look.isDark ? .darkAqua : .aqua)
        guard look != model.look else { return }
        model.look = look
        field.send(to: .init(look), from: wavePoint)
    }

    /// Where a wave starts: the pointer, when it is what made the choice,
    /// else the middle of the preview, which is what changed.
    private var wavePoint: CGPoint {
        let pointer = window.mouseLocationOutsideOfEventStream
        let clicked = [.leftMouseUp, .leftMouseDown].contains(NSApp.currentEvent?.type)
        if clicked, field.bounds.contains(pointer) { return pointer }
        return CGPoint(x: preview.frame.midX, y: preview.frame.midY)
    }

    // MARK: - The preview

    private func previewFrame(for step: OnboardingStep) -> NSRect {
        let beside = OnboardingView.margin + OnboardingView.column + 48
        let x = step == .welcome ? Self.size.width + 60 : beside
        return NSRect(
            origin: NSPoint(x: x, y: (Self.size.height - Self.previewSize.height) / 2), size: Self.previewSize)
    }

    private func placePreview(for step: OnboardingStep) {
        preview.frame = previewFrame(for: step)
        preview.alphaValue = step == .welcome ? 0 : 1
    }

    private func moved() {
        field.send(to: .init(model.look), from: wavePoint)
        guard !reducesMotion else { return placePreview(for: model.step) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            preview.animator().setFrameOrigin(previewFrame(for: model.step).origin)
            preview.animator().alphaValue = model.step == .welcome ? 0 : 1
        }
    }

    // MARK: - Leaving

    /// Turns into the terminal: the controls and the preview fade, the page
    /// clears, and the plain window that is left grows into the frame of the
    /// terminal window waiting under it.
    private func end() {
        guard !isEnding else { return }
        isEnding = true
        model.isLeaving = true
        guard let terminal = openTerminal?() else { return close() }
        guard !reducesMotion else {
            close()
            terminal.makeKeyAndOrderFront(nil)
            return
        }
        terminal.alphaValue = 0
        window.order(.above, relativeTo: terminal.windowNumber)
        field.send(to: .init(model.look, strength: 0), from: wavePoint)
        Task { @MainActor in
            await animate(0.28) { self.preview.animator().alphaValue = 0 }
            // Long enough for the wave to have cleared the far corner.
            try? await Task.sleep(for: .milliseconds(420))
            await animate(0.4) { self.window.animator().setFrame(terminal.frame, display: true) }
            terminal.alphaValue = 1
            await animate(0.22) { self.window.animator().alphaValue = 0 }
            close()
            terminal.makeKeyAndOrderFront(nil)
        }
    }

    private func animate(_ duration: TimeInterval, _ changes: () -> Void) async {
        await withCheckedContinuation { continuation in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                changes()
            } completionHandler: {
                continuation.resume()
            }
        }
    }

    public func close() {
        isEnding = true
        window.close()
    }

    /// The close button leaves as Skip does, keeping what was chosen.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isEnding else { return true }
        end()
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        preview.stop()
        onClose?()
    }

    // MARK: - Capture

    /// Writes the window as a PNG: its three layers, each drawn its own way.
    public func capturePNG(to path: String) throws {
        let scale: CGFloat = 2
        let size = Self.size
        guard
            let context = CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .none
        if let image = field.image() { context.draw(image, in: field.frame) }
        if preview.alphaValue > 0, let image = try preview.captureImage(scale: scale) {
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -14 * scale), blur: 60,
                color: CGColor(gray: 0, alpha: model.look.isDark ? 0.55 : 0.25))
            let shape = CGPath(roundedRect: preview.frame, cornerWidth: 11, cornerHeight: 11, transform: nil)
            context.setFillColor(model.look.page.appKit.cgColor)
            context.addPath(shape)
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(shape)
            context.clip()
            context.draw(image, in: preview.frame)
            context.restoreGState()
        }
        guard let rep = controls.bitmapImageRepForCachingDisplay(in: controls.bounds) else {
            throw CocoaError(.fileWriteUnknown)
        }
        controls.cacheDisplay(in: controls.bounds, to: rep)
        if let image = rep.cgImage { context.draw(image, in: controls.frame) }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        try image.writePNG(to: path)
    }
}
