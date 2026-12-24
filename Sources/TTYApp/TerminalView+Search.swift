import AppKit
import TTYVT

/// Cmd-F: searching this pane's screen and scrollback.
///
/// The search lives as long as the find bar is open. libghostty-vt does the
/// matching; this feeds it as the terminal changes, which happens in the
/// frame's own visit to the terminal, and hands the renderer what is on screen.
extension TerminalView {
    @objc public func showFind(_ sender: Any?) {
        if findBar == nil { openFindBar() }
        window?.makeFirstResponder(findBar?.field)
    }

    /// Opens Find with `text` in it, as if typed.
    public func find(_ text: String) {
        showFind(nil)
        findBar?.field.stringValue = text
        setNeedle(text)
    }

    @objc public func findNext(_ sender: Any?) { moveSelection { $0.selectNext() } }
    @objc public func findPrevious(_ sender: Any?) { moveSelection { $0.selectPrevious() } }

    @objc public func closeFind(_ sender: Any?) {
        findBar?.removeFromSuperview()
        findBar = nil
        // Freeing the search touches the terminal: it releases state it holds
        // there, so it goes under the lock like every other terminal access.
        session.withTerminal { _ in search = nil }
        // Searching read all of the history back.
        session.noteHistoryRead()
        renderer.searchHighlights = [:]
        needsRedraw = true
        window?.makeFirstResponder(self)
    }

    private func openFindBar() {
        guard let created = session.withTerminal({ try? TerminalSearch($0) }) else { return }
        search = created
        let bar = FindBar()
        bar.onChange = { [weak self] text in self?.setNeedle(text) }
        bar.onNext = { [weak self] in self?.findNext(nil) }
        bar.onPrevious = { [weak self] in self?.findPrevious(nil) }
        bar.onClose = { [weak self] in self?.closeFind(nil) }
        addSubview(bar)
        findBar = bar
        placeFindBar()
    }

    /// Top right, where a find bar is in every app, but below the pane's top
    /// padding: a theme's corner sprite lives there, and it is drawn over the
    /// pane, so a bar beside it would be partly under it.
    func placeFindBar() {
        guard let findBar else { return }
        let size = FindBar.size
        let padding = CGFloat(renderer.options.padding) / backingScale
        findBar.frame = NSRect(
            x: max(8, bounds.width - size.width - 12), y: padding + 4,
            width: min(size.width, bounds.width - 16), height: size.height
        )
    }

    private func setNeedle(_ text: String) {
        session.withTerminal { _ in search?.needle = text }
        needsRedraw = true
    }

    private func moveSelection(_ move: (TerminalSearch) -> Void) {
        guard let search else { return }
        session.withTerminal { _ in move(search) }
        isScrolledBack = true
        needsRedraw = true
    }

    /// Where a search has got to, for the find bar and the frame loop.
    struct SearchProgress {
        let matches: Int
        let selected: Int?
        let needle: String
        /// False while a long scrollback is still being searched.
        let caughtUp: Bool
    }

    /// Feeds the search and hands the renderer what is on screen. Called with
    /// the terminal lock held, during the frame; nil when nothing is open.
    func refreshSearch(rows: Int, columns: Int) -> SearchProgress? {
        guard let search else { return nil }
        let caughtUp = search.advance()
        let highlights = search.visibleHighlights(rows: rows, columns: columns)
        renderer.searchHighlights = Dictionary(grouping: highlights, by: \.row)
        return SearchProgress(
            matches: search.matchCount, selected: search.selectedIndex,
            needle: search.needle ?? "", caughtUp: caughtUp
        )
    }
}
