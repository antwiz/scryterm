import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

extension TabbedPaneHost {
    /// The tab bar and a tab's panes as an image, laid out as they are on
    /// screen, `scale` pixels to a point.
    ///
    /// Each pane draws itself through the renderer and is composited at its
    /// own frame, so this needs no screen-recording permission and shows the
    /// arrangement rather than one surface.
    func captureImage(of panes: PaneContainerView, scale: CGFloat) throws -> CGImage {
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard size.width > 0, size.height > 0,
            let context = CGContext(
                data: nil,
                width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
            )
        else { throw CocoaError(.fileWriteUnknown) }

        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        /// This view is flipped and CGContext is not, so a subview's y is
        /// measured from the bottom here.
        func flipped(_ frame: CGRect) -> CGRect {
            CGRect(
                x: frame.minX * scale,
                y: (bounds.height - frame.maxY) * scale,
                width: frame.width * scale,
                height: frame.height * scale
            )
        }

        // The tab bar draws with CoreGraphics, so it can be cached into a
        // bitmap. The panes cannot: they are Metal-backed, and only the
        // renderer knows how to produce their pixels.
        if !tabBar.isHidden, tabBar.bounds.width > 0,
            let rep = tabBar.bitmapImageRepForCachingDisplay(in: tabBar.bounds)
        {
            tabBar.cacheDisplay(in: tabBar.bounds, to: rep)
            if let image = rep.cgImage {
                context.draw(image, in: flipped(tabBar.frame))
            }
        }

        for leaf in panes.tree.leaves {
            guard let view = panes.view(for: leaf) else { continue }
            let image = try view.captureImage()
            // Unfocused panes are dimmed with the view's alpha, which the
            // renderer never sees -- so the capture has to apply it, or it
            // would show every pane equally lit and disagree with the screen.
            context.setAlpha(view.alphaValue)
            // A pane's frame is relative to its container, which itself sits
            // below or beside the bar.
            let frame = view.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
            context.draw(image, in: flipped(frame))
        }
        // An editor is AppKit through and through; it draws itself, as a
        // section of the panel does.
        for editor in (panes.editorViews as [NSView]) + panes.sectionPanes {
            guard let rep = editor.bitmapImageRepForCachingDisplay(in: editor.bounds) else { continue }
            editor.cacheDisplay(in: editor.bounds, to: rep)
            guard let image = rep.cgImage else { continue }
            context.setAlpha(editor.alphaValue)
            context.draw(image, in: flipped(editor.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)))
        }
        context.setAlpha(1)

        // Attention rings, like the focus ring, are AppKit overlays the
        // renderer never sees.
        for ring in panes.visibleAttentionRings {
            guard let rep = ring.bitmapImageRepForCachingDisplay(in: ring.bounds) else { continue }
            ring.cacheDisplay(in: ring.bounds, to: rep)
            if let image = rep.cgImage {
                let frame = ring.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
                context.draw(image, in: flipped(frame))
            }
        }

        if let ring = panes.visibleFocusRing,
            let rep = ring.bitmapImageRepForCachingDisplay(in: ring.bounds)
        {
            ring.cacheDisplay(in: ring.bounds, to: rep)
            if let image = rep.cgImage {
                let frame = ring.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
                context.draw(image, in: flipped(frame))
            }
        }

        // Sprites are overlays too: each pane's, then the window's. A tab's
        // live inside the bar and were cached with it. Dividers draw their
        // own colour and ornament, and the window's frame goes over all of
        // it but the window's sprite.
        var overlays =
            (panes.visibleDividers + panes.visibleDirectoryBars + panes.visibleStatusStrips
            + panes.visibleSprites).map {
                ($0, $0.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY))
            }
        // A find bar lives inside its pane, which the renderer drew without it.
        for leaf in panes.tree.leaves {
            guard let pane = panes.view(for: leaf) else { continue }
            if let bar = pane.findBar { overlays.append((bar, convert(bar.frame, from: pane))) }
            // So is a recap card, for the moment it is up.
            if let card = pane.recapCard { overlays.append((card, convert(card.frame, from: pane))) }
        }
        for panel in [changesPanel] as [NSView] where !panel.isHidden && panel.superview != nil {
            overlays.append((panel, panel.frame))
        }
        if !ornamentFrame.isHidden { overlays.append((ornamentFrame, ornamentFrame.frame)) }
        if !windowSprite.isHidden { overlays.append((windowSprite, windowSprite.frame)) }
        if !speechBubble.isHidden { overlays.append((speechBubble, speechBubble.frame)) }
        if let palette = palette { overlays.append((palette, palette.frame)) }
        if !activityCard.isHidden { overlays.append((activityCard, activityCard.frame)) }
        for (overlay, frame) in overlays where overlay.bounds.width > 0 {
            guard let rep = overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds) else { continue }
            overlay.cacheDisplay(in: overlay.bounds, to: rep)
            if let image = rep.cgImage { context.draw(image, in: flipped(frame)) }
        }

        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
}

extension CGImage {
    func writePNG(to path: String) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw TerminalView.CaptureError.couldNotWrite(path) }
        CGImageDestinationAddImage(destination, self, nil)
        guard CGImageDestinationFinalize(destination) else { throw TerminalView.CaptureError.couldNotWrite(path) }
    }
}
