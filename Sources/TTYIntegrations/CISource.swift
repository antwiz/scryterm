import Foundation

/// Which forge serves a repository's CI, from its remote and its CI files.
///
/// The host decides first: github.com and gitlab.com are what they say.
/// A self-hosted host is told by the CI file the repository carries -- a
/// `.gitlab-ci.yml` means its GitLab, `.github/workflows` its GitHub
/// Enterprise -- and failing that by its name. Nothing is probed: no token
/// goes anywhere until the CLI says it has a login for that exact host.
public enum CIForge {
    public static func resolve(_ repository: GitRepository) -> CIStatus.Forge? {
        guard let remote = repository.remote, !repository.systems.isEmpty else { return nil }
        let host = remote.host
        if host == "github.com" { return .github(host: host) }
        if host == "gitlab.com" { return .gitlab(host: host) }
        if repository.systems.contains(.gitlabCI) { return .gitlab(host: host) }
        if repository.systems.contains(.githubActions) { return .github(host: host) }
        if host.contains("gitlab") { return .gitlab(host: host) }
        if host.contains("github") { return .github(host: host) }
        return nil
    }
}

/// Keeps a repository's CI status: fetches through the forge's API with
/// the CLI's login, turns every failure into a quiet `SourceProblem`, and
/// keeps the last good answer to show greyed beside it.
public actor CISource {
    private let client: APIClient
    private let credentials: Credentials
    private var last: CIStatus?
    private var pushedAt: Date?

    public init(transport: HTTPTransport = URLSessionTransport(), credentials: Credentials = Credentials()) {
        client = APIClient(transport: transport)
        self.credentials = credentials
    }

    /// The user pushed: a run takes a few seconds to appear, so the source
    /// counts as busy for a while even with nothing listed yet.
    public func notePush(at date: Date = Date()) { pushedAt = date }

    public func fetch(_ repository: GitRepository, now: Date = Date()) async -> (CIStatus?, Poller.Outcome) {
        guard let forge = CIForge.resolve(repository), let commit = repository.head, let remote = repository.remote
        else { return (nil, Poller.Outcome(busy: false)) }
        if let last, last.commit != commit || last.forge != forge { self.last = nil }

        let kind: Credentials.Kind
        switch forge {
        case .github: kind = .github
        case .gitlab: kind = .gitlab
        }
        let token = await credentials.token(kind, host: remote.host)
        do {
            var status: CIStatus
            switch forge {
            case .github:
                guard let github = GitHubCI(remote: remote) else { return (nil, Poller.Outcome(busy: false)) }
                status = try await github.status(
                    commit: commit, branch: repository.branch, client: client, token: token)
            case .gitlab:
                guard let gitlab = GitLabCI(remote: remote) else { return (nil, Poller.Outcome(busy: false)) }
                status = try await gitlab.status(
                    commit: commit, branch: repository.branch, client: client, token: token)
            }
            last = status
            let waitingForRuns = status.pipelines.isEmpty && (pushedAt.map { now.timeIntervalSince($0) < 120 } ?? false)
            return (status, Poller.Outcome(busy: status.isActive || waitingForRuns))
        } catch let failure as APIClient.Failure {
            let (problem, notBefore) = await problem(
                for: failure, kind: kind, host: remote.host, signedIn: token != nil)
            var shown = last ?? CIStatus(forge: forge, commit: commit)
            shown.problem = problem
            return (shown, Poller.Outcome(busy: shown.isActive, failed: true, notBefore: notBefore))
        } catch {
            var shown = last ?? CIStatus(forge: forge, commit: commit)
            shown.problem = .malformed
            return (shown, Poller.Outcome(busy: false, failed: true))
        }
    }

    private func problem(
        for failure: APIClient.Failure, kind: Credentials.Kind, host: String, signedIn: Bool
    ) async -> (SourceProblem, Date?) {
        let signIn = SourceProblem.unauthenticated(
            hint: kind == .github ? "gh auth login --hostname \(host)" : "glab auth login --hostname \(host)")
        // With no token, a refusal may only mean the user had not signed in
        // yet. Hosts answer 404 or 403 to a stranger, never 401, so ask the
        // CLI again next time rather than say "sign in" until a relaunch.
        if !signedIn, case .status(let code, _) = failure, [403, 404, 429].contains(code) {
            await credentials.forget(kind, host: host)
        }
        switch failure {
        case .status(401, _):
            // Refused: ask the CLI again next time, and drop ETags made
            // with the old token, which would never match.
            await credentials.forget(kind, host: host)
            await client.reset()
            return (signIn, nil)
        case .status(404, _):
            // A private repository answers 404 to a stranger.
            return (signedIn ? .notFound : signIn, nil)
        case .status(let code, let notBefore) where code == 403 || code == 429:
            if let notBefore { return (.rateLimited(until: notBefore), notBefore) }
            return (signedIn ? .rateLimited(until: Date().addingTimeInterval(60)) : signIn, nil)
        case .status:
            return (.unreachable, nil)
        case .transport:
            return (.unreachable, nil)
        case .malformed:
            return (.malformed, nil)
        }
    }
}
