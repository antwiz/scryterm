import Foundation
import Testing

@testable import TTYChanges

private func scratchFolder() throws -> String {
    let base = "/private/tmp/scry-dir-\(UUID().uuidString)"
    let fm = FileManager.default
    for folder in ["src/deep", "Zeta", "alpha", ".git/objects", "App.app/Contents"] {
        try fm.createDirectory(atPath: base + "/" + folder, withIntermediateDirectories: true)
    }
    for file in ["file10.txt", "file2.txt", "README.md", ".env", ".DS_Store", "src/main.swift", "src/deep/x.c"] {
        try "x".write(toFile: base + "/" + file, atomically: false, encoding: .utf8)
    }
    try fm.createSymbolicLink(atPath: base + "/link", withDestinationPath: base + "/src")
    return base
}

@Test func aListingPutsFoldersFirstInTheFindersOrderAndSkipsBookkeeping() throws {
    let root = try scratchFolder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let listing = DirectoryListing.read(root)
    #expect(!listing.unreadable)
    let names = listing.entries.map(\.name)
    // A link to a folder is a folder; an app is a file, as in the Finder;
    // "file2" before "file10"; hidden ones after the rest of their kind.
    #expect(names == ["alpha", "link", "src", "Zeta", "App.app", "file2.txt", "file10.txt", "README.md", ".env"])
    #expect(listing.entries.first { $0.name == ".env" }?.isHidden == true)
    #expect(listing.entries.first { $0.name == "src" }?.path == root + "/src")
}

@Test func aListingPastItsLimitCountsWhatItLeftOut() throws {
    let root = try scratchFolder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let listing = DirectoryListing.read(root, limit: 3)
    #expect(listing.entries.map(\.name) == ["alpha", "link", "src"])
    #expect(listing.omitted == 6)
}

@Test func aMissingFolderIsUnreadableRatherThanEmpty() {
    #expect(DirectoryListing.read("/private/tmp/scry-nothing-\(UUID().uuidString)").unreadable)
}

@Test func treeRowsShowOnlyOpenFoldersAndKeepAClosedParentsChildrenOpen() {
    let root = "/r"
    func folder(_ name: String, in parent: String = root) -> DirectoryEntry {
        DirectoryEntry(name: name, path: parent + "/" + name, isDirectory: true, isHidden: false)
    }
    func file(_ name: String, in parent: String = root) -> DirectoryEntry {
        DirectoryEntry(name: name, path: parent + "/" + name, isDirectory: false, isHidden: false)
    }
    var tree = DirectoryTree(root: root)
    tree.set(DirectoryListing(entries: [folder("a"), file("b")], omitted: 4), for: root)
    #expect(tree.rows == [.entry(folder("a"), depth: 0), .entry(file("b"), depth: 0), .more(4, depth: 0)])

    let unread = tree.toggle("/r/a")
    #expect(unread, "an unread folder needs reading")
    tree.set(DirectoryListing(entries: [folder("c", in: "/r/a")]), for: "/r/a")
    let unreadChild = tree.toggle("/r/a/c")
    #expect(unreadChild)
    tree.set(DirectoryListing(entries: [file("d", in: "/r/a/c")]), for: "/r/a/c")
    #expect(tree.rows.map(\.depth) == [0, 1, 2, 0, 0])
    #expect(tree.visibleFolders == ["/r", "/r/a", "/r/a/c"])

    // Closing the parent hides its open child, which comes back with it.
    let closing = tree.toggle("/r/a")
    #expect(!closing)
    #expect(tree.visibleFolders == ["/r"])
    #expect(tree.rows.count == 3)
    let reopening = tree.toggle("/r/a")
    #expect(!reopening, "read already")
    #expect(tree.rows.map(\.depth) == [0, 1, 2, 0, 0])

    // Pruning drops what cannot be seen.
    _ = tree.toggle("/r/a")
    tree.prune()
    #expect(Set(tree.listings.keys) == ["/r"])
}

@Test func aDirectoryWatcherNamesTheFolderThatChanged() async throws {
    let root = try scratchFolder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    let heard = Folders()
    // Spelled through `/tmp`, which FSEvents reports as `/private/tmp`.
    let spelled = root.replacingOccurrences(of: "/private/tmp", with: "/tmp")
    let watcher = DirectoryWatcher.watch(root: spelled, queue: .global(), latency: 0.05) { heard.add($0) }
    #expect(watcher?.root == root)
    try await Task.sleep(for: .milliseconds(300))
    try "x".write(toFile: root + "/src/deep/new.c", atomically: false, encoding: .utf8)
    for _ in 0..<40 where !heard.contains(root + "/src/deep") { try await Task.sleep(for: .milliseconds(50)) }
    #expect(heard.contains(root + "/src/deep"))
    watcher?.stop()
}

@Test func folderEventsLoseTheirTrailingSlash() {
    #expect(DirectoryWatcher.trimmed("/a/b/") == "/a/b")
    #expect(DirectoryWatcher.trimmed("/") == "/")
}

private final class Folders: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: Set<String> = []
    private var everything = false
    func add(_ change: DirectoryWatcher.Change) {
        lock.withLock {
            switch change {
            case .folders(let folders): seen.formUnion(folders)
            case .everything: everything = true
            }
        }
    }
    func contains(_ path: String) -> Bool { lock.withLock { everything || seen.contains(path) } }
}
