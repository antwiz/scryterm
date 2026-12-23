import Dispatch
import Foundation

/// The folder of job files, `<config>/jobs`: one `<name>.md` per job.
public struct JobsFolder: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func file(for name: String) -> URL { url.appendingPathComponent(name + ".md") }

    /// What the folder holds: every job that parses, why each file that
    /// does not failed, and a digest of each job file's bytes.
    public struct Contents: Sendable, Equatable {
        public var jobs: [Job] = []
        public var problems: [String: String] = [:]
        /// SHA-256 of the bytes each job was parsed from, by name: what an
        /// approval is of (`JobApproval`).
        public var digests: [String: String] = [:]
    }

    /// Every job that parses, by name, and why each one that does not
    /// failed. A broken file is reported, never silently dropped: a job
    /// that stopped running should say why. That includes one that cannot
    /// be read, is not UTF-8, or is a folder named like a job.
    public func load() -> Contents {
        let all =
            (try? FileManager.default.contentsOfDirectory(atPath: url.path))?
            .filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.map { String($0.dropLast(3)) }.sorted() ?? []
        var contents = Contents()
        for name in all where !Job.isValidName(name) {
            contents.problems[name] =
                "A job's file is named in lower-case letters, digits and hyphens, like nightly-triage.md."
        }
        for name in all where Job.isValidName(name) {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: file(for: name).path, isDirectory: &isFolder),
                isFolder.boolValue
            {
                contents.problems[name] = "This is a folder, not a job's file."
                continue
            }
            // Read once: the job, and the digest its approval is checked
            // against, come from the same bytes.
            guard let data = try? Data(contentsOf: file(for: name)) else {
                contents.problems[name] = "The file could not be read."
                continue
            }
            guard let text = String(data: data, encoding: .utf8) else {
                contents.problems[name] = "The file is not UTF-8 text."
                continue
            }
            do {
                contents.jobs.append(try Job(name: name, file: text))
                contents.digests[name] = JobApproval.digest(of: data)
            } catch {
                contents.problems[name] = error.description
            }
        }
        return contents
    }

    public func text(of name: String) -> String? { try? String(contentsOf: file(for: name), encoding: .utf8) }

    /// Writes a job's file, replacing one of the same name, and returns the
    /// digest of what it wrote.
    @discardableResult
    public func write(_ job: Job) throws -> String {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let data = Data(job.file.utf8)
        try data.write(to: file(for: job.name), options: .atomic)
        return JobApproval.digest(of: data)
    }

    /// Sets one front-matter key, leaving every other line as it was, and
    /// returns the digests of the file before and after: an approval of
    /// the one is carried to the other only when the bytes it changed are
    /// the bytes that were approved.
    @discardableResult
    public func set(_ key: String, to value: String, of name: String) throws -> (old: String, new: String)? {
        try rewrite(name) { Job.setting(key, to: value, in: $0) }
    }

    /// Rewrites each file from before `once:` to the `once:` it meant now,
    /// once, so its moment stops moving with every read. Returns each
    /// rewritten job's digests before and after.
    public func migrateOldRunOnceFiles(now: Date) -> [String: (old: String, new: String)] {
        let names =
            (try? FileManager.default.contentsOfDirectory(atPath: url.path))?
            .filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }.filter(Job.isValidName) ?? []
        var rewritten: [String: (old: String, new: String)] = [:]
        for name in names {
            guard let text = text(of: name), Job.migratingRepeats(in: text, now: now) != nil else { continue }
            if let digests = try? rewrite(name, { Job.migratingRepeats(in: $0, now: now) ?? $0 }) {
                rewritten[name] = digests
            }
        }
        return rewritten
    }

    private func rewrite(_ name: String, _ change: (String) -> String) throws -> (old: String, new: String)? {
        guard let data = try? Data(contentsOf: file(for: name)), let text = String(data: data, encoding: .utf8)
        else { return nil }
        let new = Data(change(text).utf8)
        try new.write(to: file(for: name), options: .atomic)
        return (JobApproval.digest(of: data), JobApproval.digest(of: new))
    }

    /// Moves a job's file to the Trash, so a deletion can be undone.
    public func trash(_ name: String) throws {
        try FileManager.default.trashItem(at: file(for: name), resultingItemURL: nil)
    }
}

/// Reports when anything in the jobs folder changes.
///
/// Watches the folder and each job's file, as `ConfigWatcher` does: the
/// folder for files that come and go and for editors that save by renaming a
/// new file over the old one, each file for one written in place, which the
/// folder says nothing about. The files are armed again after every change.
/// A burst of events -- a save is several -- is one report.
public final class JobsWatcher: @unchecked Sendable {
    private let folder: URL
    private let queue = DispatchQueue(label: "dev.scry.jobs-watch")
    private let onChange: @Sendable () -> Void
    // Touched only on `queue`.
    private var source: DispatchSourceFileSystemObject?
    private var fileSources: [DispatchSourceFileSystemObject] = []
    /// A descriptor each: more jobs than this are still seen come and go.
    private static let filesWatched = 200
    private var pending: DispatchWorkItem?

    public init(folder: URL, onChange: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.onChange = onChange
    }

    deinit {
        source?.cancel()
        for source in fileSources { source.cancel() }
    }

    public func start() {
        queue.async { [self] in
            guard source == nil else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend, .attrib], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            self.source = source
            armFiles()
        }
    }

    private func armFiles() {
        for source in fileSources { source.cancel() }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.sorted()
        fileSources = names.prefix(Self.filesWatched).compactMap { name in
            let descriptor = open(folder.appendingPathComponent(name).path, O_EVTONLY)
            guard descriptor >= 0 else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            return source
        }
    }

    public func stop() {
        queue.async { [self] in
            source?.cancel()
            source = nil
            for source in fileSources { source.cancel() }
            fileSources = []
            pending?.cancel()
        }
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.source != nil else { return }
            // Before anything is read, so a write during it is heard.
            self.armFiles()
            self.onChange()
        }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
