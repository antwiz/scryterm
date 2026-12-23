import Foundation
import Testing

@testable import TTYIntegrations

/// Real repositories, made by git itself: what a worktree looks like on
/// disk is git's to say, not this test's.
private func git(_ arguments: [String], in folder: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments =
        ["-C", folder, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        + arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
}

private func makeRepository() throws -> String {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("checkout-\(UUID().uuidString)/widgets")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let resolved = realpath(base.path, nil)!
    defer { free(resolved) }
    let root = String(cString: resolved)
    try git(["init", "-q", "-b", "main"], in: root)
    try git(["commit", "-q", "--allow-empty", "-m", "first"], in: root)
    return root
}

private func remove(_ root: String) {
    try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent)
}

struct CheckoutTests {
    @Test func theMainCheckoutIsNoWorktree() throws {
        let root = try makeRepository()
        defer { remove(root) }
        let checkout = try #require(Checkout.containing(root))
        #expect(checkout.root == root)
        #expect(checkout.worktree == nil)
        #expect(checkout.branch == "main")
        #expect(checkout.repository == "widgets")
        #expect(Checkout.all(of: checkout) == [checkout])
    }

    @Test func aWorktreeInsideItsRepositoryIsItsOwnCheckout() throws {
        let root = try makeRepository()
        defer { remove(root) }
        try git(["worktree", "add", "-q", "-b", "topic", ".claude/worktrees/side"], in: root)
        let deep = root + "/.claude/worktrees/side/Sources"
        try FileManager.default.createDirectory(atPath: deep, withIntermediateDirectories: true)

        let side = try #require(Checkout.containing(deep))
        #expect(side.root == root + "/.claude/worktrees/side")
        #expect(side.worktree == "side")
        #expect(side.branch == "topic")
        #expect(side.repository == "widgets")
        let main = try #require(Checkout.containing(root))
        #expect(side.common == main.common, "one repository")
        #expect(Checkout.all(of: main) == [main, side])
        #expect(Checkout.all(of: side) == [main, side], "the same list from either")
    }

    @Test func aFolderNamedForTheRepositoryIsKnownByTheOneAboveIt() throws {
        let root = try makeRepository()
        defer { remove(root) }
        let elsewhere = (root as NSString).deletingLastPathComponent + "/trees/d507/widgets"
        try git(["worktree", "add", "-q", "--detach", elsewhere], in: root)
        let tree = try #require(Checkout.containing(elsewhere))
        #expect(tree.worktree == "d507")
        #expect(tree.branch?.count == 7, "a detached HEAD shows its commit")
    }

    @Test func aWorktreeWhoseFolderIsGoneIsLeftOut() throws {
        let root = try makeRepository()
        defer { remove(root) }
        try git(["worktree", "add", "-q", "-b", "topic", "../gone"], in: root)
        try FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent + "/gone")
        let main = try #require(Checkout.containing(root))
        #expect(Checkout.all(of: main) == [main])
    }

    @Test func aSubmoduleIsARepositoryNotAWorktree() throws {
        let root = try makeRepository()
        let inner = try makeRepository()
        defer {
            remove(root)
            remove(inner)
        }
        try git(["-c", "protocol.file.allow=always", "submodule", "add", "-q", inner, "part"], in: root)
        let part = try #require(Checkout.containing(root + "/part"))
        #expect(part.worktree == nil)
        #expect(part.repository == "part")
    }

    @Test func worktreesOfABareRepositoryHaveNoMainCheckout() throws {
        let root = try makeRepository()
        defer { remove(root) }
        let base = (root as NSString).deletingLastPathComponent
        try git(["clone", "-q", "--bare", root, base + "/bare.git"], in: base)
        try git(["worktree", "add", "-q", "-b", "topic", base + "/tree"], in: base + "/bare.git")
        let tree = try #require(Checkout.containing(base + "/tree"))
        #expect(tree.worktree == "tree")
        #expect(Checkout.all(of: tree) == [tree])
    }

    @Test func headMovesWithACommit() throws {
        let root = try makeRepository()
        defer { remove(root) }
        let before = try #require(Checkout.head(of: root))
        try git(["commit", "-q", "--allow-empty", "-m", "second"], in: root)
        #expect(Checkout.head(of: root) != before)
    }

    @Test func outsideARepositoryThereIsNone() {
        #expect(Checkout.containing("/") == nil)
    }
}
