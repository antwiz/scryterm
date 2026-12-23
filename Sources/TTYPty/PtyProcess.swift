import CTTYPty
import Darwin
import Dispatch
import Foundation

/// A child process running on its own pty, with its output pumped to a handler.
///
/// Everything about the child is described with `posix_spawn` attributes and
/// file actions, built here. In a process with threads -- which any app is --
/// only async-signal-safe calls are legal between `fork` and `exec`, and Swift
/// offers no way to guarantee that, so no Swift runs in a forked child. The
/// fork is `ttypty_spawn`'s, in C, and only because `posix_spawn` cannot make
/// a session that the tty controls (see there).
public final class PtyProcess: @unchecked Sendable {
    /// How the child was configured.
    public struct Configuration: Sendable {
        /// Program to run. Resolved against `PATH` when it has no slash.
        public var executable: String
        /// Full argument vector *including* argv[0].
        public var arguments: [String]
        /// Working directory, or nil to inherit this process's.
        public var workingDirectory: String?
        /// Extra or overriding environment variables, merged over the parent's.
        public var environment: [String: String]
        /// Value for `TERM`.
        ///
        /// `xterm-256color` because we do not ship a terminfo entry yet. It
        /// understates what the emulator can do -- libghostty-vt supports far
        /// more -- but it is universally present, so nothing breaks. Revisit
        /// when we ship our own terminfo.
        public var term: String

        public init(
            executable: String,
            arguments: [String]? = nil,
            workingDirectory: String? = nil,
            environment: [String: String] = [:],
            term: String = "xterm-256color"
        ) {
            self.executable = executable
            self.arguments = arguments ?? [executable]
            self.workingDirectory = workingDirectory
            self.environment = environment
            self.term = term
        }

        /// Runs the user's login shell interactively, which is what a terminal
        /// does when opened with no command.
        public static func loginShell(
            workingDirectory: String? = nil,
            environment: [String: String] = [:]
        ) -> Configuration {
            // An app launched from Finder is not promised SHELL; the account
            // says what this user's shell is.
            let shell =
                ProcessInfo.processInfo.environment["SHELL"]
                ?? getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) }
                ?? "/bin/zsh"
            // A leading '-' in argv[0] is the convention that marks a login
            // shell, so profile files get sourced.
            let name = shell.split(separator: "/").last.map(String.init) ?? shell
            return Configuration(
                executable: shell,
                arguments: ["-\(name)"],
                workingDirectory: workingDirectory,
                environment: environment
            )
        }
    }

    /// The UTF-8 locale for a system locale identifier, which can carry
    /// things POSIX has no name for (`en_GB@rg=frzzzz`, `en_001`); those fall
    /// back to one every Mac has.
    public static func utf8Locale(for identifier: String) -> String {
        let base = identifier.prefix { $0 != "@" }
        let name = "\(base).UTF-8"
        guard let locale = newlocale(LC_CTYPE_MASK, name, nil) else { return "en_US.UTF-8" }
        freelocale(locale)
        return name
    }

    /// Why the child stopped.
    public enum Exit: Equatable, Sendable {
        case exited(code: Int32)
        case signaled(signal: Int32)
    }

    public let pty: Pty
    public let pid: pid_t
    public let configuration: Configuration

    /// How long one visit to the tty may last, in nanoseconds.
    private static let longestTurn: UInt64 = 8_000_000
    /// A read this large comes from a program with more to print; a prompt,
    /// a spinner or an echo is shorter, and nothing is worth waiting for.
    private static let fullRead = 512
    /// More than a tty holds. A program the child left running can print
    /// without end, and the child has still exited.
    private static let mostLeftByExit = 1 << 20

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var hasFinished = false

    /// Spawns `configuration` on a fresh pty sized to `size`.
    ///
    /// Output is delivered to `onOutput` in order, one call at a time, as a
    /// borrowed buffer that must not escape the call. Which of two private
    /// queues calls it changes with the output (`OutputHandoff`), so it must
    /// not depend on one. `onExit` fires once,
    /// after the final output has been delivered.
    public init(
        _ configuration: Configuration,
        size: PtySize,
        onOutput: @escaping @Sendable (UnsafeRawBufferPointer) -> Void,
        onExit: @escaping @Sendable (Exit) -> Void
    ) throws {
        self.configuration = configuration
        self.pty = try Pty(size: size)
        self.queue = DispatchQueue(label: "dev.scry.pty.\(configuration.executable)", qos: .userInitiated)

        do {
            guard let slave = pty.slaveFD else { throw PtyError.closed }
            self.pid = try Self.spawn(configuration, slave: slave)
        } catch {
            pty.releaseSlave()
            pty.close()
            throw error
        }

        // The child has the tty now. Dropping our slave descriptor is what
        // lets the reader see end-of-file when the child exits; holding it
        // would keep the tty alive forever. See Pty's documentation.
        pty.releaseSlave()

        startReading(onOutput: onOutput, onExit: onExit)
    }

    deinit {
        readSource?.cancel()
        exitSource?.cancel()
        // A closed pane lets go of its process while the child is still on
        // its way out, and an exit nobody waits for is a zombie until the
        // app quits. `finish` holds self, so it is not running now.
        if !hasFinished { Self.reapOnExit(pid) }
    }

    /// Waits for a child nobody watches any more, whenever it exits: one
    /// that ignores the hangup can outlive its pane by hours, so this holds
    /// no thread meanwhile.
    private static func reapOnExit(_ pid: pid_t) {
        let source = DispatchSource.makeProcessSource(
            identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        // The handler keeps the source alive, since nothing else does, until
        // the cancel drops it. A child already gone still raises the event.
        source.setEventHandler {
            source.cancel()
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        }
        source.resume()
    }

    // MARK: - Spawning

    private static func spawn(
        _ configuration: Configuration,
        slave: Int32
    ) throws -> pid_t {
        var attributes: posix_spawnattr_t?
        try retryingSyscallStatus("posix_spawnattr_init") {
            posix_spawnattr_init(&attributes)
        }
        defer { posix_spawnattr_destroy(&attributes) }

        // Reset every signal disposition to default and unblock everything.
        //
        // This is not optional hygiene. A signal mask is per-thread and is
        // inherited across spawn, and the Swift runtime and libdispatch block
        // signals on their threads -- so without this a child inherits a mask
        // in which SIGTERM, SIGINT and SIGWINCH are blocked. The symptom is a
        // terminal where Ctrl-C does nothing and programs never notice a
        // resize.
        //
        // Both attributes are inert unless their flag is set, which is the
        // easy half of this bug to miss: the setters below succeed either way.
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        try retryingSyscallStatus("posix_spawnattr_setsigdefault") {
            posix_spawnattr_setsigdefault(&attributes, &allSignals)
        }
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        try retryingSyscallStatus("posix_spawnattr_setsigmask") {
            posix_spawnattr_setsigmask(&attributes, &noSignals)
        }

        // The session is made by `ttypty_spawn` before this exec, not by
        // POSIX_SPAWN_SETSID: XNU applies that flag after the file actions,
        // so a child that opened the tty in one was never a session leader
        // when it did, and got no controlling terminal -- no SIGWINCH, no
        // SIGINT from ^C. SETEXEC turns the spawn into that child's exec.
        // CLOEXEC_DEFAULT closes every inherited descriptor -- the pty master
        // included -- except the ones the file actions install. SETSIGDEF and
        // SETSIGMASK arm the two attributes set above.
        let flags = Int16(
            POSIX_SPAWN_SETEXEC
                | POSIX_SPAWN_CLOEXEC_DEFAULT
                | POSIX_SPAWN_SETSIGDEF
                | POSIX_SPAWN_SETSIGMASK
        )
        try retryingSyscallStatus("posix_spawnattr_setflags") {
            posix_spawnattr_setflags(&attributes, flags)
        }

        var fileActions: posix_spawn_file_actions_t?
        try retryingSyscallStatus("posix_spawn_file_actions_init") {
            posix_spawn_file_actions_init(&fileActions)
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        // The child has already made this tty its controlling terminal, so
        // a dup of the descriptor it inherited is all stdio needs.
        for target in Int32(0)...Int32(2) {
            try retryingSyscallStatus("posix_spawn_file_actions_adddup2") {
                posix_spawn_file_actions_adddup2(&fileActions, slave, target)
            }
        }

        if let directory = configuration.workingDirectory {
            try retryingSyscallStatus("posix_spawn_file_actions_addchdir_np") {
                posix_spawn_file_actions_addchdir_np(&fileActions, directory)
            }
        }

        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = configuration.term
        // The renderer draws 24-bit colour, and TUIs only use it when told:
        // opencode, for one, falls back to a 256-colour approximation of its
        // theme without this.
        environment["COLORTERM"] = "truecolor"
        // Launched from another terminal, we would otherwise pass on its
        // name, and programs that special-case terminals would treat us as it.
        environment["TERM_PROGRAM"] = "scry"
        environment.removeValue(forKey: "TERM_PROGRAM_VERSION")
        // Stale geometry in the environment would contradict the real tty, and
        // some programs trust it over TIOCGWINSZ.
        environment.removeValue(forKey: "COLUMNS")
        environment.removeValue(forKey: "LINES")
        // A shell inherits this from the terminal that started it, and an app
        // launched from Finder has none to give: without a locale, the shell
        // and everything under it treat UTF-8 as bytes, and non-ASCII text in
        // prompts and listings breaks.
        if !["LC_ALL", "LC_CTYPE", "LANG"].contains(where: { environment[$0]?.isEmpty == false }) {
            environment["LANG"] = PtyProcess.utf8Locale(for: Locale.current.identifier)
        }
        environment.merge(configuration.environment) { _, override in override }

        var pid: pid_t = 0
        let status = withCStringVector(configuration.arguments) { argv in
            withCStringVector(environment.map { "\($0.key)=\($0.value)" }) { envp in
                ttypty_spawn(&pid, configuration.executable, &fileActions, &attributes, argv, envp, slave)
            }
        }
        // Failure comes back as the return value, not errno.
        guard status == 0 else {
            throw PtyError.system(call: "ttypty_spawn", errno: status)
        }
        return pid
    }

    // MARK: - I/O

    private func startReading(
        onOutput: @escaping @Sendable (UnsafeRawBufferPointer) -> Void,
        onExit: @escaping @Sendable (Exit) -> Void
    ) {
        // One buffer for the process's lifetime. 64 KiB comfortably exceeds a
        // pty's own buffer, so a burst of output is usually a single read.
        let capacity = 64 * 1024
        // Shared by both dispatch sources, which run on the same serial
        // queue, so reads into it never overlap. That invariant is what makes
        // the unchecked capture safe; a raw buffer pointer cannot express it.
        nonisolated(unsafe) let buffer = UnsafeMutableRawBufferPointer.allocate(
            byteCount: capacity, alignment: 16
        )

        let handoff = OutputHandoff(
            label: "dev.scry.pty.parse.\(configuration.executable)", qos: .userInitiated, handler: onOutput)

        /// Reads until the tty has nothing more to give. Returns true once the
        /// child has closed it. Both sources call this, and both run on the
        /// same serial queue, so reads never overlap on the shared buffer.
        ///
        /// The read source reads ahead of a program in full flow, when there
        /// is a core to spare for it: it lingers for the next write, and may
        /// hand over the parsing. It goes back to dispatch now and then all
        /// the same, since the child's exit waits on this queue. The exit
        /// takes only what the child can have left.
        let drain: @Sendable (_ isExit: Bool) -> Bool = { [weak self] isExit in
            guard let self else { return true }
            let turnEnds = DispatchTime.now().uptimeNanoseconds + Self.longestTurn
            var taken = 0
            var hasSlot = false
            defer { if hasSlot { ReadAheadSlots.shared.give() } }
            var isFlowing = false
            while true {
                let outcome: Pty.ReadOutcome
                do {
                    outcome = try isFlowing ? self.pty.readLingering(into: buffer) : self.pty.read(into: buffer)
                } catch {
                    return true
                }
                switch outcome {
                case .bytes(let count):
                    guard count > 0 else { return false }
                    let isFull = !isExit && count >= Self.fullRead
                    if isFull, !hasSlot { hasSlot = ReadAheadSlots.shared.take() }
                    isFlowing = isFull && hasSlot
                    handoff.take(UnsafeRawBufferPointer(rebasing: buffer[0..<count]), mayHandOver: hasSlot)
                    taken += count
                    if isExit ? taken > Self.mostLeftByExit : DispatchTime.now().uptimeNanoseconds > turnEnds {
                        return false
                    }
                case .wouldBlock:
                    return false
                case .endOfFile:
                    return true
                }
            }
        }

        let readSource = DispatchSource.makeReadSource(
            fileDescriptor: pty.masterFD, queue: queue
        )
        self.readSource = readSource
        readSource.setEventHandler { [weak self] in
            guard drain(false) else { return }
            handoff.finish()
            self?.finish(onExit: onExit)
        }
        // The master closes here, not when the child is reaped: dispatch
        // must be done with a descriptor before it closes, or it can go on
        // watching whatever file reuses the number.
        readSource.setCancelHandler { [pty] in
            buffer.deallocate()
            pty.close()
        }

        // A child can exit with output still sitting in the tty buffer, and
        // the two sources fire in no guaranteed order. So the exit handler
        // drains before reporting, and reports even without end-of-file: a
        // surviving grandchild can hold the slave open forever, and the child
        // is still gone.
        let exitSource = DispatchSource.makeProcessSource(
            identifier: pid, eventMask: .exit, queue: queue
        )
        self.exitSource = exitSource
        exitSource.setEventHandler { [weak self] in
            _ = drain(true)
            handoff.finish()
            self?.finish(onExit: onExit)
        }

        readSource.resume()
        exitSource.resume()
    }

    /// Reaps the child and reports its exit, exactly once.
    private func finish(onExit: @escaping @Sendable (Exit) -> Void) {
        lock.lock()
        if hasFinished {
            lock.unlock()
            return
        }
        hasFinished = true
        lock.unlock()

        readSource?.cancel()
        exitSource?.cancel()

        var exit = Exit.exited(code: 0)
        var status: Int32 = 0
        // The read source can report end-of-file before the child is
        // reapable, so block here rather than spinning on WNOHANG.
        if waitpid(pid, &status, 0) == pid {
            if status & 0o177 == 0 {
                exit = .exited(code: (status >> 8) & 0xFF)
            } else {
                exit = .signaled(signal: status & 0o177)
            }
        }

        onExit(exit)
    }

    // MARK: - Control

    /// Sends a signal to the child's process group, which is what a terminal
    /// does: the signal reaches the whole foreground job, not just the shell.
    public func signal(_ signal: Int32) {
        // The child is a session leader, so its pgid equals its pid.
        Darwin.kill(-pid, signal)
    }

    public func terminate() { signal(SIGTERM) }
    public func interrupt() { signal(SIGINT) }
    public func kill() { signal(SIGKILL) }

    /// Reports a new grid size to the tty.
    public func setSize(_ size: PtySize) throws {
        try pty.setSize(size)
    }
}

// MARK: - Helpers

/// Wraps a call that returns an `errno` value directly instead of setting the
/// global -- the `posix_spawn` family's convention.
@discardableResult
private func retryingSyscallStatus(_ name: String, _ body: () -> Int32) throws -> Int32 {
    let status = body()
    guard status == 0 else { throw PtyError.system(call: name, errno: status) }
    return status
}

/// Builds a NULL-terminated `char *[]` valid for the duration of `body`.
private func withCStringVector<T>(
    _ strings: [String],
    _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> T
) -> T {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for pointer in pointers where pointer != nil { free(pointer) } }
    return pointers.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
}

// MARK: - Working directory

extension PtyProcess {
    /// The working directory of whatever runs in the foreground of this pty,
    /// asked of the kernel.
    ///
    /// The terminal learns a directory only when the shell reports it (OSC 7),
    /// and most shells do not without integration installed. The foreground
    /// process group's leader is what the user is looking at -- the shell at
    /// a prompt, an editor while one runs -- so its directory is the honest
    /// answer, falling back to the child we spawned.
    public var workingDirectory: String? {
        Self.workingDirectory(of: pty.foregroundProcessGroup ?? pid)
            ?? Self.workingDirectory(of: pid)
    }

    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return nil
        }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { buffer in
            let bytes = buffer.prefix { $0 != 0 }
            return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
        }
    }
}

// MARK: - Foreground program

extension PtyProcess {
    /// The name of the program in the foreground, when it is not the one we
    /// spawned: what closing this pane would interrupt.
    ///
    /// The foreground process group is the job the tty sends keystrokes to,
    /// and a shell waiting at its prompt is its own foreground group. So a
    /// different group there was started from the shell and is still running
    /// -- an editor, a build, ssh. Asking whether the cursor sits at a prompt
    /// would do too, but only under shell integration; this needs none.
    public var foregroundProgram: String? {
        guard let foreground = pty.foregroundProcessGroup, foreground != pid else { return nil }
        return Self.name(of: foreground) ?? "a program"
    }

    static func name(of pid: pid_t) -> String? {
        // proc_name writes at most twice MAXCOMLEN, and says how much.
        var buffer = [CChar](repeating: 0, count: Int(MAXCOMLEN) * 2 + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
