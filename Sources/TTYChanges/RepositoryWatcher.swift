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
    private let handler: @Sendable () -> Void

    private init(root: String, handler: @escaping @Sendable () -> Void) {
        // FSEvents reports real paths. Foundation's standardizing turns
        // `/private/tmp` into `/tmp`, and a root spelled that way matches
        // no event at all.
        self.root = Self.realPath(root)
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
        let watcher = RepositoryWatcher(root: root, handler: handler)
        return watcher.start(queue: queue, latency: latency) ? watcher : nil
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
                nil, repositoryWatcherCallback, &context, [root] as CFArray,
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

    fileprivate func received(_ paths: [String]) {
        if paths.contains(where: { Self.matters($0, root: root) }) { handler() }
    }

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
        if inside.hasSuffix(".lock") { return false }
        return inside == "index" || inside == "HEAD" || inside == "packed-refs" || inside.hasPrefix("refs/")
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
