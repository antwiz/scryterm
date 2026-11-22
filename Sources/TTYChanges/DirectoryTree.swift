import Foundation

/// One thing in a folder, as the directory viewer lists it.
public struct DirectoryEntry: Sendable, Equatable {
    public var name: String
    /// Absolute.
    public var path: String
    /// A folder the viewer can open: a real one, or a link to one. A
    /// package -- an app, a bundle -- is a file, as the Finder shows it.
    public var isDirectory: Bool
    /// A dotfile, or one the Finder hides: listed, but faint.
    public var isHidden: Bool

    public init(name: String, path: String, isDirectory: Bool, isHidden: Bool) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isHidden = isHidden
    }
}

/// What a folder holds, read from the disk.
public struct DirectoryListing: Sendable, Equatable {
    public var entries: [DirectoryEntry]
    /// Entries past `limit`, left out.
    public var omitted: Int
    /// The folder could not be read: gone, or not ours to read.
    public var unreadable: Bool

    public init(entries: [DirectoryEntry], omitted: Int = 0, unreadable: Bool = false) {
        self.entries = entries
        self.omitted = omitted
        self.unreadable = unreadable
    }

    /// Entries beyond this many are counted, not listed. Nobody scrolls a
    /// folder of a hundred thousand build products, and each is a row
    /// built on every draw.
    public static let limit = 2_000

    /// Never listed: the Finder's bookkeeping and git's own folder, which
    /// is git's business and the changes panel's, not something to browse.
    static let skipped: Set<String> = [".DS_Store", ".git"]

    /// Reads a folder: folders first, then names in the Finder's order,
    /// where "file2" comes before "file10", hidden ones last.
    public static func read(_ path: String, limit: Int = limit) -> DirectoryListing {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey]
        guard
            let urls = try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: keys, options: [])
        else { return DirectoryListing(entries: [], unreadable: true) }
        var entries: [DirectoryEntry] = []
        entries.reserveCapacity(min(urls.count, limit))
        for item in urls {
            let name = item.lastPathComponent
            guard !skipped.contains(name) else { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            var isDirectory = values?.isDirectory == true && values?.isPackage != true
            if values?.isSymbolicLink == true {
                // A link to a folder opens like one; the link's own values
                // describe the link, so ask about its target.
                let target = try? item.resolvingSymlinksInPath().resourceValues(forKeys: [
                    .isDirectoryKey, .isPackageKey,
                ])
                isDirectory = target?.isDirectory == true && target?.isPackage != true
            }
            entries.append(
                DirectoryEntry(
                    name: name, path: path == "/" ? "/" + name : path + "/" + name,
                    isDirectory: isDirectory,
                    isHidden: name.hasPrefix(".") || values?.isHidden == true))
        }
        entries.sort(by: ordered)
        let omitted = max(0, entries.count - limit)
        if omitted > 0 { entries.removeLast(omitted) }
        return DirectoryListing(entries: entries, omitted: omitted)
    }

    /// Hidden entries go after the rest of their kind: faint `.build` and
    /// `.github` above `Sources` push what people look for down the panel.
    static func ordered(_ a: DirectoryEntry, _ b: DirectoryEntry) -> Bool {
        if a.isDirectory != b.isDirectory { return a.isDirectory }
        if a.isHidden != b.isHidden { return !a.isHidden }
        let order = a.name.localizedStandardCompare(b.name)
        if order != .orderedSame { return order == .orderedAscending }
        return a.name < b.name
    }
}

/// A folder and whichever of its folders are open, as the rows of a file
/// tree. Each open folder is listed once and kept, so drawing never
/// touches the disk; a listing is replaced when its folder changes.
public struct DirectoryTree: Sendable, Equatable {
    public enum Row: Sendable, Equatable {
        case entry(DirectoryEntry, depth: Int)
        /// "… and N more", for a folder past the limit.
        case more(Int, depth: Int)

        public var depth: Int {
            switch self {
            case .entry(_, let depth), .more(_, let depth): depth
            }
        }
    }

    public let root: String
    public private(set) var listings: [String: DirectoryListing] = [:]
    /// Open folders, by absolute path. A folder stays open while its parent
    /// is closed, so opening the parent again finds it as it was.
    public private(set) var expanded: Set<String> = []
    /// Folders the user closed. A change inside one does not open it
    /// again: they put it away.
    public private(set) var closedByUser: Set<String> = []
    /// Files that are gone from the disk but not from git -- deleted, not
    /// yet committed -- by folder, listed among the rest so a deletion
    /// shows where it happened.
    public var ghosts: [String: [DirectoryEntry]] = [:]

    public init(root: String) {
        self.root = root
    }

    public func isExpanded(_ path: String) -> Bool { expanded.contains(path) }

    /// Opens or closes a folder. Returns whether it now needs reading.
    @discardableResult
    public mutating func toggle(_ path: String) -> Bool {
        if expanded.remove(path) != nil {
            closedByUser.insert(path)
            return false
        }
        closedByUser.remove(path)
        expanded.insert(path)
        return listings[path] == nil
    }

    /// Opens the folders between the root and each path, and the path
    /// itself when `including` -- for a change, or the pane's own folder --
    /// except where the user closed one on the way. Returns the folders
    /// that now need reading.
    public mutating func reveal(_ paths: [String], including: Bool = false) -> [String] {
        var unread: [String] = []
        for path in paths where path.hasPrefix(root + "/") {
            var folders: [String] = []
            var folder = including ? path : (path as NSString).deletingLastPathComponent
            while folder.count > root.count, folder.hasPrefix(root + "/") {
                folders.append(folder)
                folder = (folder as NSString).deletingLastPathComponent
            }
            for folder in folders.reversed() {
                guard !closedByUser.contains(folder) else { break }
                if expanded.insert(folder).inserted, listings[folder] == nil { unread.append(folder) }
            }
        }
        return unread
    }

    public mutating func set(_ listing: DirectoryListing, for path: String) {
        listings[path] = listing
    }

    /// The folders whose listing is on screen or about to be: the root and
    /// every open folder whose parents are all open. These are what a
    /// change on disk re-reads.
    public var visibleFolders: [String] {
        var folders = [root]
        func visit(_ path: String) {
            for entry in listings[path]?.entries ?? [] where entry.isDirectory && expanded.contains(entry.path) {
                folders.append(entry.path)
                visit(entry.path)
            }
        }
        visit(root)
        return folders
    }

    /// Drops listings no longer reachable, so a long session's browsing
    /// does not keep every folder ever opened in memory.
    public mutating func prune() {
        let keep = Set(visibleFolders)
        listings = listings.filter { keep.contains($0.key) }
    }

    /// The rows shown, top to bottom. A folder opened but not yet read
    /// shows nothing under it until its listing arrives.
    public var rows: [Row] {
        var rows: [Row] = []
        func visit(_ path: String, depth: Int) {
            guard let listing = listings[path] else { return }
            var entries = listing.entries
            if let ghosts = ghosts[path] {
                let present = Set(entries.map(\.path))
                entries += ghosts.filter { !present.contains($0.path) }
                entries.sort(by: DirectoryListing.ordered)
            }
            for entry in entries {
                rows.append(.entry(entry, depth: depth))
                if entry.isDirectory, expanded.contains(entry.path) { visit(entry.path, depth: depth + 1) }
            }
            if listing.omitted > 0 { rows.append(.more(listing.omitted, depth: depth)) }
        }
        visit(root, depth: 0)
        return rows
    }
}
