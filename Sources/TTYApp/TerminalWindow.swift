import AppKit
import CoreGraphics
import ImageIO
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import UniformTypeIdentifiers

/// A window holding a tree of terminal panes.
///
/// Still thin: it owns the window and the shortcuts, and everything about how
/// panes are arranged lives in ``PaneContainerView`` and the tree beneath it.
@MainActor
public final class TerminalWindow: NSObject, NSWindowDelegate {
    public let window: NSWindow
    public let panes: PaneContainerView

    /// The pane the keyboard is talking to.
    public var view: TerminalView {
        panes.focusedView ?? firstView
    }

    private let firstView: TerminalView

    /// Called when the window closes or the program exits, whichever is first.
    public var onClose: (() -> Void)?

    /// - Parameter makePane: builds a terminal for a new split. Called with
    ///   nothing but the need for one, so the caller decides what a new pane
    ///   runs -- the same shell, the focused pane's directory, whatever.
    public init(
        title: String,
        session: TerminalSession,
        glyphs: any GlyphProvider,
        fonts: FontStack,
        pointSize: CGFloat,
        options: TerminalRenderer.Options,
        makePane: @escaping () throws -> TerminalView
    ) throws {
        let first = try TerminalView(
            session: session,
            glyphs: glyphs,
            fonts: fonts,
            pointSize: pointSize,
            options: options
        )
        self.firstView = first
        self.panes = PaneContainerView(first: first) { _ in try makePane() }

        let size = first.fittingSize(
            columns: session.size.columns, rows: session.size.rows
        )
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentView = panes
        panes.frame = NSRect(origin: .zero, size: size)
        window.center()
        // The grid is whole cells, so a window that can be dragged to any size
        // just leaves a sliver of unused surface. Snapping to the cell size
        // keeps the padding even.
        // Only meaningful with one pane: once the window is split, a whole
        // cell in one pane is not a whole cell in another.
        window.contentResizeIncrements = first.cellSizeInPoints

        super.init()
        window.delegate = self
        window.makeFirstResponder(first)

        panes.onEmpty = { [weak self] in self?.window.close() }
    }

    // MARK: - Panes

    public func splitRight() { split(axis: .horizontal) }
    public func splitDown() { split(axis: .vertical) }

    private func split(axis: SplitTree<PaneContainerView.PaneID>.Axis) {
        panes.splitFocused(axis: axis)
        // Cell snapping only makes sense for a single pane.
        window.contentResizeIncrements = panes.paneCount == 1
            ? view.cellSizeInPoints
            : NSSize(width: 1, height: 1)
    }

    public func closeFocusedPane() { panes.closeFocused() }

    public func moveFocus(_ direction: SplitTree<PaneContainerView.PaneID>.Direction) {
        panes.moveFocus(direction)
    }

    public func cycleFocus(reversed: Bool = false) { panes.cycleFocus(reversed: reversed) }

    /// Writes a PNG of the window's panes, laid out as they are on screen.
    ///
    /// Each pane draws itself through the renderer and is composited at its
    /// own frame, so this needs no screen-recording permission and shows the
    /// arrangement rather than one surface.
    public func capturePNG(to path: String) throws {
        let scale = window.backingScaleFactor
        let size = CGSize(
            width: panes.bounds.width * scale, height: panes.bounds.height * scale
        )
        guard size.width > 0, size.height > 0,
              let context = CGContext(
                data: nil,
                width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { throw TerminalView.CaptureError.couldNotWrite(path) }

        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        for leaf in panes.tree.leaves {
            guard let view = panes.view(for: leaf) else { continue }
            let image = try view.captureImage()
            // Unfocused panes are dimmed with the view's alpha, which the
            // renderer never sees -- so the capture has to apply it, or it
            // would show every pane equally lit and disagree with the screen.
            context.setAlpha(view.alphaValue)
            // The container is flipped; CGContext is not, so a pane's y is
            // measured from the bottom here.
            let frame = view.frame
            context.draw(image, in: CGRect(
                x: frame.minX * scale,
                y: (panes.bounds.height - frame.maxY) * scale,
                width: frame.width * scale,
                height: frame.height * scale
            ))
        }

        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL,
                UTType.png.identifier as CFString, 1, nil
              )
        else { throw TerminalView.CaptureError.couldNotWrite(path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TerminalView.CaptureError.couldNotWrite(path)
        }
    }

    public func apply(_ theme: ResolvedTheme) {
        panes.apply(theme)
        window.title = theme.name
    }

    public func show() {
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        for leaf in panes.tree.leaves {
            panes.view(for: leaf)?.session.terminate()
        }
        onClose?()
    }
}
