import AppKit
import Foundation
import TTYAttention
import TTYChanges

/// The pane's journal: fed from every attention change, the files an agent
/// writes, and the user's comings and goings; read back as the recap card
/// and the activity card's last turn.
extension TerminalView {
    /// Every attention change goes through here, so the journal sees each
    /// one the window does.
    func attentionMoved(from before: PaneAttention, raised: Bool) {
        if attention.agent?.phase == .working { expectedWork.started() }
        guard attention != before else { return }
        let now = ProcessInfo.processInfo.systemUptime
        journal.observe(attention, now: now)
        trail.observe(attention, now: now)
        updateWriteWatch()
        onAttentionChanged?(self, raised)
    }

    /// Watches the pane's repository for written files only while an agent
    /// is in the pane: that is whose writes a recap is about, and a stream
    /// per idle shell would be FSEvents work for nothing.
    func updateWriteWatch() {
        guard attention.agent != nil, let directory = currentDirectory,
            let root = Self.watchRoot(for: directory)
        else {
            stopWriteWatch()
            return
        }
        guard root != writeWatchRoot else { return }
        stopWriteWatch()
        writeWatchRoot = root
        writeWatcher = RepositoryWatcher.watchFiles(root: root, queue: .main) { [weak self] paths in
            MainActor.assumeIsolated {
                self?.journal.noteWrites(paths, now: ProcessInfo.processInfo.systemUptime)
            }
        }
    }

    func stopWriteWatch() {
        writeWatcher?.stop()
        writeWatcher = nil
        writeWatchRoot = nil
    }

    /// The repository holding `directory`, else the directory itself; never
    /// the home folder or the root, where a stream would hear the whole disk.
    nonisolated static func watchRoot(for directory: String) -> String? {
        var url = URL(fileURLWithPath: directory).standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var root = url.path
        while url.path != "/" {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) {
                root = url.path
                break
            }
            url.deleteLastPathComponent()
        }
        return root == "/" || root == home ? nil : root
    }

    // MARK: - Coming back

    /// The user looked away: what happens from now is what a recap tells.
    func noteUserLeft() {
        journal.markSeen(now: ProcessInfo.processInfo.systemUptime)
    }

    /// The user came back: show what they missed, then count from now.
    func noteUserReturned() {
        let now = ProcessInfo.processInfo.systemUptime
        if showsRecaps, let recap = journal.recap(now: now) {
            let waiting = attention.mood == .waiting ? attention.summary : nil
            presentRecap(RecapText(recap, now: now, waitingOn: waiting))
        }
        journal.markSeen(now: now)
    }

    func presentRecap(_ text: RecapText) {
        recapCard?.dismiss()
        let card = RecapCardView(text: text)
        if let theme = windowTheme { card.apply(theme) }
        card.onDismiss = { [weak self, weak card] in
            if self?.recapCard === card { self?.recapCard = nil }
        }
        addSubview(card)
        recapCard = card
        layoutRecapCard()
        card.arm()
    }

    func layoutRecapCard() {
        guard let card = recapCard else { return }
        let size = card.fittingSize(limit: bounds.width - 24)
        let y = isFlipped ? 10 : bounds.height - size.height - 10
        card.frame = NSRect(x: bounds.width - size.width - 10, y: y, width: size.width, height: size.height)
    }

    /// Any key takes the card away: the user is back at work.
    func dismissRecap() {
        recapCard?.dismiss()
    }
}
