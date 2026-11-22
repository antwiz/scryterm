import Foundation
import TTYChanges

/// Keeps a repository's changes current for the panel showing them.
///
/// Follows a directory -- the focused pane's -- to its repository, watches
/// that tree, and asks git for a fresh snapshot after the tree settles.
/// Git runs off the main thread, one run at a time, and no oftener than
/// `interval`: a build writing a thousand files is one refresh, not a
/// thousand. Nothing runs while the panel is closed.
@MainActor
final class ChangesController {
    enum State: Equatable {
        /// The directory is in no repository, or there is no directory.
        case outside
        /// No git that can be run without prompting.
        case noGit
        case failed
        case ready
    }

    private(set) var root: String?
    private(set) var state: State = .outside
    var history: ChangeHistory { root.flatMap { histories[$0] } ?? ChangeHistory() }
    var onUpdate: (() -> Void)?
    /// Called with the files a snapshot found changed since the last, in
    /// which repository and when: the moment to say which agent did it.
    var onChanged: ((_ root: String, _ paths: [String], _ at: Date) -> Void)?

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                watch()
            } else {
                watcher?.stop()
                watcher = nil
            }
        }
    }

    /// Kept per repository, so moving to a pane in another one and back
    /// does not forget which files were changed when.
    private var histories: [String: ChangeHistory] = [:]
    private var watcher: RepositoryWatcher?
    private let git = GitChanges.locate()
    private let queue = DispatchQueue(label: "scry.changes", qos: .utility)
    private var running = false
    private var pending = false
    private var lastRun = Date.distantPast
    private let interval: TimeInterval = 0.75
    /// Roots by directory: walking up for `.git` is cheap, but it would
    /// happen on every beat.
    private var roots: [String: String?] = [:]

    func follow(directory: String?) {
        let found: String?
        if let directory {
            if let cached = roots[directory] {
                found = cached
            } else {
                found = Repository.root(containing: directory)
                if roots.count > 64 { roots.removeAll() }
                roots[directory] = found
            }
        } else {
            found = nil
        }
        guard found != root else { return }
        root = found
        watcher?.stop()
        watcher = nil
        state = found == nil ? .outside : git == nil ? .noGit : .ready
        onUpdate?()
        if isActive { watch() }
    }

    private func watch() {
        guard isActive, let root, git != nil else { return }
        watcher = RepositoryWatcher.watch(root: root, queue: queue) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    /// Asks for a snapshot soon: now if none ran lately, else once the
    /// interval has passed, and once more after a run already under way.
    func refresh() {
        guard isActive, let root, let git else { return }
        if running {
            pending = true
            return
        }
        let wait = interval - Date().timeIntervalSince(lastRun)
        if wait > 0 {
            guard !pending else { return }
            pending = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self else { return }
                self.pending = false
                self.refresh()
            }
            return
        }
        running = true
        lastRun = Date()
        queue.async { [weak self] in
            let result = Result { try git.snapshot(root: root) }
            Task { @MainActor in self?.finish(result, root: root) }
        }
    }

    private func finish(_ result: Result<[FileChange], Error>, root: String) {
        running = false
        // The panel moved to another repository while git ran.
        if root == self.root {
            switch result {
            case .success(let files):
                let now = Date()
                let changed = histories[root, default: ChangeHistory()].update(files, at: now)
                state = .ready
                if !changed.isEmpty { onChanged?(root, changed, now) }
            case .failure:
                state = .failed
            }
            onUpdate?()
        }
        if pending {
            pending = false
            refresh()
        }
    }
}
