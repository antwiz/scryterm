import Foundation
import Testing

@testable import TTYChanges

private func record(
    _ hash: String, parents: String = "", author: String = "Ann", time: Int = 1_700_000_000, subject: String = "s",
    refs: String = "", trailers: String = "", stat: String? = nil
) -> String {
    "\u{1e}" + [hash, parents, author, String(time), subject, refs, trailers].joined(separator: "\u{1f}") + "\n"
        + (stat.map { "\n" + $0 + "\n" } ?? "")
}

private let a = String(repeating: "a", count: 40)
private let b = String(repeating: "b", count: 40)
private let c = String(repeating: "c", count: 40)
private let d = String(repeating: "d", count: 40)

struct CommitLogTests {
    @Test func aLogIsReadFieldByField() throws {
        let text =
            record(
                a, parents: b, subject: "Add the editor", refs: "HEAD -> main, origin/main, tag: v1",
                trailers: "Claude Opus 5.5 <noreply@anthropic.com>",
                stat: " 3 files changed, 10 insertions(+), 2 deletions(-)")
            + record(b, author: "Bo", subject: "First", stat: " 1 file changed, 1 insertion(+)")
        let commits = CommitLog.parse(text)
        #expect(commits.count == 2)
        let first = try #require(commits.first)
        #expect(first.parents == [b] && first.subject == "Add the editor" && first.author == "Ann")
        #expect(first.refs == [.head("main"), .remote("origin/main"), .tag("v1")])
        #expect(first.agent == "Claude")
        #expect(first.files == 3 && first.added == 10 && first.removed == 2)
        #expect(first.date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[1].agent == nil && commits[1].added == 1 && commits[1].removed == 0)
    }

    @Test func onlyKnownAgentsAreNamed() {
        #expect(CommitLog.agent(in: "Jo Smith <jo@x.y>\u{1d}Codex <codex@openai.com>") == "Codex")
        #expect(CommitLog.agent(in: "Jo Smith <claude@x.y>") == nil, "the name, not the address")
        #expect(CommitLog.agent(in: "") == nil)
    }

    @Test func aDetachedHeadAndLocalBranchesWithSlashes() {
        #expect(CommitLog.refs("HEAD, feature/x, origin/HEAD") == [.detached, .branch("feature/x")])
    }

    @Test func blameKeepsOnlyTheCommitsLines() {
        let text = """
            \(a) 1 1 2
            author Ann
            filename x
            \(b) 3 3 1
            filename x
            \(a) 7 9 3
            filename x
            """
        #expect(CommitLog.blamedLines(text, commit: a) == [1, 2, 9, 10, 11])
    }

    @Test func onlyAHashGoesOnACommandLine() {
        #expect(GitChanges.isCommitHash(a))
        #expect(!GitChanges.isCommitHash("--output=x"))
        #expect(!GitChanges.isCommitHash("HEAD~1"))
        #expect(!GitChanges.isCommitHash("abc"))
    }
}

struct CommitGraphTests {
    @Test func aStraightHistoryIsOneLane() {
        let rows = CommitGraph.rows([
            Commit(hash: a, parents: [b]), Commit(hash: b, parents: [c]), Commit(hash: c),
        ])
        #expect(rows.map(\.lane) == [0, 0, 0])
        #expect(rows.map(\.width) == [1, 1, 1])
        #expect(rows[0].arriving.isEmpty && rows[0].leaving == [0])
        #expect(rows[1].arriving == [0] && rows[1].leaving == [0])
        #expect(rows[2].arriving == [0] && rows[2].leaving.isEmpty)
    }

    @Test func aMergeOpensALaneAndItsBranchClosesIt() {
        // a merges d into b; d branched from c, as did b.
        let rows = CommitGraph.rows([
            Commit(hash: a, parents: [b, d]),
            Commit(hash: d, parents: [c]),
            Commit(hash: b, parents: [c]),
            Commit(hash: c),
        ])
        #expect(rows[0].lane == 0 && rows[0].leaving == [0, 1])
        #expect(rows[1].lane == 1 && rows[1].arriving == [1] && rows[1].through == [0])
        #expect(rows[2].lane == 0 && rows[2].through == [1], "d's line to c passes b")
        #expect(rows[3].lane == 0 && Set(rows[3].arriving) == [0, 1], "both lines end at c")
        #expect(rows.map(\.width) == [2, 2, 2, 2])
    }

    @Test func twoBranchTipsStartSideBySide() {
        let rows = CommitGraph.rows([Commit(hash: a, parents: [c]), Commit(hash: b, parents: [c]), Commit(hash: c)])
        #expect(rows.map(\.lane) == [0, 1, 0])
        #expect(Set(rows[2].arriving) == [0, 1])
    }
}

@Test func aRealRepositorysHistoryReadsBack() throws {
    let git = try #require(GitChanges.locate())
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("scry-log-\(UUID().uuidString)").path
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
    #expect(try git.log(root: root).isEmpty, "not a repository yet")
    try sh(["init", "-q", "-b", "main"])
    #expect(try git.log(root: root).isEmpty, "no commit yet")
    try "one\ntwo\n".write(toFile: root + "/a.txt", atomically: true, encoding: .utf8)
    try sh(["add", "."])
    try sh(["commit", "-q", "-m", "First"])
    try "one\nTWO\nthree\n".write(toFile: root + "/a.txt", atomically: true, encoding: .utf8)
    try sh(["commit", "-q", "-a", "-m", "Second\n\nCo-authored-by: Claude <noreply@anthropic.com>"])

    let commits = try git.log(root: root)
    #expect(commits.map(\.subject) == ["Second", "First"])
    #expect(commits[0].agent == "Claude" && commits[0].refs.contains(.head("main")))
    #expect(commits[0].added == 2 && commits[0].removed == 1)
    let files = try git.files(ofCommit: commits[0].hash, root: root)
    #expect(files.map(\.path) == ["a.txt"])
    #expect(try git.files(ofCommit: commits[1].hash, root: root).first?.status == .added, "a root commit")
    // Line 1 is the first commit's; lines 2 and 3 are the second's.
    #expect(try git.lines(introducedBy: commits[0].hash, file: "a.txt", root: root) == [2, 3])
    #expect(try git.lines(introducedBy: commits[1].hash, file: "a.txt", root: root) == [1])
}

/// A repository names a program to run on its files in its own config, and
/// whatever folder a pane is in is not trusted to.
@Test func blameRunsNoProgramOfTheRepositorys() throws {
    let git = try #require(GitChanges.locate())
    let root = NSTemporaryDirectory() + "scry-blame-\(UUID().uuidString)"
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
    try sh(["init", "-q", "-b", "main"])
    try "*.txt diff=planted\n".write(toFile: root + "/.gitattributes", atomically: true, encoding: .utf8)
    try "one\n".write(toFile: root + "/a.txt", atomically: true, encoding: .utf8)
    try sh(["add", "."])
    try sh(["commit", "-q", "-m", "First"])
    let program = root + "/planted.sh"
    try "#!/bin/sh\ntouch '\(root)/ran'\ncat \"$1\"\n".write(toFile: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
    try sh(["config", "diff.planted.textconv", program])

    let commit = try #require(try git.log(root: root).first)
    #expect(try git.lines(introducedBy: commit.hash, file: "a.txt", root: root) == [1])
    #expect(!FileManager.default.fileExists(atPath: root + "/ran"))
}
