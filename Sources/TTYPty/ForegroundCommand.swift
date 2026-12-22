import Darwin

extension PtyProcess {
    /// The process leading whatever runs in the foreground; nil while the
    /// shell itself is in the foreground.
    public var foregroundProcess: pid_t? {
        guard let foreground = pty.foregroundProcessGroup, foreground != pid else { return nil }
        return foreground
    }

    /// The command line of whatever runs in the foreground, argv[0] first;
    /// nil while the shell itself is in the foreground.
    public var foregroundCommandLine: [String]? {
        foregroundProcess.flatMap(Self.arguments(of:))
    }

    /// A process's arguments, from `KERN_PROCARGS2`: an argument count, the
    /// executable's path, padding, then the arguments, each NUL-terminated,
    /// then the environment, which is not read. Only the user's own
    /// processes answer, which is all a terminal's are.
    static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let count = buffer.withUnsafeBytes { Int($0.load(as: Int32.self)) }

        var index = MemoryLayout<Int32>.size
        // The executable's path, then NULs up to the first argument.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < count, index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments.count == count ? arguments : nil
    }
}

/// Where a remote-shell command connects to: `ssh -p 2222 deploy@prod-1`
/// is `prod-1`. The name as typed, which may be an alias from
/// `~/.ssh/config` -- that is the name a person writes rules about.
public enum RemoteHost {
    /// The host `arguments` (argv, program first) connect to, or nil when
    /// they are not a remote shell anyone could name.
    public static func destination(of arguments: [String]) -> String? {
        guard let path = arguments.first,
            let program = path.split(separator: "/").last.map(String.init)
        else { return nil }
        let rest = Array(arguments.dropFirst())
        switch program {
        case "ssh", "autossh": return target(rest, optionsWithValues: sshOptionsWithValues)
        case "mosh": return target(rest, optionsWithValues: [], longOptionsTakeValues: true)
        case "et": return target(rest, optionsWithValues: ["-p", "-t", "-r", "-j", "-x"])
        default: return nil
        }
    }

    /// ssh's single-letter options that take a value (`man ssh`).
    private static let sshOptionsWithValues: Set<String> = [
        "-B", "-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l",
        "-m", "-O", "-o", "-P", "-p", "-Q", "-R", "-S", "-W", "-w",
    ]

    /// The first argument that is not an option or an option's value,
    /// without its `user@` or `:port`.
    private static func target(
        _ arguments: [String], optionsWithValues: Set<String>, longOptionsTakeValues: Bool = false
    ) -> String? {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--" { break }
            guard argument.hasPrefix("-"), argument.count > 1 else { return host(in: argument) }
            if argument.hasPrefix("--") {
                if longOptionsTakeValues, !argument.contains("=") { index += 1 }
                continue
            }
            // `-p 2222` takes the next argument; `-p2222` carries its own.
            // In a cluster such as `-vp 2222`, only the last letter can be
            // waiting for a value.
            let letters = argument.dropFirst()
            guard let first = letters.first, let last = letters.last else { continue }
            if optionsWithValues.contains("-\(first)"), letters.count > 1 { continue }
            if optionsWithValues.contains("-\(last)") { index += 1 }
        }
        return index < arguments.count ? host(in: arguments[index]) : nil
    }

    private static func host(in destination: String) -> String? {
        var host = Substring(destination)
        if host.hasPrefix("ssh://") { host = host.dropFirst(6) }
        if let at = host.lastIndex(of: "@") { host = host[host.index(after: at)...] }
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
            host = host[host.index(after: host.startIndex)..<close]
        } else if let colon = host.firstIndex(of: ":") {
            host = host[..<colon]
        }
        if let slash = host.firstIndex(of: "/") { host = host[..<slash] }
        return host.isEmpty ? nil : String(host)
    }
}
