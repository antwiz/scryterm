import Foundation

/// One HTTP request, as plain data: what a transport sends and a stub
/// records.
public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(_ method: String = "GET", _ url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    /// Header names lower-cased: HTTP names are case-insensitive, and
    /// every lookup here is by the lower-case form.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
        self.body = body
    }

    public subscript(header name: String) -> String? { headers[name.lowercased()] }
}

/// Sends requests. HTTPS goes through `URLSession`; a container engine's
/// unix socket through `UnixSocketTransport`; tests through a stub.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum TransportError: Error, Equatable, Sendable {
    case unreachable(String)
    case malformed(String)
    case timedOut
}

/// HTTPS through an ephemeral `URLSession`: no cookies, no cache on disk,
/// and no redirect to another host. A redirect would carry the request's
/// `Authorization` header with it, and a repository is untrusted: its
/// remote can name any server.
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate {
    private let session: URLSession

    public override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
        super.init()
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: urlRequest, delegate: self)
        } catch let error as URLError where error.code == .timedOut {
            throw TransportError.timedOut
        } catch {
            throw TransportError.unreachable(request.url.host ?? "")
        }
        guard let http = response as? HTTPURLResponse else { throw TransportError.malformed("not HTTP") }
        var headers: [String: String] = [:]
        for (name, value) in http.allHeaderFields {
            if let name = name as? String, let value = value as? String { headers[name] = value }
        }
        return HTTPResponse(status: http.statusCode, headers: headers, body: data)
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        // Same host only: anything else would take the token along.
        request.url?.host == task.originalRequest?.url?.host ? request : nil
    }
}

/// Answers from a list, for tests: each request takes the next response,
/// and every request is kept so a test can see what was sent.
public final class StubTransport: HTTPTransport, @unchecked Sendable {
    public typealias Responder = @Sendable (HTTPRequest) throws -> HTTPResponse
    private let lock = NSLock()
    private var responders: [Responder]
    private var _requests: [HTTPRequest] = []

    public init(_ responders: [Responder]) { self.responders = responders }

    public convenience init(responses: [HTTPResponse]) {
        self.init(responses.map { response in { _ in response } })
    }

    public var requests: [HTTPRequest] { lock.withLock { _requests } }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let responder: Responder? = lock.withLock {
            _requests.append(request)
            return responders.isEmpty ? nil : responders.removeFirst()
        }
        guard let responder else { throw TransportError.unreachable("stub has no more responses") }
        return try responder(request)
    }
}

extension HTTPResponse {
    /// A JSON body as a stub response.
    public static func json(_ text: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(
            status: status, headers: headers.merging(["Content-Type": "application/json"]) { a, _ in a },
            body: Data(text.utf8))
    }
}
