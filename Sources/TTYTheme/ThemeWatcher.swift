import Dispatch
import Foundation

/// Watches a theme file and reports each version of it.
///
/// Two things make this harder than "watch a file descriptor". Editors save
/// atomically -- write a temp file, then rename it over the original -- so the
/// descriptor we were watching ends up pointing at an inode nothing will ever
/// write to again, and the watch goes silent after the first save. And a file
/// caught mid-write is usually invalid, so a naive watcher reports a parse
/// error for every save.
///
/// So this re-arms after a rename or delete, and debounces. Deciding what to
/// do with a failure is the caller's: this reports every version, good or bad.
public final class ThemeWatcher: @unchecked Sendable {
    public let path: String

    private let queue: DispatchQueue
    private let debounce: DispatchTimeInterval
    private let onChange: @Sendable (Result<Theme, any Error>) -> Void

    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var isStopped = false
    /// Whether the last attempt to open the file failed, so that the file
    /// appearing can be reported as the change it is.
    private var wasMissing = false

    /// - Parameters:
    ///   - debounceMilliseconds: how long to wait after a change before
    ///     reading. A save is several writes, and reading between them yields
    ///     a truncated file.
    ///   - onChange: called on a private queue for each version of the file.
    public init(
        path: String,
        debounceMilliseconds: Int = 60,
        onChange: @escaping @Sendable (Result<Theme, any Error>) -> Void
    ) {
        self.path = path
        self.debounce = .milliseconds(debounceMilliseconds)
        self.onChange = onChange
        self.queue = DispatchQueue(label: "dev.ttyerminal.theme-watch")
    }

    deinit { stop() }

    public func start() {
        lock.lock()
        isStopped = false
        lock.unlock()
        queue.async { [weak self] in self?.arm() }
    }

    public func stop() {
        lock.lock()
        isStopped = true
        let source = self.source
        self.source = nil
        pending?.cancel()
        pending = nil
        lock.unlock()
        source?.cancel()
    }

    /// Reads and reports the file once, without waiting for a change.
    public func reloadNow() {
        report()
    }

    // MARK: - Watching

    private func arm() {
        lock.lock()
        let stopped = isStopped
        lock.unlock()
        guard !stopped else { return }

        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else {
            // The file may not exist yet, or may be momentarily absent during
            // an atomic save. Try again rather than giving up on the watch.
            lock.lock()
            wasMissing = true
            lock.unlock()
            queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                self?.arm()
            }
            return
        }

        // A file that was missing and is now openable has changed, and no
        // write event will arrive to say so.
        lock.lock()
        let appeared = wasMissing
        wasMissing = false
        lock.unlock()
        if appeared { scheduleReport() }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .delete, .rename],
            queue: queue
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            // A rename or delete means the file we were watching is no longer
            // the file at this path -- the atomic-save case. Report what is
            // there now, then start watching the replacement.
            if flags.contains(.delete) || flags.contains(.rename) {
                self.scheduleReport()
                source.cancel()
            } else {
                self.scheduleReport()
            }
        }

        source.setCancelHandler { [weak self] in
            close(descriptor)
            guard let self else { return }
            self.lock.lock()
            let stopped = self.isStopped
            let isCurrent = self.source === source
            if isCurrent { self.source = nil }
            self.lock.unlock()
            // Only re-arm for a cancel we did not ask for.
            if !stopped, isCurrent {
                self.queue.asyncAfter(deadline: .now() + .milliseconds(80)) {
                    self.arm()
                }
            }
        }

        lock.lock()
        let previous = self.source
        self.source = source
        lock.unlock()
        previous?.cancel()

        source.resume()
    }

    private func scheduleReport() {
        lock.lock()
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.report() }
        pending = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func report() {
        onChange(Result { try Theme.load(contentsOf: path) })
    }
}
