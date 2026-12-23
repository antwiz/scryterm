import Darwin
import Dispatch
import Foundation

/// Listens on a control socket and answers one request per connection.
///
/// It knows nothing about panes: each request is handed over with the
/// process id of whoever sent it, read from the socket itself
/// (`LOCAL_PEERPID`), so the app decides both whether to answer and what
/// the answer is. The socket file is the user's alone (0600), in a folder
/// that is too.
public final class ControlServer: @unchecked Sendable {
    public typealias Handler = @Sendable (ControlRequest, _ peer: pid_t) async -> ControlResponse

    public let path: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "dev.scry.control", attributes: .concurrent)
    private var listener: Int32 = -1
    private var source: DispatchSourceRead?

    /// The largest request read; a command is a few hundred bytes, and
    /// `send` of a pasted file a few megabytes at most.
    static let requestLimit = 16 << 20

    /// The umask is the process's, so one server at a time changes it: two
    /// at once would each put back what the other had set. A folder made
    /// meanwhile would be shut to its owner, so that takes the lock too.
    private static let binding = NSLock()

    public init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    public func start() throws {
        let folder = (path as NSString).deletingLastPathComponent
        try Self.binding.withLock {
            try FileManager.default.createDirectory(
                atPath: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        }
        // A socket left by a crashed run with this pid would refuse the bind.
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw ControlSocket.Failure(description: "socket failed") }
        var address = try ControlSocket.socketAddress(path)
        // Created 0600 from the start, not chmod-ed after a moment of being
        // anyone's: the umask applies to the bind.
        let bound = Self.binding.withLock {
            let previous = umask(0o177)
            defer { umask(previous) }
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
        }
        // On the listener, which every connection inherits it from: set on
        // the connection it fails with EINVAL once the client has hung up,
        // which is exactly when the answer's write would raise the signal.
        ControlSocket.ignoreBrokenPipe(on: descriptor)
        guard bound == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw ControlSocket.Failure(description: "cannot listen on \(path): \(String(cString: strerror(errno)))")
        }
        listener = descriptor
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.accept() }
        source.resume()
        self.source = source
    }

    public func stop() {
        source?.cancel()
        source = nil
        if listener >= 0 { close(listener) }
        listener = -1
        unlink(path)
    }

    private func accept() {
        let connection = Darwin.accept(listener, nil, nil)
        guard connection >= 0 else { return }
        var peer: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(connection, SOL_LOCAL, LOCAL_PEERPID, &peer, &size) == 0 else {
            close(connection)
            return
        }
        var time = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        let handler = self.handler
        let sender = peer
        queue.async {
            let request: ControlRequest?
            do {
                guard let line = try ControlSocket.readLine(from: connection, limit: Self.requestLimit) else {
                    close(connection)
                    return
                }
                request = try? JSONDecoder().decode(ControlRequest.self, from: line)
            } catch {
                close(connection)
                return
            }
            Task {
                let answer =
                    if let request { await handler(request, sender) } else {
                        ControlResponse.failure("not a request Scry understands")
                    }
                if var data = try? JSONEncoder().encode(answer) {
                    data.append(UInt8(ascii: "\n"))
                    try? ControlSocket.writeAll(data, to: connection)
                }
                close(connection)
            }
        }
    }
}

/// Who started whom, for deciding who may drive the terminal.
public enum ProcessAncestry {
    /// A process's parent, or nil when it has gone or cannot be read.
    public static func parent(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let parent = info.kp_eproc.e_ppid
        return parent > 0 ? parent : nil
    }

    /// Whether `pid` is one of `roots`, or was started, at any distance, by
    /// one of them. A command run by an agent run by a pane's shell is.
    public static func descends(_ pid: pid_t, from roots: Set<pid_t>) -> Bool {
        root(of: pid, among: roots) != nil
    }

    /// The first of `roots` met walking up from `pid`, itself included.
    public static func root(of pid: pid_t, among roots: Set<pid_t>) -> pid_t? {
        var current = pid
        // A cycle cannot happen, but a bound costs nothing.
        for _ in 0..<64 {
            if roots.contains(current) { return current }
            guard let parent = parent(of: current), parent != current, parent > 1 else { return nil }
            current = parent
        }
        return nil
    }
}
