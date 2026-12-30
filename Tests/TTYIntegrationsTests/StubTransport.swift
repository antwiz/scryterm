import Foundation
import TTYIntegrations

/// Answers from a list, for tests: each request takes the next response,
/// and every request is kept so a test can see what was sent.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    typealias Responder = @Sendable (HTTPRequest) throws -> HTTPResponse
    private let lock = NSLock()
    private var responders: [Responder]
    private var _requests: [HTTPRequest] = []

    init(_ responders: [Responder]) { self.responders = responders }

    convenience init(responses: [HTTPResponse]) {
        self.init(responses.map { response in { _ in response } })
    }

    var requests: [HTTPRequest] { lock.withLock { _requests } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let responder: Responder? = lock.withLock {
            _requests.append(request)
            return responders.isEmpty ? nil : responders.removeFirst()
        }
        guard let responder else { throw TransportError.unreachable("stub has no more responses") }
        return try responder(request)
    }
}
