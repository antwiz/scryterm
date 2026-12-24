import AppKit
import TTYTheme

/// Sections in windows of their own.
extension ChangesView {
    /// Whether a section has something to show; Files always does.
    func hasContent(_ section: Section) -> Bool {
        switch section {
        case .files: true
        case .changes: controller.root != nil
        default: bodies[section]?.hasContent == true
        }
    }

    /// Moves a section out of the panel into a window, or brings its window
    /// forward.
    func separate(_ section: Section) {
        guard canSeparate else { return }
        if let window = windows[section] { return window.bringForward() }
        let start = screenRect(of: section)
        let view: NSView
        switch section {
        case .files: view = files
        case .changes: view = changesAlone()
        default:
            guard let body = bodies[section] else { return }
            view = body.view
        }
        let window = SectionWindow(section, view: view, owner: self)
        windows[section] = window
        sectionsChanged()
        onSeparated?()
        window.open(from: start, theme: themeStorage ?? .defaults)
    }

    /// Closes a section's window, which puts it back in the panel.
    func putBack(_ section: Section) { windows[section]?.panel.close() }

    func toggleWindow(of section: Section) {
        if windows[section] == nil { separate(section) } else { putBack(section) }
    }

    func putAllBack() { for section in windows.keys { putBack(section) } }

    /// Called as a section's window closes, however it was closed.
    func windowClosed(_ section: Section) {
        guard let window = windows.removeValue(forKey: section) else { return }
        // Changes are drawn by the panel itself; its window had a view of
        // its own over the same snapshot.
        if section == .changes { window.view.removeFromSuperview() } else { addSubview(window.view) }
        sectionsChanged()
    }

    func refreshWindows() { for window in windows.values { window.refresh() } }

    /// Where a section is on screen, header and all, if it is.
    private func screenRect(of section: Section) -> CGRect? {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor,
            var rect = headerRects.first(where: { $0.section == section })?.rect
        else { return nil }
        let body: CGRect? =
            switch section {
            case .files: files.isHidden ? nil : files.frame
            case .changes: changesBody.height > 0 ? changesBody : nil
            default: bodies[section].flatMap { $0.view.isHidden ? nil : $0.view.frame }
            }
        if let body { rect = rect.union(body) }
        return window.convertToScreen(convert(rect, to: nil))
    }
}
