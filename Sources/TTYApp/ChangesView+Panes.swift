import AppKit
import TTYAttention

/// Sections as panes of their own beside the terminals.
extension ChangesView {
    /// Whether a section has something to show; Files always does.
    func hasContent(_ section: Section) -> Bool {
        switch section {
        case .files: true
        case .changes: controller.root != nil
        default: bodies[section]?.hasContent == true
        }
    }

    /// Moves a section out of the panel into a pane, or brings forward the
    /// tab its pane is in.
    func separate(_ section: Section) {
        if let pane = separated[section] {
            onReveal?(pane)
            return
        }
        let start = rect(of: section)
        let picture = start.flatMap(picture(of:))
        guard let pane = lift(section) else { return }
        onSeparate?(pane, start, picture)
    }

    /// Takes a section out of the panel as a pane, for whoever asked to
    /// place it.
    func lift(_ section: Section) -> SectionPane? {
        guard separated[section] == nil else { return nil }
        let content: NSView
        switch section {
        case .files: content = files
        case .changes: content = changesAlone()
        default:
            guard let body = bodies[section] else { return nil }
            content = body.view
        }
        let pane = SectionPane(section, content: content, owner: self)
        separated[section] = pane
        sectionsChanged()
        return pane
    }

    /// Closes a section's pane, which puts it back in the panel.
    func putBack(_ section: Section) {
        guard let pane = separated.removeValue(forKey: section) else { return }
        (pane.superview as? PaneContainerView)?.remove(pane)
        pane.removeFromSuperview()
        // Changes are drawn by the panel itself; its pane had a view of its
        // own over the same snapshot.
        if section == .changes { pane.content.removeFromSuperview() } else { addSubview(pane.content) }
        sectionsChanged()
        onPutBack?()
    }

    func togglePane(of section: Section) {
        if separated[section] == nil { separate(section) } else { putBack(section) }
    }

    func putAllBack() { for section in separated.keys { putBack(section) } }

    func refreshPanes() { for pane in separated.values { pane.refresh() } }

    /// The folder a section is about, for a header away from the panel's
    /// own, which names it for all of them.
    func folderName(for section: Section) -> String? {
        guard section == .files || section == .changes else { return nil }
        return (controller.root ?? files.root).map { Untrusted.text(($0 as NSString).lastPathComponent, limit: 60) }
    }

    /// Where a section is in the panel, header and all, if it can be seen.
    func rect(of section: Section) -> CGRect? {
        guard window != nil, !isHiddenOrHasHiddenAncestor,
            let header = headerRects.first(where: { $0.section == section })?.rect
        else { return nil }
        let body: CGRect? =
            switch section {
            case .files: files.isHidden ? nil : files.frame
            case .changes: changesBody.height > 0 ? changesBody : nil
            default: bodies[section].flatMap { $0.view.isHidden ? nil : $0.view.frame }
            }
        return body.map(header.union) ?? header
    }

    func picture(of rect: CGRect) -> CGImage? {
        guard let rep = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: rep)
        return rep.cgImage
    }
}
