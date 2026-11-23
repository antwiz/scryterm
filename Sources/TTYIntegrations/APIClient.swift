import Foundation

/// GETs JSON with conditional requests: the last `ETag` per URL goes back
/// as `If-None-Match`, and a 304 is answered from the body kept with it.
/// On GitHub an authenticated 304 does not count against the rate limit,
/// so a build that has not moved costs nothing to watch.
public actor APIClient {
    public enum Failure: Error, Equatable, Sendable {
        case status(Int, notBefore: Date?)
        case transport(TransportError)
        /// The body was not the JSON the endpoint documents.
        case malformed
    }

    private let transport: HTTPTransport
    private var cached: [URL: (etag: String, body: Data)] = [:]

    public init(transport: HTTPTransport) {
        self.transport = transport
    }

    public func get(_ url: URL, headers: [String: String]) async throws -> Data {
        var headers = headers
        headers["User-Agent"] = "Scry"
        if let etag = cached[url]?.etag { headers["If-None-Match"] = etag }
        let response: HTTPResponse
        do {
            response = try await transport.send(HTTPRequest("GET", url, headers: headers))
        } catch let error as TransportError {
            throw Failure.transport(error)
        }
        if response.status == 304, let body = cached[url]?.body { return body }
        guard (200..<300).contains(response.status) else {
            throw Failure.status(response.status, notBefore: retryAfter(response))
        }
        if let etag = response[header: "etag"] {
            if cached.count > 256 { cached.removeAll() }
            cached[url] = (etag, response.body)
        }
        return response.body
    }

    /// Drops what was kept: a new token gets new ETags, and an old one
    /// would never match.
    public func reset() { cached.removeAll() }
}

/// Dates the way both forges write them: ISO 8601, with or without
/// fractions of a second.
func parseDate(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    let plain = ISO8601DateFormatter()
    if let date = plain.date(from: text) { return date }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: text)
}

/// A link from an API, kept only when it is http(s) on the forge's own
/// host: a field in a response is untrusted, and a click must not go
/// anywhere the user did not mean to.
func forgeURL(_ value: Any?, host: String) -> URL? {
    guard let text = value as? String, let url = URL(string: text),
        let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
        let urlHost = url.host?.lowercased(), urlHost == host || urlHost.hasSuffix("." + host)
    else { return nil }
    return url
}

func jsonObject(_ data: Data) throws -> Any {
    do { return try JSONSerialization.jsonObject(with: data) } catch {
        throw APIClient.Failure.malformed
    }
}
