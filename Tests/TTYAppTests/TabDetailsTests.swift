import Foundation
import TTYTheme
import Testing

@testable import TTYApp

private func repository(head: String, at path: String = "") throws -> URL {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("branch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(
        at: root.appendingPathComponent(".git"), withIntermediateDirectories: true
    )
    try head.write(to: root.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
    return root
}

@Test func theBranchIsReadFromHead() throws {
    let root = try repository(head: "ref: refs/heads/feature/tabs\n")
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(BranchCache.read(from: root.path) == "feature/tabs")

    // From anywhere inside the repository.
    let nested = root.appendingPathComponent("Sources/App")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    #expect(BranchCache.read(from: nested.path) == "feature/tabs")
}

@Test func aDetachedHeadShowsAShortCommit() throws {
    let root = try repository(head: "0123456789abcdef0123456789abcdef01234567\n")
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(BranchCache.read(from: root.path) == "0123456")
}

@Test func aWorktreeFollowsItsGitdirPointer() throws {
    let main = try repository(head: "ref: refs/heads/main\n")
    defer { try? FileManager.default.removeItem(at: main) }
    let worktreeGit = main.appendingPathComponent(".git/worktrees/side")
    try FileManager.default.createDirectory(at: worktreeGit, withIntermediateDirectories: true)
    try "ref: refs/heads/side\n".write(
        to: worktreeGit.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8
    )
    let worktree = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("worktree-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: worktree) }
    try "gitdir: \(worktreeGit.path)\n".write(
        to: worktree.appendingPathComponent(".git"), atomically: true, encoding: .utf8
    )
    #expect(BranchCache.read(from: worktree.path) == "side")
}

@Test func outsideARepositoryThereIsNoBranch() {
    #expect(BranchCache.read(from: "/") == nil)
}

@Test func branchesAreCachedForAMoment() throws {
    let root = try repository(head: "ref: refs/heads/one\n")
    defer { try? FileManager.default.removeItem(at: root) }
    var cache = BranchCache()
    let start = Date()
    #expect(cache.branch(for: root.path, now: start) == "one")
    try "ref: refs/heads/two\n".write(
        to: root.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8
    )
    #expect(cache.branch(for: root.path, now: start.addingTimeInterval(1)) == "one")
    #expect(cache.branch(for: root.path, now: start.addingTimeInterval(3)) == "two")
}

@MainActor
@Test func reportedDirectoriesAreParsedAndShortened() {
    #expect(TabDetails.path(fromReported: "file://host.local/Users/me/src") == "/Users/me/src")
    #expect(TabDetails.path(fromReported: "/var/log") == "/var/log")
    #expect(TabDetails.path(fromReported: "nonsense") == nil)
    #expect(TabDetails.abbreviate(NSHomeDirectory() + "/Projects") == "~/Projects")
    #expect(TabDetails.abbreviate(NSHomeDirectory()) == "~")
}

@MainActor
@Test func aShellsOwnUserAndHostLeaveTheTitle() {
    func title(_ raw: String?, _ directory: String? = nil) -> String? {
        TabDetails.title(raw, directory: directory, user: "me", host: "Laptop.local")
    }
    #expect(title("me@Laptop:~/src/app") == "~/src/app")
    #expect(title("me@laptop:~/src/app", "~/src/app") == "app", "the path is on the line below")
    #expect(title("me@Laptop:~", "~") == "~")
    // Another machine, or another user, is worth saying.
    #expect(title("me@server:~/src") == "me@server:~/src")
    #expect(title("root@Laptop:/etc") == "root@Laptop:/etc")
    #expect(title("vim notes.md", "~/src") == "vim notes.md")
    #expect(title(nil, "/var/log") == "log")
    #expect(title(nil) == nil)
    // The tab draws an agent's state, so its title keeps only the task.
    #expect(title("◐ Add rate limiting", "~/src/ferry") == "Add rate limiting")
    #expect(title("✳ Claude Code", "~/src/ferry") == "ferry", "no task: the folder")
    #expect(title("[ ! ] Action Required", "~/src/ferry") == "ferry")
}
