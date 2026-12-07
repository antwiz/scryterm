import Foundation

/// Runs a program for its standard output, and never for longer than a
/// deadline.
///
/// `Process` with a watchdog is not enough: reading its pipe to end of file
/// waits for every holder of the write end, and a grandchild -- something a
/// login shell's startup files launched in the background -- can hold it for
/// good. So the child leads a session of its own, and with it a process
/// group, the pipe is read with `poll` against the deadline, and when the
/// deadline passes the whole group is killed.
public enum BoundedCommand {
    public struct Result: Sendable, Equatable {
        /// The exit status; nil when it was killed or did not exit by itself.
        public var status: Int32?
        public var output: Data
        public var timedOut: Bool
    }

    /// Runs `executable` with `arguments` (the first is `argv[0]`) and
    /// exactly `environment`, standard input from `/dev/null` and standard
    /// error discarded. Blocks for up to `timeout`, so call it off the main
    /// thread. Nil when it could not be started.
    public static func run(
        _ executable: String, arguments: [String], environment: [String: String], timeout: TimeInterval
    ) -> Result? {
        var pipe: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipe) == 0 else { return nil }
        let (readEnd, writeEnd) = (pipe[0], pipe[1])
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A session of its own: its group is the one to kill, and with no
        // controlling terminal an interactive shell cannot take over the
        // terminal of whoever started Scry. Default signal handling and an
        // empty mask, which take effect only with their flags: the Swift
        // runtime's threads block signals, and a child inheriting that mask
        // ignores SIGTERM. And no descriptor of the app's but the three set
        // up here.
        var none = sigset_t()
        sigemptyset(&none)
        posix_spawnattr_setsigmask(&attributes, &none)
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))

        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in argv { free(pointer) }
            for pointer in envp { free(pointer) }
        }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(writeEnd)
        guard spawned == 0 else {
            close(readEnd)
            return nil
        }

        let deadline = Date().addingTimeInterval(timeout)
        var output = Data()
        var timedOut = false
        var buffer = [UInt8](repeating: 0, count: 16384)
        reading: while true {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                timedOut = true
                break
            }
            var descriptor = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(min(remaining * 1000, 60_000).rounded(.up)))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            let count = buffer.withUnsafeMutableBytes { read(readEnd, $0.baseAddress, $0.count) }
            switch count {
            case 0: break reading
            case ..<0: if errno != EINTR && errno != EAGAIN { break reading }
            default: output.append(contentsOf: buffer[..<count])
            }
        }
        close(readEnd)

        // End of file can come before the exit, or without it, when the
        // program closed its output and carried on.
        var status: Int32 = 0
        var exited = false
        while !timedOut {
            let result = waitpid(pid, &status, WNOHANG)
            if result == pid {
                exited = true
                break
            }
            if result < 0 && errno != EINTR { break }
            if deadline.timeIntervalSinceNow <= 0 {
                timedOut = true
                break
            }
            usleep(10_000)
        }
        if !exited {
            kill(-pid, SIGKILL)
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            return Result(status: nil, output: output, timedOut: timedOut)
        }
        // Whatever it left behind holding nothing of ours is not waited for.
        let code: Int32? = (status & 0x7f) == 0 ? (status >> 8) & 0xff : nil
        return Result(status: code, output: output, timedOut: false)
    }
}
