import Darwin
import Foundation

/// HTTP/1.1 over a unix domain socket: how a container engine -- Docker,
/// Colima, OrbStack, Podman -- is spoken to. `URLSession` cannot open a
/// socket file, and a few hundred lines here cost less than a dependency.
///
/// Each request is one connection with `Connection: close`, read to the
/// end on a background queue. `stream` keeps one open and yields the body
/// line by line, for the engine's event feed.
public final class UnixSocketTransport: HTTPTransport, @unchecked Sendable {
    public let path: String
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "scry.unix-http", qos: .utility, attributes: .concurrent)

    public init(path: String, timeout: TimeInterval = 10) {
        self.path = path
        self.timeout = timeout
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try self.exchange(request)) } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// The body of a long-lived response, one line at a time, until the
    /// server closes it or the task is cancelled.
    public func stream(_ request: HTTPRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let fdBox = FDBox()
            queue.async {
                do {
                    let fd = try self.connect(timeout: nil)
                    fdBox.set(fd)
                    defer { fdBox.close() }
                    try self.write(request, to: fd)
                    var reader = Reader(fd: fd)
                    let head = try reader.head()
                    guard head.status == 200 else { throw TransportError.malformed("status \(head.status)") }
                    let chunked = head.headers["transfer-encoding"]?.lowercased().contains("chunked") == true
                    var pending = Data()
                    func emit(_ data: Data) {
                        pending.append(data)
                        while let newline = pending.firstIndex(of: 0x0A) {
                            let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                            pending.removeSubrange(pending.startIndex...newline)
                            if !line.trimmingCharacters(in: .whitespaces).isEmpty { continuation.yield(line) }
                        }
                    }
                    if chunked {
                        while let chunk = try reader.chunk() { emit(chunk) }
                    } else {
                        while let data = try reader.some() { emit(data) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in fdBox.cancel() }
        }
    }

    // MARK: - The exchange

    private func exchange(_ request: HTTPRequest) throws -> HTTPResponse {
        let fd = try connect(timeout: timeout)
        defer { Darwin.close(fd) }
        try write(request, to: fd)
        var reader = Reader(fd: fd)
        let head = try reader.head()
        var body = Data()
        if head.headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            while let chunk = try reader.chunk() { body.append(chunk) }
        } else if let length = head.headers["content-length"].flatMap(Int.init) {
            body = try reader.exactly(length)
        } else {
            while let data = try reader.some() { body.append(data) }
        }
        return HTTPResponse(status: head.status, headers: head.headers, body: body)
    }

    private func connect(timeout: TimeInterval?) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw TransportError.unreachable(path) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else {
            Darwin.close(fd)
            throw TransportError.unreachable(path)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        if let timeout {
            var limit = timeval(tv_sec: Int(timeout), tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            Darwin.close(fd)
            throw TransportError.unreachable(path)
        }
        return fd
    }

    private func write(_ request: HTTPRequest, to fd: Int32) throws {
        var target = request.url.path.isEmpty ? "/" : request.url.path
        if let query = request.url.query { target += "?" + query }
        var head = "\(request.method) \(target) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"
        for (name, value) in request.headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        if let body = request.body { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        var data = Data(head.utf8)
        if let body = request.body { data.append(body) }
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let written = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                guard written > 0 else { throw TransportError.unreachable(path) }
                sent += written
            }
        }
    }
}

/// A stream's descriptor, which its cancellation ends from another thread.
///
/// Cancelling shuts the socket down, which wakes the blocked read, and only
/// the reader closes it. Closed under the reader, the number could be the
/// next file anyone opens, and the reader would take that file's bytes.
final class FDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var isCancelled = false

    /// Cancelled while still connecting, the socket is shut down as it
    /// arrives; otherwise nothing would ever end the stream.
    func set(_ fd: Int32) {
        lock.withLock {
            self.fd = fd
            if isCancelled { shutdown(fd, SHUT_RDWR) }
        }
    }

    func cancel() {
        lock.withLock {
            isCancelled = true
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
    }

    /// The reader's, once it has stopped reading.
    func close() {
        lock.withLock {
            if fd >= 0 { Darwin.close(fd) }
            fd = -1
        }
    }
}

/// Reads an HTTP/1.1 response from a descriptor: the head, then the body
/// whole, by length, or chunk by chunk.
struct Reader {
    let fd: Int32
    private var buffer = Data()
    private var closed = false

    init(fd: Int32) { self.fd = fd }

    private mutating func fill() throws -> Bool {
        guard !closed else { return false }
        var bytes = [UInt8](repeating: 0, count: 16384)
        let count = read(fd, &bytes, bytes.count)
        if count < 0 {
            if errno == EAGAIN || errno == EWOULDBLOCK { throw TransportError.timedOut }
            closed = true
            return false
        }
        if count == 0 {
            closed = true
            return false
        }
        buffer.append(contentsOf: bytes[0..<count])
        return true
    }

    mutating func head() throws -> (status: Int, headers: [String: String]) {
        let separator = Data("\r\n\r\n".utf8)
        while buffer.range(of: separator) == nil {
            guard try fill() else { throw TransportError.malformed("no response head") }
            if buffer.count > 1 << 20 { throw TransportError.malformed("response head too long") }
        }
        let range = buffer.range(of: separator)!
        let text = String(decoding: buffer[buffer.startIndex..<range.lowerBound], as: UTF8.self)
        buffer.removeSubrange(buffer.startIndex..<range.upperBound)
        var lines = text.components(separatedBy: "\r\n")
        let statusLine = lines.removeFirst().split(separator: " ")
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else {
            throw TransportError.malformed("status line")
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(
                in: .whitespaces)
        }
        return (status, headers)
    }

    mutating func exactly(_ count: Int) throws -> Data {
        while buffer.count < count {
            guard try fill() else { throw TransportError.malformed("body ended early") }
        }
        let body = buffer.prefix(count)
        buffer.removeFirst(count)
        return Data(body)
    }

    /// Whatever arrives next, or nil at the end.
    mutating func some() throws -> Data? {
        if buffer.isEmpty, !(try fill()) { return nil }
        defer { buffer.removeAll() }
        return buffer
    }

    /// The next chunk of a chunked body, or nil after the last.
    mutating func chunk() throws -> Data? {
        let crlf = Data("\r\n".utf8)
        while buffer.range(of: crlf) == nil {
            guard try fill() else { return nil }
        }
        let range = buffer.range(of: crlf)!
        let sizeText = String(decoding: buffer[buffer.startIndex..<range.lowerBound], as: UTF8.self)
        buffer.removeSubrange(buffer.startIndex..<range.upperBound)
        guard let size = Int(sizeText.split(separator: ";").first ?? "", radix: 16) else {
            throw TransportError.malformed("chunk size")
        }
        if size == 0 { return nil }
        let data = try exactly(size)
        _ = try exactly(2)
        return data
    }
}
