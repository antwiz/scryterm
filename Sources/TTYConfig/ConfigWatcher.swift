import Dispatch
import Foundation

/// Reports what the config file holds whenever that changes.
///
/// Watches the folder and the file. An editor's atomic save renames a new
/// file over the old, which strands a watch on the file's descriptor (see
/// `ThemeWatcher`); a folder's descriptor sees every rename into it, and sees
/// the file appear when there was none. But it hears nothing of a write in
/// place -- `echo … >>`, `vim` with `backupcopy`, a file that is a link into
/// a dotfiles folder -- which only the file's own does, so that is armed
/// again on whatever has the name after each change. Content is compared, so the
/// settings window's own saves and unrelated files in the folder report
/// nothing.
public final class ConfigWatcher: @unchecked Sendable {
    public let file: URL
    private let queue = DispatchQueue(label: "dev.scry.config-watch")
    private let onChange: @Sendable (ConfigContents) -> Void
    // Touched only on `queue`.
    private var source: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var last: ConfigContents?

    public init(file: URL, onChange: @escaping @Sendable (ConfigContents) -> Void) {
        self.file = file
        self.onChange = onChange
    }

    deinit {
        source?.cancel()
        fileSource?.cancel()
    }

    /// Starts watching. `current` is what was already applied, so it is not
    /// reported again.
    public func start(current: ConfigContents) {
        queue.async { [self] in
            last = current
            let directory = file.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let descriptor = open(directory.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend, .attrib],
                queue: queue
            )
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            self.source = source
            armFile()
        }
    }

    private func armFile() {
        fileSource?.cancel()
        fileSource = nil
        let descriptor = open(file.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
        source.setEventHandler { [weak self] in self?.schedule() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        fileSource = source
    }

    public func stop() {
        queue.async { [self] in
            source?.cancel()
            source = nil
            fileSource?.cancel()
            fileSource = nil
            pending?.cancel()
        }
    }

    /// Records text written by the app itself, so its own save is not
    /// reported back as an edit.
    public func noteWritten(_ text: String) {
        queue.async { [self] in last = .text(text) }
    }

    private func schedule() {
        pending?.cancel()
        // A save is several writes; reading between them yields half a file.
        let work = DispatchWorkItem { [weak self] in self?.check() }
        pending = work
        queue.asyncAfter(deadline: .now() + .milliseconds(80), execute: work)
    }

    private func check() {
        guard source != nil else { return }
        // Before reading, so a write during it is heard.
        armFile()
        let contents = ConfigContents.read(file)
        guard contents != last else { return }
        last = contents
        onChange(contents)
    }
}
