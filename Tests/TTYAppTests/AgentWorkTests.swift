import AppKit
import Foundation
import TTYIntegrations
import TTYPty
import TTYRender
import TTYSession
import Testing

@testable import TTYApp

/// Runs git for a test's own repository, with an identity of its own.
private func git(_ arguments: [String], in folder: String) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments =
        ["-C", folder, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"] + arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
}

/// A repository with one committed file and a worktree kept inside it.
private struct Repo {
    let root: String
    var tree: String { root + "/.claude/worktrees/side" }

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("work-\(UUID().uuidString)/widgets")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let resolved = realpath(base.path, nil)!
        defer { free(resolved) }
        root = String(cString: resolved)
        try git(["init", "-q", "-b", "main"], in: root)
        try write("one\n", to: "Bar.swift")
        try git(["add", "."], in: root)
        try git(["commit", "-q", "-m", "first"], in: root)
        try git(["worktree", "add", "-q", "-b", "topic", tree], in: root)
    }

    func write(_ text: String, to file: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: root + "/" + file))
    }

    func remove() { try? FileManager.default.removeItem(atPath: (root as NSString).deletingLastPathComponent) }
}

@MainActor
private func pane(in directory: String, script: String = "sleep 30") throws -> TerminalView {
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    let session = try TerminalSession(
        .init(executable: "/bin/sh", arguments: ["/bin/sh", "-c", script], workingDirectory: directory),
        size: PtySize(
            columns: 30, rows: 6, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
            cellHeightPx: glyphs.glyphs.metrics.cellHeight))
    return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
}

@MainActor
private func agent(in directory: String, script: String = "sleep 30") throws -> TerminalView {
    let view = try pane(in: directory, script: script)
    view.receive([.programStatus(.init(state: .working, app: "claude-code"))], visible: true)
    _ = AgentRoster.shared.member(for: view)
    return view
}

@MainActor
private func settle(_ done: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(8)
    while !done() {
        guard Date() < deadline else { throw CocoaError(.fileReadUnknown) }
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// The agents and their files are the app's, shared by every window, so
/// these run one at a time.
@Suite(.serialized) @MainActor
struct AgentWorkTests {
    @Test func agentsInOneCheckoutShareItAndOnesInWorktreesDoNot() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let first = try agent(in: repo.root)
        let second = try agent(in: repo.root)
        let apart = try agent(in: repo.tree)
        defer { for view in [first, second, apart] { view.session.terminate() } }

        let overlap = try #require(AgentWork.shared.overlap(for: first))
        #expect(overlap.others.map { ObjectIdentifier($0.view) } == [ObjectIdentifier(second)])
        #expect(overlap.files.isEmpty)
        // Its folder is inside the first two's, and its checkout is not.
        #expect(AgentWork.shared.overlap(for: apart) == nil)
        #expect(AgentWork.shared.working(in: repo.root, grace: 3).count == 2)
        #expect(AgentWork.shared.working(in: repo.tree, grace: 3).count == 1)
    }

    @Test func aFileBothReportedIsContestedUntilItIsCommitted() async throws {
        let repo = try Repo()
        defer { repo.remove() }
        let first = try agent(in: repo.root)
        let second = try agent(in: repo.root)
        defer { for view in [first, second] { view.session.terminate() } }

        try repo.write("two\n", to: "Bar.swift")
        #expect(AgentWork.shared.report(repo.root + "/Bar.swift", by: first))
        #expect(AgentWork.shared.overlap(for: first)?.files == [])
        #expect(AgentWork.shared.report(repo.root + "/Bar.swift", by: second))
        #expect(AgentWork.shared.overlap(for: first)?.files == ["Bar.swift"])
        #expect(AgentWork.shared.overlap(for: second)?.files == ["Bar.swift"])

        // Still uncommitted: asking git changes nothing.
        AgentWork.shared.tick(now: Date().addingTimeInterval(10))
        try await Task.sleep(for: .milliseconds(400))
        #expect(AgentWork.shared.overlap(for: first)?.files == ["Bar.swift"])

        try git(["commit", "-q", "-am", "both"], in: repo.root)
        AgentWork.shared.tick(now: Date().addingTimeInterval(20))
        try await settle { AgentWork.shared.overlap(for: first)?.files == [] }
    }

    @Test func aWriteIsFiledUnderTheCheckoutItsFileIsIn() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let view = try agent(in: repo.root)
        let shell = try pane(in: repo.root)
        defer { for view in [view, shell] { view.session.terminate() } }
        #expect(AgentWork.shared.report(repo.tree + "/Bar.swift", by: view))
        #expect(AgentWork.shared.trails(in: repo.tree).authors.keys.sorted() == ["Bar.swift"])
        #expect(AgentWork.shared.trails(in: repo.root).authors.isEmpty)
        // No repository, no path, no agent: nothing recorded.
        #expect(!AgentWork.shared.report("/Bar.swift", by: view))
        #expect(!AgentWork.shared.report("Bar.swift", by: view))
        #expect(!AgentWork.shared.report(repo.root + "/Bar.swift", by: shell))
    }

    @Test func anAgentThatMovesIntoAWorktreeIsThere() async throws {
        let repo = try Repo()
        defer { repo.remove() }
        // The shell reports where it is once, then runs a job of its own in
        // the worktree, as an agent that enters one does.
        let view = try pane(
            in: repo.root,
            script: "printf '\\033]7;file://localhost\(repo.root)\\007'; set -m; (cd \(repo.tree) && exec sleep 30)")
        defer { view.session.terminate() }
        try await settle { view.session.process.foregroundProcess != nil && view.currentDirectory == repo.root }
        #expect(view.currentDirectory == repo.root, "a shell's own report stands while no agent runs")
        view.receive([.programStatus(.init(state: .working, app: "claude-code"))], visible: true)
        try await settle { view.currentDirectory == repo.tree }
    }

    @Test func theWorktreesSectionListsWhoIsInEach() throws {
        let repo = try Repo()
        defer { repo.remove() }
        try git(["worktree", "add", "-q", "-b", "idle", repo.root + "/../idle"], in: repo.root)
        let first = try agent(in: repo.root)
        let second = try agent(in: repo.tree)
        defer { for view in [first, second] { view.session.terminate() } }

        let section = WorktreesView()
        section.isActive = true
        section.occupants = {
            Dictionary(
                grouping: AgentWork.shared.agents().filter { $0.checkout?.root.hasPrefix(repo.root) == true },
                by: { $0.checkout!.root }
            ).mapValues { agents in
                agents.map {
                    .init(
                        view: $0.view, mark: AgentMark(colour: .systemTeal), mood: .working, name: $0.name,
                        isFocused: false)
                }
            }
        }
        section.follow(directory: repo.root, repository: repo.root)
        #expect(section.hasContent)
        #expect(section.badge == "3")
        #expect(section.trees.map(\.checkout.worktree) == [nil, "idle", "side"])
        #expect(section.shown.map(\.checkout.worktree) == [nil, "side"], "a tree with nobody in it is folded away")
        #expect(section.shown.map { section.next(in: $0) } == [first, second])
        #expect(section.shown.first?.isCurrent == true)
        // Outside a repository there is nothing to list.
        section.follow(directory: "/", repository: nil)
        #expect(!section.hasContent)
    }

    @Test func othersAreNamedOnce() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let views = try (0..<3).map { _ in try agent(in: repo.root) }
        defer { for view in views { view.session.terminate() } }
        let others = try #require(AgentWork.shared.overlap(for: views[0])).others
        #expect(AgentWork.names(of: others, besides: "Claude") == "2 other Claudes")
        #expect(AgentWork.names(of: [others[0]], besides: "Claude") == "another Claude")
        #expect(AgentWork.names(of: [others[0]], besides: "Codex") == "Claude")
        #expect(AgentWork.names(ofFiles: ["a/1", "b/2", "3", "4", "5"]) == "1, 2, 3 and 2 more")
    }
}

@MainActor
struct WorktreePlaceTests {
    @Test func aBranchNamedForItsWorktreeIsNotSaidTwice() {
        #expect(DirectoryBarView.label(worktree: "side", branch: "side") == ("side", nil))
        #expect(DirectoryBarView.label(worktree: "side", branch: "worktree-side") == ("side", nil))
        #expect(DirectoryBarView.label(worktree: "side", branch: "fix/side") == ("fix/side", nil))
        #expect(DirectoryBarView.label(worktree: "side", branch: "topic") == ("side", "topic"))
        #expect(DirectoryBarView.label(worktree: "side", branch: nil) == ("side", nil))
    }

    @Test func aWorktreeIsPlacedByItsRepositoryNotItsPath() throws {
        let repo = try Repo()
        defer { repo.remove() }
        let side = Checkout.containing(repo.tree)
        #expect(
            TabActivity.place(repo.tree, checkout: side, branch: "topic") == "widgets · worktree side · topic")
        #expect(TabActivity.place(repo.tree, checkout: side, branch: "side") == "widgets · worktree side")
        #expect(TabActivity.place("/tmp/x", checkout: nil, branch: "main") == "/tmp/x · main")
    }
}
