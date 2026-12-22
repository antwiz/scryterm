import Darwin
import Foundation

/// Where control sockets live and how to talk to one.
///
/// One socket per running app, named by its process id, in the user's
/// private temporary folder (`confstr(_CS_DARWIN_USER_TEMP_DIR)`, which is
/// 0700 and the same for a Finder launch as for a shell's). A pane is told
/// its app's socket and its own id in `SCRY_SOCKET` and `SCRY_PANE_ID`.
public enum ControlSocket {
    public static let socketVariable = "SCRY_SOCKET"
    public static let paneVariable = "SCRY_PANE_ID"

    public static func folder() -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        let temporary =
            length > 0
            ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            : NSTemporaryDirectory()
        return (temporary as NSString).appendingPathComponent("scry")
    }

    public static func path(for pid: pid_t = getpid()) -> String {
        (folder() as NSString).appendingPathComponent("control-\(pid).sock")
    }

    /// The socket to use: the one this pane was given, else that of the
    /// most recently started Scry still running.
    public static func find(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let given = environment[socketVariable], !given.isEmpty { return given }
        let folder = folder()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return
            names
            .compactMap { name -> (pid_t, String)? in
                guard name.hasPrefix("control-"), name.hasSuffix(".sock"),
                    let pid = pid_t(name.dropFirst(8).dropLast(5)), kill(pid, 0) == 0
                else { return nil }
                return (pid, (folder as NSString).appendingPathComponent(name))
            }
            .max { $0.0 < $1.0 }?.1
    }

    /// Removes sockets of apps that are no longer running. An app killed
    /// rather than quit leaves its socket behind; `find` already skips them,
    /// and this keeps the folder from filling up.
    public static func removeStale() {
        let folder = folder()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            guard name.hasPrefix("control-"), name.hasSuffix(".sock"),
                let pid = pid_t(name.dropFirst(8).dropLast(5)), kill(pid, 0) != 0, errno == ESRCH
            else { continue }
            unlink((folder as NSString).appendingPathComponent(name))
        }
    }

    // MARK: - Client

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// Sends one request and waits for its answer.
    public static func send(_ request: ControlRequest, to path: String, timeout: TimeInterval = 10) throws
        -> ControlResponse
    {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(description: "socket: \(String(cString: strerror(errno)))") }
        defer { close(descriptor) }
        ignoreBrokenPipe(on: descriptor)
        var time = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))

        var address = try socketAddress(path)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw Failure(description: "cannot reach Scry at \(path): \(String(cString: strerror(errno)))")
        }
        var line = try JSONEncoder().encode(request)
        line.append(UInt8(ascii: "\n"))
        try writeAll(line, to: descriptor)
        guard let reply = try readLine(from: descriptor, limit: 64 << 20) else {
            throw Failure(description: "Scry closed the connection without answering")
        }
        return try JSONDecoder().decode(ControlResponse.self, from: reply)
    }

    // MARK: - Shared

    static func socketAddress(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw Failure(description: "socket path too long: \(path)") }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    /// Makes a write to a socket whose other end has gone fail with EPIPE.
    /// The default is a SIGPIPE, which ends the whole process: one client
    /// that gave up waiting would take every pane with it.
    static func ignoreBrokenPipe(on descriptor: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written > 0 else { throw Failure(description: "write: \(String(cString: strerror(errno)))") }
                offset += written
            }
        }
    }

    /// Reads up to a newline. Nil at end of file before any byte.
    static func readLine(from descriptor: Int32, limit: Int) throws -> Data? {
        var line = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw Failure(description: "read: \(String(cString: strerror(errno)))") }
            if count == 0 { return line.isEmpty ? nil : line }
            if let newline = chunk[..<count].firstIndex(of: UInt8(ascii: "\n")) {
                line.append(contentsOf: chunk[..<newline])
                return line
            }
            line.append(contentsOf: chunk[..<count])
            guard line.count <= limit else { throw Failure(description: "message longer than \(limit) bytes") }
        }
    }
}
