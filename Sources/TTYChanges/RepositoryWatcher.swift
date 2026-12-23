import CoreServices
import Foundation

/// Says when anything under a repository's root may have changed what git
/// would report: a file written, or a commit, a stage or a checkout.
///
/// FSEvents, one stream for the tree, rather than a descriptor per file:
/// an agent writes files that did not exist when watching began, and
/// editors save by renaming over, which a per-file watch loses.
public final class RepositoryWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let root: String
    /// Folders watched besides the root: where a linked worktree's `HEAD`,
    /// index and refs are.
    private let alsoWatched: [String]
    private let handler: @Sendable ([String]) -> Void

    private init(root: String, alsoWatched: [String] = [], handler: @escaping @Sendable ([String]) -> Void) {
        // FSEvents reports real paths. Foundation's standardizing turns
        // `/private/tmp` into `/tmp`, and a root spelled that way matches
        // no event at all.
        self.root = Self.realPath(root)
        self.alsoWatched = alsoWatched
        self.handler = handler
    }

    public static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Starts watching; `handler` runs on `queue` after a batch of events
    /// that matter. Nil if FSEvents would not watch the folder.
    public static func watch(
        root: String, queue: DispatchQueue, latency: TimeInterval = 0.25,
        handler: @escaping @Sendable () -> Void
    ) -> RepositoryWatcher? {
        let resolved = realPath(root)
        let folders = GitFolders(outside: resolved)
        // Once each: a worktree's own folder is inside the shared one.
        let watched = folders.map { $0.own.hasPrefix($0.common + "/") ? [$0.common] : Array(Set([$0.own, $0.common])) }
        let watcher = RepositoryWatcher(root: root, alsoWatched: watched ?? []) { paths in
            if paths.contains(where: { path in
                matters(path, root: resolved) || folders.map { matters(path, in: $0) } == true
            }) {
                handler()
            }
        }
        return watcher.start(queue: queue, latency: latency) ? watcher : nil
    }

    /// Starts watching for written files; `handler` gets their paths
    /// relative to `root`, nothing inside `.git`, on `queue`.
    public static func watchFiles(
        root: String, queue: DispatchQueue, latency: TimeInterval = 0.5,
        handler: @escaping @Sendable ([String]) -> Void
    ) -> RepositoryWatcher? {
        let resolved = realPath(root)
        let watcher = RepositoryWatcher(root: root) { paths in
            let files = paths.compactMap { written($0, root: resolved) }
            if !files.isEmpty { handler(files) }
        }
        return watcher.start(queue: queue, latency: latency) ? watcher : nil
    }

    /// A path's place under `root`, unless it is git's own bookkeeping, a
    /// dependency folder or a build product: what a recap lists is what a
    /// person or an agent wrote.
    public static func written(_ path: String, root: String) -> String? {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let relative = String(path.dropFirst(prefix.count))
        let parts = relative.split(separator: "/")
        guard let first = parts.first, !relative.isEmpty else { return nil }
        if [".git", "node_modules", ".build", "build", "dist", "target", "DerivedData", ".next", "__pycache__"]
            .contains(String(first))
        {
            return nil
        }
        if parts.contains(where: { $0 == ".DS_Store" || $0.hasSuffix(".swp") || $0.hasSuffix("~") }) { return nil }
        return relative
    }

    private func start(queue: DispatchQueue, latency: TimeInterval) -> Bool {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer)
        guard
            let created = FSEventStreamCreate(
                nil, repositoryWatcherCallback, &context, ([root] + alsoWatched) as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags
            )
        else { return false }
        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            stop()
            return false
        }
        return true
    }

    fileprivate func received(_ paths: [String]) { handler(paths) }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }

    /// Whether a changed path can change the diff. Inside `.git` only the
    /// index, `HEAD` and the refs do: objects and logs are written by every
    /// fetch and say nothing new about the working tree, and a lock file is
    /// git working, not git done.
    static func matters(_ path: String, root: String) -> Bool {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard path.hasPrefix(prefix) else { return path == root }
        let relative = path.dropFirst(prefix.count)
        guard relative.hasPrefix(".git/") || relative == ".git" else { return true }
        let inside = relative.dropFirst(min(5, relative.count))
        return isCheckoutState(inside) || isRef(inside)
    }

    /// The same for a checkout whose git folder is elsewhere. Another
    /// worktree's `HEAD` and index are in the shared folder too, and say
    /// nothing about this one.
    static func matters(_ path: String, in folders: GitFolders) -> Bool {
        func inside(_ folder: String) -> Substring? {
            path.hasPrefix(folder + "/") ? path.dropFirst(folder.count + 1) : nil
        }
        return inside(folders.own).map(isCheckoutState) == true || inside(folders.common).map(isRef) == true
    }

    private static func isCheckoutState(_ name: Substring) -> Bool { name == "index" || name == "HEAD" }

    private static func isRef(_ name: Substring) -> Bool {
        !name.hasSuffix(".lock") && (name == "packed-refs" || name.hasPrefix("refs/"))
    }
}

private func repositoryWatcherCallback(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
    _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
    _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watcher = Unmanaged<RepositoryWatcher>.fromOpaque(info).takeUnretainedValue()
    let array = unsafeBitCast(paths, to: NSArray.self)
    watcher.received((0..<count).compactMap { array[$0] as? String })
}
