import AppKit
import TTYPty
import TTYRender
import TTYSession

/// A window holding one terminal.
///
/// Deliberately thin. Panes, tabs and the window chrome that makes this a
/// themeable UI all belong above this, and none of it should require reaching
/// into the surface -- the view owns pixels inside its bounds and nothing else.
@MainActor
public final class TerminalWindow: NSObject, NSWindowDelegate {
    public let window: NSWindow
    public let view: TerminalView

    /// Called when the window closes or the program exits, whichever is first.
    public var onClose: (() -> Void)?

    public init(
        title: String,
        session: TerminalSession,
        fonts: FontStack,
        pointSize: CGFloat,
        options: TerminalRenderer.Options
    ) throws {
        self.view = try TerminalView(
            session: session,
            fonts: fonts,
            pointSize: pointSize,
            options: options
        )

        let size = view.fittingSize(
            columns: session.size.columns, rows: session.size.rows
        )
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentView = view
        window.center()
        // The grid is whole cells, so a window that can be dragged to any size
        // just leaves a sliver of unused surface. Snapping to the cell size
        // keeps the padding even.
        window.contentResizeIncrements = NSSize(
            width: Double(fonts.metrics.cellWidth) / fonts.scale,
            height: Double(fonts.metrics.cellHeight) / fonts.scale
        )

        super.init()
        window.delegate = self
        window.makeFirstResponder(view)
    }

    public func show() {
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        view.session.terminate()
        onClose?()
    }
}
