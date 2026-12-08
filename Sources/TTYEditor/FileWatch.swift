import Dispatch
import Foundation

/// Says when a file may have changed on disk, however it was written.
///
/// Two descriptors: the file's, for writes in place, and its folder's, for
/// a save that renames a new file over it -- which strands the file's
/// descriptor on an inode nothing will write to again, so it is re-armed on
/// the new one. A burst of events is reported once, after it settles: a
/// save is several writes, and reading between them yields half a file.
/// What changed is the caller's to decide, by comparing bytes.
public final class FileWatch: @unchecked Sendable {
    public let url: URL
    private let queue = DispatchQueue(label: "dev.scry.editor-watch")
    private let onChange: @Sendable () -> Void
    // Touched only on `queue`.
    private var fileSource: DispatchSourceFileSystemObject?
    private var folderSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var stopped = false

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
        queue.async { [self] in
            armFolder()
            armFile()
        }
    }

    deinit {
        fileSource?.cancel()
        folderSource?.cancel()
    }

    public func stop() {
        queue.async { [self] in
            stopped = true
            pending?.cancel()
            fileSource?.cancel()
            folderSource?.cancel()
            fileSource = nil
            folderSource = nil
        }
    }

    private func armFile() {
        fileSource?.cancel()
        fileSource = nil
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            // Renamed away or deleted: this descriptor is done; the folder's
            // watch re-arms on whatever takes the name.
            if !source.data.isDisjoint(with: [.delete, .rename, .revoke]) { self.armFile() }
            self.schedule()
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        fileSource = source
    }

    private func armFolder() {
        let descriptor = open(url.deletingLastPathComponent().path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: queue)
        source.setEventHandler { [weak self] in self?.schedule(rearm: true) }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folderSource = source
    }

    private func schedule(rearm: Bool = false) {
        guard !stopped else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.stopped else { return }
            if rearm || self.fileSource == nil { self.armFile() }
            self.onChange()
        }
        pending = work
        queue.asyncAfter(deadline: .now() + .milliseconds(120), execute: work)
    }
}
