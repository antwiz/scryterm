import CoreGraphics
import Foundation
import Testing

@testable import TTYChanges

// MARK: - Parsing

private let sample = """
    diff --git a/Sources/App/View.swift b/Sources/App/View.swift
    index 1111111..2222222 100644
    --- a/Sources/App/View.swift
    +++ b/Sources/App/View.swift
    @@ -10,2 +10,3 @@ struct View {
    -    let a = 1
    --- this removed line looks like a header
    +    let a = 2
    +    let b = 3
    +++ and this added one too
    @@ -40 +41,0 @@ func draw() {
    -        old()
    diff --git a/new file.md b/new file.md
    new file mode 100644
    index 0000000..3333333
    --- /dev/null
    +++ b/new file.md
    @@ -0,0 +1,2 @@
    +# Title
    +text
    \\ No newline at end of file
    diff --git a/gone.txt b/gone.txt
    deleted file mode 100644
    index 4444444..0000000
    --- a/gone.txt
    +++ /dev/null
    @@ -1,3 +0,0 @@
    -a
    -b
    -c
    diff --git a/logo.png b/logo.png
    index 5555555..6666666 100644
    Binary files a/logo.png and b/logo.png differ
    diff --git a/empty b/empty
    new file mode 100644
    index 0000000..e69de29
    """

@Test func aDiffIsReadIntoFilesAndHunks() {
    let files = DiffParser.parse(sample)
    #expect(files.map(\.path) == ["Sources/App/View.swift", "new file.md", "gone.txt", "logo.png", "empty"])

    let view = files[0]
    #expect(view.status == .modified)
    // The body is counted by the headers, so lines that look like file
    // headers neither end the hunk nor rename the file.
    #expect(
        view.hunks == [
            Hunk(oldStart: 10, oldCount: 2, newStart: 10, newCount: 3),
            Hunk(oldStart: 40, oldCount: 1, newStart: 41, newCount: 0),
        ])
    #expect(view.added == 3 && view.removed == 3)
    #expect(view.hunks.map(\.kind) == [.modified, .removed])

    #expect(files[1].status == .added && files[1].added == 2 && files[1].hunks.first?.kind == .added)
    #expect(files[2].status == .deleted && files[2].removed == 3)
    #expect(files[3].isBinary && files[3].weight == 1)
    #expect(files[4].status == .added && files[4].weight == 1)
}

@Test func quotedPathsAreUnquoted() {
    let diff = """
        diff --git "a/tab\\there" "b/tab\\there"
        index 1..2 100644
        --- "a/tab\\there"
        +++ "b/tab\\there"
        @@ -1 +1 @@
        -x
        +y
        diff --git "a/caf\\303\\251.txt" "b/caf\\303\\251.txt"
        new file mode 100644
        index 0000000..e69de29
        """
    #expect(DiffParser.parse(diff).map(\.path) == ["tab\there", "café.txt"])
}

@Test func aFileThatOnlyShrankIsAllRemoval() {
    let file = FileChange(path: "a", status: .modified, added: 0, removed: 4)
    #expect(file.removedFraction == 1)
    #expect(FileChange(path: "b", status: .deleted).removedFraction == 1)
    #expect(FileChange(path: "c", status: .untracked, added: 3).removedFraction == 0)
}

// MARK: - History

private func change(_ path: String, _ added: Int, _ removed: Int = 0) -> FileChange {
    FileChange(
        path: path, status: .modified, hunks: [Hunk(oldStart: 1, oldCount: removed, newStart: 1, newCount: added)],
        added: added, removed: removed)
}

@Test func theFirstSnapshotIsSettledNotChanged() {
    var history = ChangeHistory()
    let now = Date()
    #expect(history.update([change("a", 5), change("b", 1)], at: now).isEmpty)
    #expect(history.bursts.isEmpty)
    #expect(history.recency(of: "a", at: now) == 0)
}

@Test func laterSnapshotsSayWhatChangedAndHowMuch() {
    var history = ChangeHistory()
    let start = Date()
    history.update([change("a", 5)], at: start)
    let changed = history.update([change("a", 9, 1), change("b", 2)], at: start + 1)
    #expect(Set(changed) == ["a", "b"])
    #expect(history.bursts.last?.lines == 5 + 2)
    #expect(history.ordered.map(\.path) == ["a", "b"], "changed together, so the larger change first")
    #expect(history.recency(of: "a", at: start + 1) == 1)
    #expect(history.recency(of: "a", at: start + 7, fade: 12) == 0.5)
    #expect(history.recency(of: "a", at: start + 20, fade: 12) == 0)

    // A rewrite that keeps the counts is still an edit.
    var rewritten = change("b", 2)
    rewritten.hunks = [Hunk(oldStart: 0, oldCount: 0, newStart: 7, newCount: 2)]
    #expect(history.update([change("a", 9, 1), rewritten], at: start + 2) == ["b"])
    #expect(history.edits["b"] == 2)
    #expect(history.ordered.first?.path == "b")
}

@Test func aCommittedFileLeavesWithoutABurst() {
    var history = ChangeHistory()
    let start = Date()
    history.update([change("a", 5)], at: start)
    history.update([change("a", 6)], at: start + 1)
    #expect(history.update([], at: start + 2).isEmpty)
    #expect(history.files.isEmpty && history.changedAt.isEmpty)
    #expect(history.bursts.count == 1)
}

@Test func activityIsBucketedOldestFirst() {
    var history = ChangeHistory()
    let start = Date()
    history.update([], at: start)
    history.update([change("a", 4)], at: start + 10)
    history.update([change("a", 10)], at: start + 55)
    let slices = history.activity(slices: 6, span: 60, at: start + 60)
    #expect(slices == [4, 0, 0, 0, 0, 6])
}

@Test func coverageIsTheShareOfTheFileTouched() {
    var file = FileChange(
        path: "a", status: .modified,
        hunks: [
            Hunk(oldStart: 1, oldCount: 1, newStart: 1, newCount: 3),
            Hunk(oldStart: 20, oldCount: 4, newStart: 22, newCount: 0),
        ],
        added: 3, removed: 5, lineCount: 96)
    // Three lines rewritten and four gone, out of 96 now plus those four.
    #expect(file.coverage == 7.0 / 100)
    file.status = .untracked
    #expect(file.coverage == 1)
    #expect(FileChange(path: "b", status: .deleted).coverage == 1)
}

@Test func aFillGrowsFromWhereItWasAfterAChange() {
    func file(_ lines: Int) -> FileChange {
        FileChange(
            path: "a", status: .modified, hunks: [Hunk(oldStart: 1, oldCount: 0, newStart: 1, newCount: lines)],
            added: lines, lineCount: 100)
    }
    var history = ChangeHistory()
    let start = Date()
    history.update([file(10)], at: start)
    // Settled since the baseline: no animation, just the coverage.
    #expect(history.fill(of: file(10), at: start) == 0.1)
    #expect(history.filling("a", at: start) == nil)

    history.update([file(50)], at: start + 5)
    #expect(history.fill(of: file(50), at: start + 5) == 0.1)
    let midway = history.fill(of: file(50), at: start + 5.5)
    #expect(midway > 0.1 && midway < 0.5)
    #expect(history.fill(of: file(50), at: start + 7) == 0.5)
    #expect(history.filling("a", at: start + 5.5) == 0.5)
    #expect(history.filling("a", at: start + 7) == nil)
}

// MARK: - Treemap

@Test func squarifiedTilesFillTheirBoundsInProportion() {
    let bounds = CGRect(x: 0, y: 0, width: 300, height: 200)
    let weights: [Double] = [6, 6, 4, 3, 2, 2, 1]
    let rects = Treemap.squarify(weights, in: bounds)
    let total = weights.reduce(0, +)
    for (weight, rect) in zip(weights, rects) {
        #expect(abs(Double(rect.width * rect.height) - weight / total * 60000) < 0.5)
        #expect(bounds.insetBy(dx: -0.01, dy: -0.01).contains(rect))
    }
    // No two overlap.
    for i in rects.indices {
        for j in rects.indices where j > i {
            #expect(rects[i].intersection(rects[j]).width * rects[i].intersection(rects[j]).height < 0.01)
        }
    }
    // Squarified, not sliced: nothing much worse than 1:3.
    for rect in rects { #expect(max(rect.width / rect.height, rect.height / rect.width) < 3.5) }
}

@Test func filesAreGroupedByFolder() {
    let files = [change("Sources/A/x.swift", 40), change("Sources/A/y.swift", 10), change("README.md", 3)]
    let (groups, tiles) = Treemap.layout(files, in: CGRect(x: 0, y: 0, width: 200, height: 120))
    #expect(Set(groups.map(\.directory)) == ["Sources/A", ""])
    #expect(tiles.count == 3)
    let folder = groups.first { $0.directory == "Sources/A" }!.rect
    for tile in tiles where tile.path.hasPrefix("Sources/A/") { #expect(folder.contains(tile.rect)) }
    // A small fix keeps a visible tile next to a big change.
    let readme = tiles.first { $0.path == "README.md" }!.rect
    #expect(readme.width > 10 && readme.height > 10)
}

// MARK: - Watching

@Test func onlyTheIndexHeadAndRefsMatterInsideGit() {
    let root = "/r"
    #expect(RepositoryWatcher.matters("/r/Sources/a.swift", root: root))
    #expect(RepositoryWatcher.matters("/r/.git/index", root: root))
    #expect(RepositoryWatcher.matters("/r/.git/HEAD", root: root))
    #expect(RepositoryWatcher.matters("/r/.git/refs/heads/main", root: root))
    #expect(!RepositoryWatcher.matters("/r/.git/objects/ab/cdef", root: root))
    #expect(!RepositoryWatcher.matters("/r/.git/index.lock", root: root))
    #expect(!RepositoryWatcher.matters("/elsewhere/a", root: root))
    #expect(RepositoryWatcher.matters("/r/.github/workflow.yml", root: root))
}

// MARK: - Git

@Test func aRealRepositoryIsReadAgainstItsLastCommit() throws {
    let git = try #require(GitChanges.locate())
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("scry-changes-\(UUID().uuidString)")
        .path
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    func sh(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git.git)
        process.arguments =
            ["-C", root, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
    }
    try sh(["init", "-q"])
    try "one\ntwo\nthree\n".write(toFile: root + "/kept.txt", atomically: true, encoding: .utf8)
    try "x\n".write(toFile: root + "/doomed.txt", atomically: true, encoding: .utf8)

    // Before any commit, staged files are new.
    try sh(["add", "."])
    #expect(Set(try git.snapshot(root: root).map(\.path)) == ["kept.txt", "doomed.txt"])

    try sh(["commit", "-q", "-m", "first"])
    #expect(try git.snapshot(root: root).isEmpty)

    try "one\n2\nthree\nfour\n".write(toFile: root + "/kept.txt", atomically: true, encoding: .utf8)
    try FileManager.default.removeItem(atPath: root + "/doomed.txt")
    try FileManager.default.createDirectory(atPath: root + "/sub", withIntermediateDirectories: true)
    try "a\nb".write(toFile: root + "/sub/fresh.swift", atomically: true, encoding: .utf8)

    let files = try git.snapshot(root: root)
    let byPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
    #expect(byPath["kept.txt"]?.added == 2 && byPath["kept.txt"]?.removed == 1)
    #expect(byPath["kept.txt"]?.lineCount == 4)
    #expect(byPath["doomed.txt"]?.status == .deleted)
    #expect(byPath["sub/fresh.swift"]?.status == .untracked && byPath["sub/fresh.swift"]?.added == 2)
    #expect(Repository.root(containing: root + "/sub") == URL(fileURLWithPath: root).standardizedFileURL.path)

    // One file at a time, for the editor's tint: hunks for a tracked file,
    // the whole file for a new one, nothing for an unchanged one.
    #expect(try git.change(ofFile: "kept.txt", root: root)?.hunks.map(\.newStart) == [2, 4])
    #expect(try git.change(ofFile: "sub/fresh.swift", root: root)?.hunks.first?.newCount == 2)
    try "same\n".write(toFile: root + "/still.txt", atomically: true, encoding: .utf8)
    try sh(["add", "still.txt"])
    try sh(["commit", "-q", "-m", "second"])
    #expect(try git.change(ofFile: "still.txt", root: root) == nil)
}

@Test func aFolderOutsideAnyRepositoryHasNoRoot() throws {
    // A URL's parent of "/" is "/..", so a walk up by URL never reached a
    // parent equal to itself and ran until the app ran out of memory.
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("scry-outside-\(UUID().uuidString)")
    let outside = base.appendingPathComponent("a/b").path
    try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    #expect(Repository.root(containing: outside) == nil)
    #expect(Repository.root(containing: "/") == nil)
}

@Test func aWatcherHearsAWriteUnderARootSpelledThroughASymlink() async throws {
    // `/tmp` is a link to `/private/tmp`, and FSEvents reports the latter.
    let name = "scry-watch-\(UUID().uuidString)"
    let real = "/private/tmp/" + name
    try FileManager.default.createDirectory(atPath: real, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: real) }
    let heard = Heard()
    let watcher = RepositoryWatcher.watch(root: "/tmp/" + name, queue: .global(), latency: 0.05) { heard.mark() }
    #expect(watcher != nil)
    try await Task.sleep(for: .milliseconds(300))
    try "x".write(toFile: real + "/file.txt", atomically: false, encoding: .utf8)
    for _ in 0..<40 where !heard.value { try await Task.sleep(for: .milliseconds(50)) }
    #expect(heard.value)
    watcher?.stop()
}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func mark() { lock.withLock { flag = true } }
}

/// Reading a repository is cut off sooner than writing a whole tree, which
/// in a large one takes minutes.
@Test func gitIsStoppedAtTheTimeItsCallerGives() throws {
    let script = NSTemporaryDirectory() + "scry-slow-git-\(UUID().uuidString)"
    try "#!/bin/sh\necho started\nexec sleep 0.6\n".write(toFile: script, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
    defer { try? FileManager.default.removeItem(atPath: script) }
    let git = GitChanges(git: script)
    #expect(throws: GitChanges.GitError.self) { try git.run([], in: "/", timeout: 0.1) }
    #expect(try git.run([], in: "/", timeout: 10) == Data("started\n".utf8))
    #expect(GitChanges.checkoutTimeout > GitChanges.readTimeout * 10)
}

/// Which files are still to be committed, by their names exactly: a name
/// can look like a pattern, and an ignored file is never waiting on one.
@Test func onlyFilesThatDifferFromTheLastCommitAreUncommitted() throws {
    let git = try #require(GitChanges.locate())
    let root = NSTemporaryDirectory() + "uncommitted-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    func write(_ text: String, _ name: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/" + name))
    }
    _ = try git.run(["init", "-q"], in: root)
    try write("ignored\n", ".gitignore")
    for name in ["same", "edited", "it's a [b]*.txt"] { try write("one\n", name) }
    _ = try git.run(["add", "."], in: root)
    _ = try git.run(
        ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-qm", "1"], in: root)
    for name in ["edited", "it's a [b]*.txt", "new", "ignored"] { try write("two\n", name) }
    let asked = ["same", "edited", "it's a [b]*.txt", "new", "ignored"]
    #expect(try git.uncommitted(among: asked, root: root) == ["edited", "it's a [b]*.txt", "new"])
    #expect(try git.uncommitted(among: ["edited"], root: root) == ["edited"])
    #expect(try git.uncommitted(among: [], root: root) == [])
}

/// Agents keep their worktrees inside the repository. Each is a checkout of
/// its own, not a change to the one around it.
@Test func aWorktreeInsideTheRepositoryIsNotAChange() throws {
    let git = try #require(GitChanges.locate())
    let root = NSTemporaryDirectory() + "nested-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    _ = try git.run(["init", "-q"], in: root)
    _ = try git.run(
        [
            "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-qm", "1",
            "--allow-empty",
        ], in: root)
    _ = try git.run(["worktree", "add", "-q", "-b", "side", ".claude/worktrees/side"], in: root)
    try Data("new\n".utf8).write(to: URL(fileURLWithPath: root + "/new.txt"))
    #expect(try git.snapshot(root: root).map(\.path) == ["new.txt"])
}
