import Darwin
import Foundation

/// What a pane's programs are and what they hold open on the network,
/// read with libproc and `sysctl` -- no `lsof`, no subprocess, and no
/// privilege: these are the user's own processes. A process that refuses
/// (gone, or another user's) is skipped, never fatal.
public enum ProcessInspector {
    public struct Process: Sendable, Equatable {
        public var pid: pid_t
        public var parent: pid_t
        /// The executable's file name.
        public var name: String
        /// Its command line. Not its environment: macOS withholds another
        /// process's environment even from the same user, so a server's
        /// `PORT` cannot be read, only its arguments.
        public var arguments: [String]

        /// When it started, to tell it from an earlier process with its number.
        public var started: Date

        public init(
            pid: pid_t, parent: pid_t, name: String, arguments: [String], started: Date = .distantPast
        ) {
            self.pid = pid
            self.parent = parent
            self.name = name
            self.arguments = arguments
            self.started = started
        }
    }

    public struct Endpoint: Sendable, Equatable, Hashable {
        public var address: String
        public var port: Int

        public init(address: String, port: Int) {
            self.address = address
            self.port = port
        }

        /// 127.0.0.0/8 and ::1, and the v4-mapped form of the first.
        public var isLoopback: Bool {
            address.hasPrefix("127.") || address == "::1" || address.hasPrefix("::ffff:127.")
        }

        /// Listening on every address: reachable as localhost too.
        public var isAny: Bool { address == "0.0.0.0" || address == "::" }
    }

    public struct Socket: Sendable, Equatable {
        public enum State: Sendable, Equatable { case listening, established, other }
        public var pid: pid_t
        public var state: State
        public var local: Endpoint
        public var remote: Endpoint?
    }

    /// Every process below `pid`, breadth first, not counting `pid`.
    public static func descendants(of pid: pid_t, limit: Int = 512) -> [pid_t] {
        var found: [pid_t] = []
        var queue = [pid]
        while let next = queue.first, found.count < limit {
            queue.removeFirst()
            let children = self.children(of: next)
            found += children
            queue += children
        }
        return found
    }

    public static func children(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 256)
        let bytes = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.stride))
        guard bytes > 0 else { return [] }
        // The call answers in pids on some releases and bytes on others;
        // a count beyond the buffer can only be bytes.
        let count = Int(bytes) > buffer.count ? Int(bytes) / MemoryLayout<pid_t>.stride : Int(bytes)
        return Array(buffer.prefix(min(count, buffer.count))).filter { $0 > 0 }
    }

    /// Every pid the user can see, for asking who is on the other end of
    /// a connection. Run on a hover, never on the beat.
    public static func allProcesses() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var buffer = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = proc_listallpids(&buffer, Int32(buffer.count * MemoryLayout<pid_t>.stride))
        return Array(buffer.prefix(Int(max(0, found)))).filter { $0 > 0 }
    }

    /// A process's name, parent and arguments, or nil if it is gone or not
    /// ours.
    public static func process(_ pid: pid_t) -> Process? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let name = withUnsafeBytes(of: info.pbi_name) { raw -> String in
            let text = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            return text
        }
        let command = withUnsafeBytes(of: info.pbi_comm) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return Process(
            pid: pid, parent: pid_t(info.pbi_ppid), name: name.isEmpty ? command : name, arguments: arguments(pid),
            started: Date(
                timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1e6))
    }

    /// `KERN_PROCARGS2`: an argument count, the executable's path, padding,
    /// then the arguments, each NUL-terminated.
    static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        let argc = Int(buffer.withUnsafeBytes { $0.load(as: Int32.self) })
        var index = MemoryLayout<Int32>.size
        // The executable's path, then NULs up to the first argument.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        var start = index
        while index < size, arguments.count < argc {
            if buffer[index] == 0 {
                arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
                start = index + 1
            }
            index += 1
        }
        return arguments
    }

    /// The TCP sockets a process holds: listening and connected, v4 and v6.
    public static func sockets(of pid: pid_t) -> [Socket] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let used = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(descriptors.count * stride))
        guard used > 0 else { return [] }
        var sockets: [Socket] = []
        for descriptor in descriptors.prefix(Int(used) / stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { continue }
            let socket = info.psi
            guard socket.soi_kind == Int32(SOCKINFO_TCP),
                socket.soi_family == AF_INET || socket.soi_family == AF_INET6
            else { continue }
            let tcp = socket.soi_proto.pri_tcp
            let inet = tcp.tcpsi_ini
            let v4 = inet.insi_vflag & UInt8(INI_IPV4) != 0
            let local = Endpoint(address: address(inet.insi_laddr, v4: v4), port: port(inet.insi_lport))
            let state: Socket.State =
                switch tcp.tcpsi_state {
                case TSI_S_LISTEN: .listening
                case TSI_S_ESTABLISHED: .established
                default: .other
                }
            let remote =
                state == .established
                ? Endpoint(address: address(inet.insi_faddr, v4: v4), port: port(inet.insi_fport)) : nil
            sockets.append(Socket(pid: pid, state: state, local: local, remote: remote))
        }
        return sockets
    }

    /// Ports are kept in network byte order in the low 16 bits.
    private static func port(_ raw: Int32) -> Int {
        Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: raw)))
    }

    private static func address(_ address: in_sockinfo.__Unnamed_union_insi_faddr, v4: Bool) -> String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if v4 {
            var v4address = address.ina_46.i46a_addr4
            inet_ntop(AF_INET, &v4address, &text, socklen_t(text.count))
        } else {
            var v6address = address.ina_6
            inet_ntop(AF_INET6, &v6address, &text, socklen_t(text.count))
        }
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func address(_ address: in_sockinfo.__Unnamed_union_insi_laddr, v4: Bool) -> String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if v4 {
            var v4address = address.ina_46.i46a_addr4
            inet_ntop(AF_INET, &v4address, &text, socklen_t(text.count))
        } else {
            var v6address = address.ina_6
            inet_ntop(AF_INET6, &v6address, &text, socklen_t(text.count))
        }
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// This Mac's address on its local network, for the URL another device
/// would use to reach a server bound to every interface.
public enum LocalNetwork {
    /// The first IPv4 address of an active Ethernet or Wi-Fi interface
    /// (`en*`), or nil when there is none.
    public static func address() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var found: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor?.pointee {
            defer { cursor = entry.ifa_next }
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            let name = String(decoding: Data(bytes: entry.ifa_name, count: strlen(entry.ifa_name)), as: UTF8.self)
            guard name.hasPrefix("en") else { continue }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var inet = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            inet_ntop(AF_INET, &inet, &text, socklen_t(text.count))
            found = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            break
        }
        return found
    }
}
