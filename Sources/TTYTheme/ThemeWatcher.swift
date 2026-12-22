import Dispatch
import Foundation

/// Watches a theme and every file it imports, and reports each new version.
///
/// Three things make this harder than "watch a file descriptor". Editors save
/// atomically -- write a temp file, then rename it over the original -- so the
/// descriptor being watched ends up on an inode nothing will write to again,
/// and the watch goes silent after the first save. A file caught mid-write is
/// usually invalid. And a theme is a cascade: an edit to an imported base
/// theme has to reload the theme that imports it, and the set of imports can
/// change with any save.
///
/// So every file in the cascade is watched and re-armed after a rename, the
/// set is reconciled after each successful load, and changes are debounced.
/// What to do with a failure is the caller's: every version is reported.
public final class ThemeWatcher: @unchecked Sendable {
    public let path: String
    public let overrides: ThemeOverrides
    public let appearance: ThemeAppearance

    private let queue = DispatchQueue(label: "dev.scry.theme-watch")
    private let debounce: DispatchTimeInterval
    private let onChange: @Sendable (Result<Cascade, any Error>) -> Void

    // Touched only on `queue`, except `isStopped`, which `stop()` sets from
    // any thread under the lock.
    private let lock = NSLock()
    private var isStopped = false
    private var watches: [String: DispatchSourceFileSystemObject] = [:]
    /// Files that could not be opened, retried until they appear. A file
    /// appearing is a change, and no write event will arrive to say so.
    private var missing: Set<String> = []
    private var pending: DispatchWorkItem?

    /// - Parameters:
    ///   - overrides: command-line flags, re-applied on every reload so a save
    ///     cannot silently undo them.
    ///   - appearance: the half of the theme to report. It is fixed: when
    ///     macOS switches, the caller starts another watcher.
    ///   - debounceMilliseconds: a save is several writes, and reading between
    ///     them yields a truncated file.
    public init(
        path: String,
        overrides: ThemeOverrides = ThemeOverrides(),
        appearance: ThemeAppearance = .dark,
        debounceMilliseconds: Int = 60,
        onChange: @escaping @Sendable (Result<Cascade, any Error>) -> Void
    ) {
        self.path = Self.canonical(path)
        self.overrides = overrides
        self.appearance = appearance
        self.debounce = .milliseconds(debounceMilliseconds)
        self.onChange = onChange
    }

    deinit { stop() }

    private var stopped: Bool { lock.withLock { isStopped } }

    public func start() {
        lock.withLock { isStopped = false }
        queue.async { [weak self] in
            guard let self else { return }
            // Load once, silently, to learn what the theme imports.
            let files = (try? self.load())?.files ?? [self.path]
            self.reconcile(with: files)
        }
    }

    public func stop() {
        lock.withLock { isStopped = true }
        queue.async { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            self.pending = nil
            for source in self.watches.values { source.cancel() }
            self.watches.removeAll()
            self.missing.removeAll()
        }
    }

    /// Reads and reports the theme once, without waiting for a change.
    public func reloadNow() {
        onChange(Result { try load() })
    }

    private func load() throws -> Cascade {
        try Cascade.load(contentsOf: path, overrides: [overrides.stylesheet], appearance: appearance)
    }

    // MARK: - Watching

    /// Watches exactly `files`, arming new ones and dropping ones the theme no
    /// longer imports. The root is always kept, so a theme that fails to parse
    /// can still be fixed.
    private func reconcile(with files: [String]) {
        guard !stopped else { return }
        let wanted = Set(files.map(Self.canonical)).union([path])

        for (file, source) in watches where !wanted.contains(file) {
            watches.removeValue(forKey: file)
            source.cancel()
        }
        missing.formIntersection(wanted)

        for file in wanted where watches[file] == nil {
            arm(file)
        }
    }

    private func arm(_ file: String) {
        guard !stopped, watches[file] == nil else { return }

        let descriptor = open(file, O_EVTONLY)
        guard descriptor >= 0 else {
            // Missing for now: not yet written, or mid atomic save. Keep
            // trying rather than giving up on the watch.
            missing.insert(file)
            queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                guard let self, self.missing.contains(file) else { return }
                self.arm(file)
            }
            return
        }

        if missing.remove(file) != nil { scheduleReport() }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .delete, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.scheduleReport()
            // The file at this path has been replaced: watch the replacement.
            if source.data.contains(.delete) || source.data.contains(.rename) {
                if self.watches[file] === source { self.watches.removeValue(forKey: file) }
                source.cancel()
                self.queue.asyncAfter(deadline: .now() + .milliseconds(80)) {
                    self.arm(file)
                }
            }
        }
        source.setCancelHandler { close(descriptor) }

        watches[file] = source
        source.resume()
    }

    private func scheduleReport() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.report() }
        pending = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func report() {
        guard !stopped else { return }
        let result = Result { try load() }
        onChange(result)
        // The set of imports can change with any save.
        if case .success(let cascade) = result {
            reconcile(with: cascade.files)
        }
    }

    private static func canonical(_ path: String) -> String {
        let absolute =
            path.hasPrefix("/")
            ? path
            : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(path)
        return (absolute as NSString).standardizingPath
    }
}
