import AppKit
import TTYEditor
import TTYVT

/// Cmd-click on a link opens it; holding Command over one shows a hand.
extension TerminalView {
    /// What a Cmd-click would follow.
    enum LinkTarget: Equatable {
        case url(URL)
        /// A file, from a `file:` link or a path printed in the row, and
        /// the line it names if it names one.
        case file(URL, FileLocation?)
    }

    /// The link at a point in the window: an OSC 8 link on that cell, else a
    /// URL printed in that row, else a path to a file that exists.
    func link(atWindowPoint point: NSPoint) -> LinkTarget? {
        let cell = cell(atWindowPoint: point)
        let columns = session.size.columns
        enum Found {
            case url(URL)
            case path(FileLocation)
        }
        let found = session.withTerminal { terminal -> Found? in
            if let uri = terminal.hyperlink(column: cell.column, row: cell.row) {
                return URL(string: uri).map(Found.url)
            }
            let row = terminal.rowText(row: cell.row, columns: columns)
            if let url = Links.detect(in: row, at: cell.column)?.url { return .url(url) }
            return Links.detectFile(in: row, at: cell.column).map { .path($0.location) }
        }
        switch found {
        case .url(let url)?:
            return url.isFileURL ? .file(URL(fileURLWithPath: url.path), FileLocation.from(fileURL: url)) : .url(url)
        case .path(let location)?:
            // Outside the lock: the directory and the disk are asked here.
            guard let url = Links.resolve(location, in: currentDirectory) else { return nil }
            return .file(url, location)
        case nil:
            return nil
        }
    }

    /// Opens the link under a Cmd-click, if there is one it is safe to open.
    /// True when the click was spent on it.
    func openLink(at point: NSPoint, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.contains(.command), let target = link(atWindowPoint: point) else { return false }
        switch target {
        case .url(let url):
            guard Links.isSafeToOpen(url) else { return false }
            NSWorkspace.shared.open(url)
        case .file(let url, let location):
            // The editor opens a file as text, never runs it, so a script
            // goes to it as readily as a README.
            if opensFilesInEditor, onOpenFile?(url, location) == true { return true }
            switch Links.opening(url) {
            case .open: NSWorkspace.shared.open(url)
            case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        return true
    }

    /// A hand over a link while Command is held. Only on a change: setting the
    /// pointer on every move would also force it over the find bar's buttons.
    func updatePointer(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        let overLink: Bool
        if modifiers.contains(.command), let target = link(atWindowPoint: point) {
            switch target {
            case .url(let url): overLink = Links.isSafeToOpen(url)
            case .file: overLink = true
            }
        } else {
            overLink = false
        }
        guard overLink != showsLinkPointer else { return }
        showsLinkPointer = overLink
        (overLink ? NSCursor.pointingHand : NSCursor.iBeam).set()
    }
}
