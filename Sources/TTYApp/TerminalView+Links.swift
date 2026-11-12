import AppKit
import TTYVT

/// Cmd-click on a link opens it; holding Command over one shows a hand.
extension TerminalView {
    /// The link at a point in the window: an OSC 8 link on that cell, else a
    /// URL printed in that row.
    func link(atWindowPoint point: NSPoint) -> URL? {
        let cell = cell(atWindowPoint: point)
        let columns = session.size.columns
        return session.withTerminal { terminal -> URL? in
            if let uri = terminal.hyperlink(column: cell.column, row: cell.row) {
                return URL(string: uri)
            }
            let row = terminal.rowText(row: cell.row, columns: columns)
            return Links.detect(in: row, at: cell.column)?.url
        }
    }

    /// Opens the link under a Cmd-click, if there is one it is safe to open.
    /// True when the click was spent on it.
    func openLink(at point: NSPoint, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.contains(.command),
            let url = link(atWindowPoint: point),
            Links.isSafeToOpen(url)
        else { return false }
        switch Links.opening(url) {
        case .open: NSWorkspace.shared.open(url)
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        return true
    }

    /// A hand over a link while Command is held. Only on a change: setting the
    /// pointer on every move would also force it over the find bar's buttons.
    func updatePointer(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        let overLink =
            modifiers.contains(.command)
            && link(atWindowPoint: point).map(Links.isSafeToOpen) == true
        guard overLink != showsLinkPointer else { return }
        showsLinkPointer = overLink
        (overLink ? NSCursor.pointingHand : NSCursor.iBeam).set()
    }
}
