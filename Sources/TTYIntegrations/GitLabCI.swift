import Foundation

/// A commit's pipeline on gitlab.com or a self-hosted GitLab.
public struct GitLabCI: Sendable {
    public let host: String
    /// `group/subgroup/project`.
    public let project: String

    public init?(remote: Remote) {
        guard remote.path.split(separator: "/").count >= 2 else { return nil }
        host = remote.host
        project = remote.path
    }

    /// The project addressed by its path, which GitLab takes URL-encoded in
    /// place of a numeric id.
    func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        let id =
            project.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? project
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.percentEncodedPath = "/api/v4/projects/" + id + path
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init) }
        return components.url
    }

    func headers(token: String?) -> [String: String] {
        // A personal access token and glab's OAuth token both go as Bearer.
        token.map { ["Authorization": "Bearer " + $0] } ?? [:]
    }

    public func status(commit: String, branch: String?, client: APIClient, token: String?) async throws -> CIStatus {
        let headers = headers(token: token)
        guard let pipelinesURL = url("/pipelines", ["sha": commit, "per_page": "5"]) else {
            throw APIClient.Failure.status(400, notBefore: nil)
        }
        var pipelines: [CIPipeline] = []
        // The newest pipeline for the commit; a retried one replaces it.
        if var pipeline = try Self.pipelines(from: try await client.get(pipelinesURL, headers: headers), host: host)
            .first,
            let id = pipeline.runID, let jobsURL = url("/pipelines/\(id)/jobs", ["per_page": "100"])
        {
            pipeline.jobs = try Self.jobs(from: try await client.get(jobsURL, headers: headers), host: host)
            pipelines.append(pipeline)
        }
        var review: CIReview?
        if let branch,
            let mergeURL = url("/merge_requests", ["source_branch": branch, "state": "opened", "per_page": "1"])
        {
            review = try? Self.mergeRequest(from: try await client.get(mergeURL, headers: headers), host: host)
        }
        return CIStatus(forge: .gitlab(host: host), commit: commit, pipelines: pipelines, review: review)
    }

    // MARK: - Parsing

    static func pipelines(from data: Data, host: String) throws -> [CIPipeline] {
        guard let list = try jsonObject(data) as? [[String: Any]] else { return [] }
        return list.map { pipeline in
            let id = pipeline["id"].map { "\($0)" } ?? UUID().uuidString
            return CIPipeline(
                id: "gl-" + id, name: (pipeline["name"] as? String) ?? "pipeline",
                state: state(pipeline["status"] as? String), url: forgeURL(pipeline["web_url"], host: host), runID: id)
        }
    }

    /// Jobs in stage order, then the order GitLab lists them within it.
    static func jobs(from data: Data, host: String) throws -> [CIJob] {
        guard let list = try jsonObject(data) as? [[String: Any]] else { return [] }
        let jobs = list.map { job in
            CIJob(
                id: job["id"].map { "\($0)" } ?? UUID().uuidString, name: job["name"] as? String ?? "job",
                state: state(job["status"] as? String), startedAt: parseDate(job["started_at"]),
                finishedAt: parseDate(job["finished_at"]), url: forgeURL(job["web_url"], host: host),
                stage: job["stage"] as? String)
        }
        // GitLab lists newest first; its stages run oldest first.
        return jobs.reversed()
    }

    static func mergeRequest(from data: Data, host: String) throws -> CIReview? {
        guard let list = try jsonObject(data) as? [[String: Any]], let request = list.first,
            let number = request["iid"] as? Int
        else { return nil }
        return CIReview(
            number: number, title: request["title"] as? String ?? "", url: forgeURL(request["web_url"], host: host),
            draft: (request["draft"] as? Bool) ?? (request["work_in_progress"] as? Bool) ?? false)
    }

    static func state(_ status: String?) -> CIState {
        switch status {
        case "created", "pending", "waiting_for_resource", "preparing", "scheduled": .queued
        case "running": .running
        case "manual": .waiting
        case "success": .passed
        case "failed": .failed
        case "canceled", "canceling": .cancelled
        case "skipped": .skipped
        default: .queued
        }
    }
}
