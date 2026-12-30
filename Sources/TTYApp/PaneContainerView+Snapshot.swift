import AppKit

extension PaneContainerView {
    /// A small picture of one pane, or of them all, for carrying about. Each
    /// terminal draws itself through the renderer, as a capture does.
    func snapshot(of id: PaneID?, fitting limit: CGSize, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        let area = id.flatMap { id in paneFrames.first { $0.id == id }?.frame } ?? bounds
        guard area.width > 0, area.height > 0 else { return nil }
        let shrink = min(1, limit.width / area.width, limit.height / area.height)
        let size = CGSize(width: (area.width * shrink).rounded(), height: (area.height * shrink).rounded())
        // Twice over, since it is first seen near the pane's own size.
        let pixels = shrink * scale * 2
        guard
            let context = CGContext(
                data: nil, width: max(1, Int(area.width * pixels)), height: max(1, Int(area.height * pixels)),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        if let paper = theme?.background {
            context.setFillColor(Self.nsColor(paper).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        }
        func draw(_ image: CGImage?, at frame: CGRect) {
            guard let image else { return }
            context.draw(
                image,
                in: CGRect(
                    x: (frame.minX - area.minX) * pixels, y: (area.maxY - frame.maxY) * pixels,
                    width: frame.width * pixels, height: frame.height * pixels))
        }
        for view in terminalViews where area.intersects(view.frame) {
            draw(try? view.captureImage(), at: view.frame)
        }
        for view in (editorViews as [NSView]) + sectionPanes + visibleDirectoryBars + visibleDividers
        where area.intersects(view.frame) {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            draw(rep.cgImage, at: view.frame)
        }
        return context.makeImage().map { ($0, size) }
    }
}
