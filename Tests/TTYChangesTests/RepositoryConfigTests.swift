import Foundation
import Testing

@testable import TTYChanges

// A repository's own config, and a user's, changes what git does and how it
// writes it. Neither may run a program or change what is read back.

/// A repository in a folder of its own, driven through a shell with none of
/// the user's config.
private struct Scratch {
    let root: String

    init(_ script: String) throws {
        root = RepositoryWatcher.realPath(NSTemporaryDirectory()) + "/scry-config-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        try sh("git init -q -b main\n" + script)
    }

    func sh(_ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-ec", script]
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        process.environment = [
            "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": root, "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0, "the test's own repository could not be made")
    }

    func remove() { try? FileManager.default.removeItem(atPath: root) }
    func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root + "/" + path) }
    func commit(_ files: String) -> String { "\(files)\ngit add .\ngit commit -qm 1\n" }
}

@Test func aFileWithWindowsLineEndingsDoesNotHideTheOnesAfterIt() throws {
    guard let git = GitChanges.locate() else { return }
    let repository = try Scratch(
        """
        printf 'one\\r\\ntwo\\r\\n' > a.txt; echo x > b.txt; echo y > c.txt
        git add .; git commit -qm 1
        printf 'ONE\\r\\ntwo\\r\\n' > a.txt; echo X > b.txt; echo Y > c.txt
        """)
    defer { repository.remove() }
    let changes = try git.snapshot(root: repository.root)
    #expect(changes.map(\.path) == ["a.txt", "b.txt", "c.txt"])
    #expect(changes.map(\.added) == [1, 1, 1])
    #expect(changes.map(\.removed) == [1, 1, 1])
}

@Test(arguments: ["diff.mnemonicPrefix true", "diff.noprefix true", "diff.dstPrefix new/"])
func howAUserHasDiffsWrittenDoesNotChangeAPath(_ setting: String) throws {
    guard let git = GitChanges.locate() else { return }
    let repository = try Scratch(
        """
        mkdir src b; echo 1 > src/m.txt; echo 1 > b/n.txt; echo 1 > gone.txt
        git add .; git commit -qm 1
        echo 2 > src/m.txt; echo 2 > b/n.txt; rm gone.txt
        git config \(setting)
        """)
    defer { repository.remove() }
    #expect(try git.snapshot(root: repository.root).map(\.path).sorted() == ["b/n.txt", "gone.txt", "src/m.txt"])
}

@Test func readingTheLogRunsNoSignatureProgram() throws {
    guard let git = GitChanges.locate() else { return }
    let repository = try Scratch(
        """
        echo 1 > f; git add .; git commit -qm 1
        printf '#!/bin/sh\\ntouch "%s/ran"\\n' "$PWD" > planted.sh; chmod +x planted.sh
        git cat-file commit HEAD | awk 'NF==0 && !d {
          print "gpgsig -----BEGIN PGP SIGNATURE-----\\n \\n abc\\n -----END PGP SIGNATURE-----"; d=1 } { print }' > signed
        git update-ref HEAD $(git hash-object -t commit -w --stdin < signed)
        git config log.showSignature true; git config gpg.program "$PWD/planted.sh"
        """)
    defer { repository.remove() }
    let commit = try #require(try git.log(root: repository.root).first)
    _ = try git.files(ofCommit: commit.hash, root: repository.root)
    #expect(!repository.has("ran"))
}

/// A partial clone fetches what it lacks when it is read, through a program
/// the repository names.
@Test func readingAPartialCloneConnectsToNothing() throws {
    guard let git = GitChanges.locate() else { return }
    let repository = try Scratch(
        """
        echo 1 > f; git add .; git commit -qm 1
        printf '#!/bin/sh\\ntouch "%s/ran"\\nexit 1\\n' "$PWD" > planted.sh; chmod +x planted.sh
        blob=$(git rev-parse HEAD:f)
        rm -f .git/objects/$(echo $blob | cut -c1-2)/$(echo $blob | cut -c3-)
        git config core.repositoryformatversion 1; git config extensions.partialClone origin
        git config remote.origin.url ssh://nowhere.invalid/x; git config remote.origin.promisor true
        git config core.sshCommand "$PWD/planted.sh"; git config protocol.ssh.allow always
        echo 2 > f
        """)
    defer { repository.remove() }
    _ = try? git.snapshot(root: repository.root)
    _ = try? git.change(ofFile: "f", root: repository.root)
    #expect(!repository.has("ran"))
}

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var times = 0
    func add() { lock.withLock { times += 1 } }
    var count: Int { lock.withLock { times } }
}

/// Its `HEAD` and index are not under it, nor are the refs.
@Test func aCommitInALinkedWorktreeIsNoticed() async throws {
    let repository = try Scratch(
        "echo 1 > f; git add .; git commit -qm 1; git worktree add -q wt; echo 2 >> wt/f; git -C wt add f")
    defer { repository.remove() }
    // What was just written is reported for a moment after watching begins.
    try await Task.sleep(for: .milliseconds(600))
    let heard = Heard()
    let watcher = try #require(
        RepositoryWatcher.watch(root: repository.root + "/wt", queue: DispatchQueue(label: "test.watch")) {
            heard.add()
        })
    defer { watcher.stop() }
    try await Task.sleep(for: .milliseconds(600))
    let before = heard.count
    try repository.sh("git -C wt commit -qm 2")
    for _ in 0..<60 where heard.count == before { try await Task.sleep(for: .milliseconds(50)) }
    #expect(heard.count > before)
}

@Test func anotherWorktreesStateSaysNothingAboutThisOne() throws {
    let repository = try Scratch(
        "echo 1 > f; git add .; git commit -qm 1; git worktree add -q one; git worktree add -q two")
    defer { repository.remove() }
    #expect(GitFolders(outside: repository.root) == nil, "a plain checkout keeps its own")
    let folders = try #require(GitFolders(outside: repository.root + "/one"))
    let shared = repository.root + "/.git"
    #expect(folders.common == shared)
    #expect(folders.own == shared + "/worktrees/one")
    #expect(RepositoryWatcher.matters(shared + "/worktrees/one/HEAD", in: folders))
    #expect(RepositoryWatcher.matters(shared + "/refs/heads/one", in: folders))
    #expect(!RepositoryWatcher.matters(shared + "/worktrees/two/HEAD", in: folders))
    #expect(!RepositoryWatcher.matters(shared + "/index", in: folders))
    #expect(!RepositoryWatcher.matters(shared + "/refs/heads/one.lock", in: folders))
}
