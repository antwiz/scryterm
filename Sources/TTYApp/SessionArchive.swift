import AppKit
import TTYPanes

/// Everything needed to put the app's windows back after a restart: their
/// frames, their tabs, each tab's splits, and for each pane where it was and
/// what it had printed.
///
/// A plain value, so saving and restoring are tested without a window: the
/// app turns windows into one of these on quit and one of these into windows
/// on launch, and the file in between is JSON beside a history file per pane.
public struct SessionArchive: Codable, Equatable, Sendable {
    /// Bumped when the shape changes; an archive of another version is not
    /// read, and the app starts as if there were none.
    public static let currentVersion = 1

    public var version = SessionArchive.currentVersion
    public var windows: [Window]

    public struct Window: Codable, Equatable, Sendable {
        /// In screen coordinates, as AppKit gives them.
        public var frame: CGRect
        public var tabs: [Tab]
        public var activeTab: Int
    }

    public struct Tab: Codable, Equatable, Sendable {
        public var panes: SplitTree<Pane>
        /// The focused pane's position among the leaves.
        public var focused: Int
    }

    public struct Pane: Codable, Hashable, Sendable {
        public var directory: String?
        /// The file holding its history, beside the archive.
        public var history: String?
        /// Whether it was its tab's companion. Optional so an archive
        /// written before there were companions still reads.
        public var companion: Bool?

        public init(directory: String?, history: String?, companion: Bool? = nil) {
            self.directory = directory
            self.history = history
            self.companion = companion
        }
    }

    public init(windows: [Window]) { self.windows = windows }
}

// MARK: - From windows

extension SessionArchive {
    /// The largest history kept per pane. Scrollback can run to hundreds of
    /// megabytes; a restart brings back the end of it, which is what anyone
    /// scrolls back to.
    public static let historyLimit = 4 << 20

    /// What `windows` would need to start again. `history` is given each
    /// pane's scrollback and returns the name it was stored under, or nil
    /// to keep none.
    @MainActor
    public init(_ windows: [TerminalWindow], history: (TerminalView) -> String?) {
        self.windows = windows.map { window in
            let (tabs, active) = window.host.arrangement
            // A tab left holding only files has no shell to restore.
            var saved: [Tab] = []
            var savedActive = 0
            for (index, panes) in tabs.enumerated() {
                guard let (tree, focused) = panes.arrangement else { continue }
                if index <= active { savedActive = saved.count }
                saved.append(
                    Tab(
                        panes: tree.map {
                            Pane(
                                directory: $0.currentDirectory, history: history($0),
                                companion: $0.isCompanion ? true : nil)
                        },
                        focused: focused
                    ))
            }
            return Window(frame: window.window.frame, tabs: saved, activeTab: savedActive)
        }
    }

    /// A pane's history as it is stored: its primary screen and scrollback,
    /// cut to ``historyLimit`` at a line break, from the front.
    @MainActor
    public static func history(of view: TerminalView) -> [UInt8]? {
        guard let bytes = view.session.withTerminal({ try? $0.primaryScreenHistory() }), !bytes.isEmpty
        else { return nil }
        return trimmed(bytes, to: historyLimit)
    }

    /// The last `limit` bytes, starting after a line break so no escape
    /// sequence or character is cut in half, with attributes reset in case
    /// a colour began above the cut.
    static func trimmed(_ bytes: [UInt8], to limit: Int) -> [UInt8] {
        guard bytes.count > limit else { return bytes }
        let tail = bytes[(bytes.count - limit)...]
        guard let newline = tail.firstIndex(of: UInt8(ascii: "\n")) else { return [] }
        return Array("\u{1b}[0m".utf8) + tail[(newline + 1)...]
    }

    /// Drawn under a restored pane's history, before the new shell's prompt,
    /// so it is plain where the old session ends.
    public static func restoredMarker(at date: Date = Date()) -> [UInt8] {
        let stamp = date.formatted(date: .abbreviated, time: .shortened)
        return Array("\r\n\u{1b}[0;2m── restored from \(stamp) ──\u{1b}[0m\r\n".utf8)
    }
}

// MARK: - On disk

/// Where an archive lives: a folder holding `session.json` and a history
/// file per pane, readable only by the user -- scrollback can hold anything
/// that was ever on screen.
public struct SessionStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// `~/Library/Application Support/scry/session`.
    public static func standard() -> SessionStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SessionStore(folder: support.appendingPathComponent("scry/session", isDirectory: true))
    }

    private var archiveFile: URL { folder.appendingPathComponent("session.json") }

    /// Replaces whatever was saved. Written beside the old folder and swapped
    /// in, so a crash mid-save leaves the last good session, not half of one.
    public func save(_ archive: SessionArchive, histories: [String: [UInt8]]) throws {
        let manager = FileManager.default
        let parent = folder.deletingLastPathComponent()
        try manager.createDirectory(
            at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let staging = parent.appendingPathComponent(".session-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(
            at: staging, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try write(encoder.encode(archive), to: staging.appendingPathComponent("session.json"))
            for (name, bytes) in histories {
                try write(Data(bytes), to: staging.appendingPathComponent(name))
            }
            if manager.fileExists(atPath: folder.path) {
                _ = try manager.replaceItemAt(folder, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: folder)
            }
        } catch {
            try? manager.removeItem(at: staging)
            throw error
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        guard
            FileManager.default.createFile(
                atPath: url.path, contents: data,
                attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The saved archive, or nil when there is none, or one this version
    /// cannot read.
    public func load() -> SessionArchive? {
        guard let data = try? Data(contentsOf: archiveFile),
            let archive = try? JSONDecoder().decode(SessionArchive.self, from: data),
            archive.version == SessionArchive.currentVersion
        else { return nil }
        return archive
    }

    /// A pane's stored history. Names come from the archive, which is a file
    /// anyone with the account can edit, so only a bare file name is read.
    public func history(named name: String?) -> [UInt8]? {
        guard let name, !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
        return (try? Data(contentsOf: folder.appendingPathComponent(name))).map { Array($0) }
    }

    /// Forgets the saved session: the app quit with no windows open, and the
    /// next launch should start fresh.
    public func clear() {
        try? FileManager.default.removeItem(at: folder)
    }
}
