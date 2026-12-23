import Foundation
import Testing

@testable import TTYIntegrations

private func fixture(_ name: String) -> Data {
    let url = Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil)!
    return try! Data(contentsOf: url)
}

/// A stub that answers by URL path, so a test does not depend on the order
/// a source asks in. Unknown paths are a 404.
private func routes(_ table: [String: HTTPResponse], count: Int = 32) -> StubTransport {
    let responder: StubTransport.Responder = { request in
        let path = request.url.path
        return table.first { path.hasSuffix($0.key) }?.value ?? HTTPResponse(status: 404)
    }
    return StubTransport(Array(repeating: responder, count: count))
}

private func ok(_ name: String, etag: String? = nil) -> HTTPResponse {
    HTTPResponse(status: 200, headers: etag.map { ["ETag": $0] } ?? [:], body: fixture(name))
}

struct RemoteTests {
    @Test func everySpellingOfARemoteParses() {
        for url in [
            "git@github.com:owner/repo.git", "ssh://git@github.com:22/owner/repo.git", "https://github.com/owner/repo",
            "https://user@github.com/owner/repo.git/",
        ] {
            let remote = Remote(url: url)
            #expect(remote?.host == "github.com", "\(url)")
            #expect(remote?.path == "owner/repo", "\(url)")
        }
        #expect(Remote(url: "git@gitlab.example.com:group/sub/project.git")?.path == "group/sub/project")
        #expect(Remote(url: "/local/path/repo.git") == nil)
        #expect(Remote(url: "https://github.com/onlyowner") == nil)
    }
}

struct RepositoryTests {
    private func repository(files: [String: String]) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scry-repo-\(UUID().uuidString)").path
        for (path, text) in files {
            let url = URL(fileURLWithPath: root + "/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }

    @Test func theBranchCommitRemoteAndPushedCommitAreReadFromDotGit() throws {
        let sha = String(repeating: "a", count: 40)
        let pushed = String(repeating: "b", count: 40)
        let root = try repository(files: [
            ".git/HEAD": "ref: refs/heads/feature/x\n",
            ".git/refs/heads/feature/x": sha + "\n",
            ".git/packed-refs": "# pack-refs\n\(pushed) refs/remotes/upstream/feature/x\n",
            ".git/config": """
            [core]
            \tbare = false
            [remote "upstream"]
            \turl = git@gitlab.com:group/project.git
            [branch "feature/x"]
            \tremote = upstream
            """,
            ".gitlab-ci.yml": "stages: [test]\n",
        ])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let repository = try #require(GitRepository.read(root: root))
        #expect(repository.branch == "feature/x")
        #expect(repository.head == sha)
        #expect(repository.remote == Remote(url: "https://gitlab.com/group/project"))
        #expect(repository.pushed == pushed)
        #expect(repository.systems == [.gitlabCI])
        #expect(CIForge.resolve(repository) == .gitlab(host: "gitlab.com"))
    }

    @Test func aWorktreeFollowsItsGitdirAndSharesTheMainConfig() throws {
        let sha = String(repeating: "c", count: 40)
        let main = try repository(files: [
            ".git/config": "[remote \"origin\"]\n\turl = https://github.com/o/r.git\n",
            ".git/worktrees/w/HEAD": "ref: refs/heads/w\n",
            ".git/worktrees/w/commondir": "../..\n",
            ".git/refs/heads/w": sha,
        ])
        defer { try? FileManager.default.removeItem(atPath: main) }
        let worktree = try repository(files: [
            ".git": "gitdir: \(main)/.git/worktrees/w\n", ".github/workflows/ci.yml": "on: push\n",
        ])
        defer { try? FileManager.default.removeItem(atPath: worktree) }
        let repository = try #require(GitRepository.read(root: worktree))
        #expect(repository.branch == "w")
        #expect(repository.head == sha)
        #expect(repository.remote?.path == "o/r")
        #expect(CIForge.resolve(repository) == .github(host: "github.com"))
    }

    @Test func aSelfHostedHostIsToldByItsCIFileAndNothingIsProbed() {
        let remote = Remote(url: "git@code.example.com:team/app.git")
        var repository = GitRepository(root: "/r", remote: remote, systems: [.gitlabCI])
        #expect(CIForge.resolve(repository) == .gitlab(host: "code.example.com"))
        repository.systems = [.githubActions]
        #expect(CIForge.resolve(repository) == .github(host: "code.example.com"))
        repository.systems = []
        #expect(CIForge.resolve(repository) == nil, "no CI file, no section")
    }
}

extension GitRepository {
    init(root: String, remote: Remote?, systems: [CISystem], head: String = String(repeating: "d", count: 40)) {
        self.init(root: root, branch: "main", head: head, remote: remote, pushed: nil, systems: systems)
    }
}

struct GitHubTests {
    let repository = GitRepository(root: "/r", remote: Remote(url: "git@github.com:o/r.git"), systems: [.githubActions])

    private var table: [String: HTTPResponse] {
        [
            "/actions/runs": ok("github/runs.json", etag: "\"runs\""),
            "/actions/runs/101/jobs": ok("github/jobs-101.json"),
            "/actions/runs/102/jobs": ok("github/jobs-102.json"),
            "/check-runs": ok("github/check-runs.json"),
            "/status": ok("github/status.json"),
            "/pulls": ok("github/pulls.json"),
        ]
    }

    @Test func aCommitsRunsJobsChecksAndPullRequestAreRead() async throws {
        let stub = routes(table)
        let source = CISource(transport: stub, credentials: Credentials { _, _ in "token" })
        let (status, outcome) = await source.fetch(repository)
        let ci = try #require(status)
        // The newest run of "ci" replaced the failed one before it.
        #expect(ci.pipelines.map(\.name) == ["ci", "pages", "CircleCI Checks"])
        #expect(ci.pipelines[0].state == .running)
        #expect(ci.pipelines[0].jobs.map(\.state) == [.passed, .running, .queued])
        #expect(ci.pipelines[0].jobs[1].step == "Run tests")
        #expect(ci.pipelines[0].jobs[1].steps.map(\.state) == [.passed, .running])
        #expect(ci.pipelines[0].jobs[1].steps.map(\.number) == [1, 2])
        // Actions' own check runs are not counted twice.
        #expect(ci.pipelines[2].jobs.map(\.name) == ["ci/circleci: test"])
        #expect(ci.review?.number == 42)
        #expect(ci.state == .running)
        #expect(outcome.busy)
        // A link to another host from the API is dropped, not opened.
        #expect(ci.pipelines[1].url == nil)
        #expect(stub.requests.first?.headers["Authorization"] == "Bearer token")
        #expect(stub.requests.first?.url.host == "api.github.com")
    }

    @Test func anUnchangedAnswerIsAskedForWithItsETagAndServedFromMemory() async throws {
        let answers = table
        let stub = StubTransport(
            (0..<16).map { _ in
                { request in
                    if request.url.path.hasSuffix("/actions/runs"), request.headers["If-None-Match"] == "\"runs\"" {
                        return HTTPResponse(status: 304)
                    }
                    return answers.first { request.url.path.hasSuffix($0.key) }?.value ?? HTTPResponse(status: 404)
                }
            })
        let source = CISource(transport: stub, credentials: Credentials { _, _ in "token" })
        let (first, _) = await source.fetch(repository)
        let (second, _) = await source.fetch(repository)
        #expect(first?.pipelines == second?.pipelines)
        #expect(stub.requests.contains { $0.headers["If-None-Match"] == "\"runs\"" })
    }

    @Test func aRefusedTokenAsksTheUserToSignInAndIsForgotten() async {
        let asked = Asked()
        let credentials = Credentials { _, host in
            asked.add(host)
            return "stale"
        }
        let source = CISource(transport: routes(["/actions/runs": HTTPResponse(status: 401)]), credentials: credentials)
        let (status, outcome) = await source.fetch(repository)
        #expect(status?.problem == .unauthenticated(hint: "gh auth login --hostname github.com"))
        #expect(outcome.failed)
        _ = await source.fetch(repository)
        #expect(asked.all.count == 2, "asked the CLI again after the 401")
    }

    @Test func aPrivateRepositorySeenWithoutALoginSaysToSignIn() async {
        let source = CISource(transport: routes([:]), credentials: Credentials { _, _ in nil })
        let (status, _) = await source.fetch(repository)
        #expect(status?.problem == .unauthenticated(hint: "gh auth login --hostname github.com"))
        #expect(status?.pipelines.isEmpty == true)
    }

    @Test func signingInAfterwardsIsNoticedWithoutARelaunch() async {
        let signedIn = Asked()
        let asked = Asked()
        let credentials = Credentials { _, host in
            asked.add(host)
            return signedIn.all.isEmpty ? nil : "token"
        }
        // A private repository: 404 to a stranger, an answer to its owner.
        let stub = StubTransport(
            Array(
                repeating: { request in
                    request.headers["Authorization"] == nil
                        ? HTTPResponse(status: 404)
                        : HTTPResponse(status: 200, body: Data(#"{"workflow_runs":[],"check_runs":[]}"#.utf8))
                }, count: 16))
        let source = CISource(transport: stub, credentials: credentials)
        #expect(
            await source.fetch(repository).0?.problem == .unauthenticated(hint: "gh auth login --hostname github.com"))
        signedIn.add("yes")
        #expect(await source.fetch(repository).0?.problem == nil)
        _ = await source.fetch(repository)
        #expect(asked.all.count == 2, "a token once found is kept")
    }

    @Test func anExhaustedRateLimitWaitsForItsReset() async {
        let reset = Date().addingTimeInterval(600).timeIntervalSince1970.rounded()
        let limited = HTTPResponse(
            status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(Int(reset))"])
        let source = CISource(transport: routes(["/actions/runs": limited]), credentials: Credentials { _, _ in "t" })
        let (status, outcome) = await source.fetch(repository)
        #expect(status?.problem == .rateLimited(until: Date(timeIntervalSince1970: reset)))
        #expect(outcome.notBefore == Date(timeIntervalSince1970: reset))
    }

    @Test func anEnterpriseHostIsAskedOnItsOwnAPIWithItsOwnToken() async {
        let enterprise = GitRepository(
            root: "/r", remote: Remote(url: "git@github.acme.dev:o/r.git"), systems: [.githubActions])
        let asked = Asked()
        let stub = routes(table)
        let source = CISource(
            transport: stub,
            credentials: Credentials { _, host in
                asked.add(host)
                return nil
            })
        _ = await source.fetch(enterprise)
        #expect(asked.all == ["github.acme.dev"])
        #expect(stub.requests.first?.url.absoluteString.hasPrefix("https://github.acme.dev/api/v3/repos/o/r/") == true)
        #expect(stub.requests.first?.headers["Authorization"] == nil)
    }
}

struct GitLabTests {
    @Test func aCommitsPipelineJobsInStageOrderAndMergeRequestAreRead() async throws {
        let repository = GitRepository(
            root: "/r", remote: Remote(url: "git@gitlab.com:g/sub/p.git"), systems: [.gitlabCI])
        let stub = routes([
            "/pipelines": ok("gitlab/pipelines.json"), "/pipelines/555/jobs": ok("gitlab/jobs.json"),
            "/merge_requests": ok("gitlab/merge_requests.json"),
        ])
        let source = CISource(transport: stub, credentials: Credentials { _, _ in "glpat" })
        let (status, outcome) = await source.fetch(repository)
        let ci = try #require(status)
        #expect(ci.pipelines.count == 1)
        #expect(ci.pipelines[0].runID == "555")
        #expect(ci.pipelines[0].jobs.map(\.name) == ["compile", "rspec", "deploy"])
        #expect(ci.pipelines[0].jobs.map(\.state) == [.passed, .running, .waiting])
        #expect(
            ci.review
                == CIReview(
                    number: 7, title: "Draft: speed up",
                    url: URL(string: "https://gitlab.com/g/sub/p/-/merge_requests/7"), draft: true))
        #expect(outcome.busy)
        // The project path goes URL-encoded where GitLab takes an id.
        #expect(
            stub.requests.first?.url.absoluteString.hasPrefix(
                "https://gitlab.com/api/v4/projects/g%2Fsub%2Fp/pipelines") == true)
        #expect(stub.requests.first?.headers["Authorization"] == "Bearer glpat")
    }
}

struct CIStateTests {
    @Test func aFailureOutranksAJobStillRunningAndAnApprovalOutranksBoth() {
        #expect(CIState.combined([.passed, .running, .failed]) == .failed)
        #expect(CIState.combined([.failed, .waiting]) == .waiting)
        #expect(CIState.combined([.passed, .skipped]) == .passed)
        #expect(CIState.combined([]) == nil)
    }
}
