import Foundation

/// A commit's CI on GitHub or GitHub Enterprise.
///
/// Two layers: the commit's check runs and statuses, which every CI that
/// reports to GitHub writes (CircleCI, Buildkite, a Jenkins with the
/// plugin), and Actions' own runs and jobs, which say more -- the step a
/// job is on, a run to rerun. Actions' check runs are left out of the
/// first layer, since the second has them in full.
public struct GitHubCI: Sendable {
    public let host: String
    public let owner: String
    public let repo: String

    public init?(remote: Remote) {
        let parts = remote.path.split(separator: "/")
        guard parts.count == 2 else { return nil }
        host = remote.host
        owner = String(parts[0])
        repo = String(parts[1])
    }

    /// api.github.com for github.com; `/api/v3` on an Enterprise host.
    var api: String { host == "github.com" ? "https://api.github.com" : "https://\(host)/api/v3" }

    func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        var components = URLComponents(string: api + "/repos/" + escape(owner) + "/" + escape(repo) + path)
        if !query.isEmpty { components?.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init) }
        return components?.url
    }

    private func escape(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/")))
            ?? part
    }

    func headers(token: String?) -> [String: String] {
        var headers = ["Accept": "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28"]
        if let token { headers["Authorization"] = "Bearer " + token }
        return headers
    }

    /// The status of `commit`, and the open pull request from `branch`.
    public func status(
        commit: String, branch: String?, client: APIClient, token: String?
    ) async throws -> CIStatus {
        let headers = headers(token: token)
        guard let runsURL = url("/actions/runs", ["head_sha": commit, "per_page": "30"]),
            let checksURL = url("/commits/\(commit)/check-runs", ["per_page": "100"]),
            let statusURL = url("/commits/\(commit)/status")
        else { throw APIClient.Failure.status(400, notBefore: nil) }

        var pipelines = try Self.runs(from: try await client.get(runsURL, headers: headers), host: host)
        for index in pipelines.indices {
            guard let runID = pipelines[index].runID, let jobsURL = url("/actions/runs/\(runID)/jobs") else { continue }
            pipelines[index].jobs = try Self.jobs(from: try await client.get(jobsURL, headers: headers), host: host)
        }
        if let checks = try Self.checks(from: try await client.get(checksURL, headers: headers), host: host) {
            pipelines.append(checks)
        }
        if let statuses = try Self.statuses(from: try await client.get(statusURL, headers: headers), host: host) {
            pipelines.append(statuses)
        }
        var review: CIReview?
        if let branch, let pullsURL = url("/pulls", ["head": "\(owner):\(branch)", "state": "open", "per_page": "1"]) {
            review = try? Self.pull(from: try await client.get(pullsURL, headers: headers), host: host)
        }
        return CIStatus(forge: .github(host: host), commit: commit, pipelines: pipelines, review: review)
    }

    // MARK: - Parsing

    /// The newest run of each workflow for the commit: a rerun replaces the
    /// run before it rather than standing beside it.
    static func runs(from data: Data, host: String) throws -> [CIPipeline] {
        guard let object = try jsonObject(data) as? [String: Any],
            let runs = object["workflow_runs"] as? [[String: Any]]
        else { return [] }
        var newest: [String: [String: Any]] = [:]
        var order: [String] = []
        for run in runs {
            let name = run["name"] as? String ?? "workflow"
            let key = (run["workflow_id"].map { "\($0)" }) ?? name
            if let seen = newest[key] {
                let a = parseDate(seen["created_at"]) ?? .distantPast
                let b = parseDate(run["created_at"]) ?? .distantPast
                if b > a { newest[key] = run }
            } else {
                newest[key] = run
                order.append(key)
            }
        }
        return order.compactMap { newest[$0] }.map { run in
            let id = run["id"].map { "\($0)" } ?? UUID().uuidString
            return CIPipeline(
                id: "gh-run-" + id, name: run["name"] as? String ?? "workflow",
                state: state(status: run["status"] as? String, conclusion: run["conclusion"] as? String),
                url: forgeURL(run["html_url"], host: host), runID: id)
        }
    }

    static func jobs(from data: Data, host: String) throws -> [CIJob] {
        guard let object = try jsonObject(data) as? [String: Any], let jobs = object["jobs"] as? [[String: Any]]
        else { return [] }
        return jobs.map { job in
            let steps = job["steps"] as? [[String: Any]] ?? []
            let current = steps.first { ($0["status"] as? String) == "in_progress" }
            let parsed = steps.enumerated().map { index, step in
                CIStep(
                    number: step["number"] as? Int ?? index + 1, name: step["name"] as? String ?? "step",
                    state: state(status: step["status"] as? String, conclusion: step["conclusion"] as? String),
                    startedAt: parseDate(step["started_at"]), finishedAt: parseDate(step["completed_at"]))
            }
            return CIJob(
                id: job["id"].map { "\($0)" } ?? UUID().uuidString, name: job["name"] as? String ?? "job",
                state: state(status: job["status"] as? String, conclusion: job["conclusion"] as? String),
                startedAt: parseDate(job["started_at"]), finishedAt: parseDate(job["completed_at"]),
                url: forgeURL(job["html_url"], host: host), step: current?["name"] as? String, steps: parsed)
        }
    }

    /// Check runs from apps other than Actions, as one pipeline.
    static func checks(from data: Data, host: String) throws -> CIPipeline? {
        guard let object = try jsonObject(data) as? [String: Any], let runs = object["check_runs"] as? [[String: Any]]
        else { return nil }
        let others = runs.filter { (($0["app"] as? [String: Any])?["slug"] as? String) != "github-actions" }
        guard !others.isEmpty else { return nil }
        let jobs = others.map { run in
            CIJob(
                id: run["id"].map { "\($0)" } ?? UUID().uuidString, name: run["name"] as? String ?? "check",
                state: state(status: run["status"] as? String, conclusion: run["conclusion"] as? String),
                startedAt: parseDate(run["started_at"]), finishedAt: parseDate(run["completed_at"]),
                url: forgeURL(run["html_url"], host: host))
        }
        let app = ((others.first?["app"] as? [String: Any])?["name"] as? String) ?? "Checks"
        let apps = Set(others.compactMap { ($0["app"] as? [String: Any])?["slug"] as? String })
        return CIPipeline(
            id: "gh-checks", name: apps.count == 1 ? app : "Checks",
            state: CIState.combined(jobs.map(\.state)) ?? .passed,
            jobs: jobs)
    }

    /// Commit statuses -- the older API some CI still uses -- as one pipeline.
    static func statuses(from data: Data, host: String) throws -> CIPipeline? {
        guard let object = try jsonObject(data) as? [String: Any], let list = object["statuses"] as? [[String: Any]],
            !list.isEmpty
        else { return nil }
        // Newest first, so the first of each context is its current one.
        var seen = Set<String>()
        var jobs: [CIJob] = []
        for status in list {
            let context = status["context"] as? String ?? "status"
            guard seen.insert(context).inserted else { continue }
            let state: CIState =
                switch status["state"] as? String {
                case "success": .passed
                case "failure", "error": .failed
                default: .running
                }
            jobs.append(
                CIJob(
                    id: "status-" + context, name: context, state: state,
                    url: forgeURL(status["target_url"], host: host)))
        }
        return CIPipeline(
            id: "gh-statuses", name: "Statuses", state: CIState.combined(jobs.map(\.state)) ?? .passed, jobs: jobs)
    }

    static func pull(from data: Data, host: String) throws -> CIReview? {
        guard let list = try jsonObject(data) as? [[String: Any]], let pull = list.first,
            let number = pull["number"] as? Int
        else { return nil }
        return CIReview(
            number: number, title: pull["title"] as? String ?? "", url: forgeURL(pull["html_url"], host: host),
            draft: pull["draft"] as? Bool ?? false)
    }

    /// GitHub's status and conclusion, which between them say everything.
    static func state(status: String?, conclusion: String?) -> CIState {
        switch status {
        case "queued", "requested", "pending": return .queued
        case "in_progress": return .running
        case "waiting", "action_required": return .waiting
        default: break
        }
        switch conclusion {
        case "success", "neutral": return .passed
        case "failure", "timed_out", "startup_failure": return .failed
        case "action_required": return .waiting
        case "cancelled", "stale": return .cancelled
        case "skipped": return .skipped
        default: return .queued
        }
    }
}
