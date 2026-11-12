import AppKit

/// A terminal that drops from the top of the screen on a hotkey and goes
/// back up on the next, or when you click away.
///
/// Its panes keep running while it is hidden, like a background tab's: the
/// point is to find the same shell where you left it. It shows on the screen
/// the mouse is on, across the full width below the menu bar, and gives focus
/// back to whatever app had it when it hides.
@MainActor
public final class QuickTerminal {
    public let terminal: TerminalWindow
    /// How much of the screen's height it takes.
    public var heightFraction: CGFloat = 0.4
    /// Hide when another window, or another app, takes focus.
    public var hidesOnDeactivate = true

    /// The app that was frontmost before it showed, to hand focus back to.
    private var previous: NSRunningApplication?
    private var resignObserver: NSObjectProtocol?
    private(set) var isShown = false

    public init(terminal: TerminalWindow) {
        self.terminal = terminal
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: terminal.window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // A sheet asking to close a program is the panel's own.
                guard let self, self.hidesOnDeactivate, self.terminal.window.attachedSheet == nil else { return }
                self.hide(returningFocus: false)
            }
        }
    }

    public func toggle() {
        if isShown { hide() } else { show() }
    }

    public func show() {
        guard !isShown else { return }
        isShown = true
        let screen = Self.screenWithMouse() ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let target = Self.frame(in: visible, heightFraction: heightFraction)

        let frontmost = NSWorkspace.shared.frontmostApplication
        previous = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost

        let window = terminal.window
        window.setFrame(target.offsetBy(dx: 0, dy: target.height), display: false)
        window.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(target, display: true)
            window.animator().alphaValue = 1
        }
    }

    /// - Parameter returningFocus: hand focus back to the app that had it.
    ///   Not when hiding because something else took focus: that something
    ///   is where the user went.
    public func hide(returningFocus: Bool = true) {
        guard isShown else { return }
        isShown = false
        let window = terminal.window
        let previous = returningFocus ? self.previous : nil
        self.previous = nil
        let away = window.frame.offsetBy(dx: 0, dy: window.frame.height)
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = Self.duration
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                window.animator().setFrame(away, display: true)
                window.animator().alphaValue = 0
            },
            completionHandler: {
                MainActor.assumeIsolated {
                    // Shown again while sliding away: leave it be.
                    guard !self.isShown else { return }
                    window.orderOut(nil)
                    previous?.activate()
                }
            })
    }

    private static let duration: TimeInterval = 0.18

    /// Across the full width of `visible`, `heightFraction` of its height,
    /// hanging from its top: the menu bar stays visible above it.
    nonisolated static func frame(in visible: NSRect, heightFraction: CGFloat) -> NSRect {
        let height = (visible.height * min(max(heightFraction, 0.1), 1)).rounded()
        return NSRect(x: visible.minX, y: visible.maxY - height, width: visible.width, height: height)
    }

    private static func screenWithMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }
}

/// The quick terminal's window: no title bar, over other apps' windows, on
/// every Space and over full-screen apps, and able to take the keyboard
/// though it has no title bar to click.
final class QuickTerminalPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        hasShadow = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
