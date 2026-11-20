import CoreServices
import Foundation

/// Says which folders under a root had something added, removed or renamed,
/// for the directory viewer to re-read just those.
///
/// FSEvents at folder granularity, not per file: the viewer lists names, so
/// a file written in place changes nothing it shows, and a folder-level
/// stream coalesces a build's thousand writes into a handful of folders.
public final class DirectoryWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    /// Real, as FSEvents reports it.
    public let root: String
    private let handler: @Sendable (Change) -> Void

    public enum Change: Sendable, Equatable {
        /// These folders' contents changed. Real paths, no trailing slash.
        case folders(Set<String>)
        /// Events were dropped or coalesced past telling: re-read everything.
        case everything
    }

    private init(root: String, handler: @escaping @Sendable (Change) -> Void) {
        self.root = RepositoryWatcher.realPath(root)
        self.handler = handler
    }

    /// Starts watching; `handler` runs on `queue`. Nil if FSEvents would not
    /// watch the folder.
    public static func watch(
        root: String, queue: DispatchQueue, latency: TimeInterval = 0.2,
        handler: @escaping @Sendable (Change) -> Void
    ) -> DirectoryWatcher? {
        let watcher = DirectoryWatcher(root: root, handler: handler)
        return watcher.start(queue: queue, latency: latency) ? watcher : nil
    }

    private func start(queue: DispatchQueue, latency: TimeInterval) -> Bool {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard
            let created = FSEventStreamCreate(
                nil, directoryWatcherCallback, &context, [root] as CFArray,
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

    fileprivate func received(_ paths: [String], flags: [FSEventStreamEventFlags]) {
        let rescan = UInt32(
            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
        if flags.contains(where: { $0 & rescan != 0 }) { return handler(.everything) }
        let folders = Set(paths.map(Self.trimmed))
        if !folders.isEmpty { handler(.folders(folders)) }
    }

    /// Folder events come with a trailing slash; listings are keyed without.
    static func trimmed(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}

private func directoryWatcherCallback(
    _ stream: ConstFSEventStreamRef, _ info: UnsafeMutableRawPointer?, _ count: Int,
    _ paths: UnsafeMutableRawPointer, _ flags: UnsafePointer<FSEventStreamEventFlags>,
    _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
    let array = unsafeBitCast(paths, to: NSArray.self)
    watcher.received(
        (0..<count).compactMap { array[$0] as? String },
        flags: Array(UnsafeBufferPointer(start: flags, count: count)))
}
