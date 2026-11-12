import CTTYPty
import Darwin

/// Errors from pty allocation, spawning, and I/O.
public enum PtyError: Error, Equatable, Sendable {
    /// A syscall failed. `errno` is captured at the point of failure.
    case system(call: String, errno: Int32)
    /// The pty has been closed and can no longer be used.
    case closed

    var errnoDescription: String {
        guard case .system(let call, let code) = self else { return "closed" }
        return "\(call): \(String(cString: strerror(code))) (\(code))"
    }
}

/// Wraps a syscall that reports failure as -1 with `errno` set, retrying on
/// `EINTR`.
@discardableResult
func retryingSyscall(_ name: String, _ body: () -> Int32) throws -> Int32 {
    while true {
        let result = body()
        if result >= 0 { return result }
        if errno == EINTR { continue }
        throw PtyError.system(call: name, errno: errno)
    }
}

/// The grid geometry a tty reports to the programs running on it.
public struct PtySize: Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    /// Total width of the grid in pixels, i.e. `columns * cellWidth`.
    public var widthPx: Int
    /// Total height of the grid in pixels, i.e. `rows * cellHeight`.
    public var heightPx: Int

    public init(columns: Int, rows: Int, widthPx: Int = 0, heightPx: Int = 0) {
        self.columns = columns
        self.rows = rows
        self.widthPx = widthPx
        self.heightPx = heightPx
    }

    /// Builds a size from a grid and its cell metrics, which is how a renderer
    /// naturally knows it.
    public init(columns: Int, rows: Int, cellWidthPx: Int, cellHeightPx: Int) {
        self.init(
            columns: columns,
            rows: rows,
            widthPx: columns * cellWidthPx,
            heightPx: rows * cellHeightPx
        )
    }
}

/// A pseudoterminal: the master side of a tty pair, plus the slave descriptor
/// until a child has taken over the tty.
///
/// Two pieces of macOS behavior shape this type, both verified rather than
/// assumed:
///
/// - The window-size ioctls fail with `ENOTTY` on a master whose slave has
///   never been opened. So the initial size cannot be set after allocating the
///   pty; it has to be established atomically, which is what `openpty` is for.
/// - When the last slave descriptor closes, reads on the master return 0.
///   So the slave cannot be opened and closed here just to size the tty --
///   that would hand the reader an immediate end-of-file.
///
/// Together those force the sequence: allocate the pair with the size set,
/// hold the slave open across the spawn, then release it with
/// ``releaseSlave()`` so the tty dies with its child rather than outliving it.
///
/// The child still opens the slave *itself*, by path. A session leader
/// acquires its controlling terminal by `open`ing a tty, and inheriting an
/// already-open descriptor does not count; without a controlling terminal,
/// job control and signal delivery break.
public final class Pty {
    /// The master file descriptor. Non-blocking and close-on-exec.
    public let masterFD: Int32

    /// Filesystem path of the slave device, which the child opens by name.
    public let slavePath: String

    /// The parent's slave descriptor, held only until a child has the tty.
    /// Nil once ``releaseSlave()`` has run.
    public private(set) var slaveFD: Int32?

    private var isClosed = false

    /// Allocates a pty pair with `size` already applied.
    public init(size: PtySize) throws {
        var master: Int32 = -1
        var slave: Int32 = -1
        var path = [CChar](repeating: 0, count: 1024)

        try retryingSyscall("openpty") {
            path.withUnsafeMutableBufferPointer { buffer in
                ttypty_open(
                    &master,
                    &slave,
                    buffer.baseAddress,
                    buffer.count,
                    UInt16(clamping: size.rows),
                    UInt16(clamping: size.columns),
                    UInt16(clamping: size.widthPx),
                    UInt16(clamping: size.heightPx)
                )
            }
        }

        self.masterFD = master
        self.slaveFD = slave
        self.slavePath = String(decoding: path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)

        do {
            // Non-blocking: reads are driven by a dispatch source, which must
            // never block the queue it runs on.
            let flags = try retryingSyscall("fcntl(F_GETFL)") { fcntl(master, F_GETFL) }
            try retryingSyscall("fcntl(F_SETFL)") {
                fcntl(master, F_SETFL, flags | O_NONBLOCK)
            }
            // Belt and braces alongside POSIX_SPAWN_CLOEXEC_DEFAULT: a child
            // must never inherit either side.
            try retryingSyscall("fcntl(F_SETFD, master)") {
                fcntl(master, F_SETFD, FD_CLOEXEC)
            }
            try retryingSyscall("fcntl(F_SETFD, slave)") {
                fcntl(slave, F_SETFD, FD_CLOEXEC)
            }
        } catch {
            Darwin.close(master)
            Darwin.close(slave)
            throw error
        }
    }

    deinit {
        if let slaveFD { Darwin.close(slaveFD) }
        if !isClosed { Darwin.close(masterFD) }
    }

    /// Closes the parent's slave descriptor. Call once a child has opened the
    /// tty, and not before.
    ///
    /// Until this runs, the tty stays alive even after every child exits, so
    /// the reader never sees end-of-file. After it runs, the tty is owned
    /// entirely by the child. Idempotent.
    public func releaseSlave() {
        guard let fd = slaveFD else { return }
        slaveFD = nil
        Darwin.close(fd)
    }

    /// Reports a new window size to the tty, which delivers SIGWINCH to the
    /// foreground process group.
    public func setSize(_ size: PtySize) throws {
        guard !isClosed else { throw PtyError.closed }
        try retryingSyscall("ioctl(TIOCSWINSZ)") {
            ttypty_set_winsize(
                masterFD,
                UInt16(clamping: size.rows),
                UInt16(clamping: size.columns),
                UInt16(clamping: size.widthPx),
                UInt16(clamping: size.heightPx)
            )
        }
    }

    /// Reads the window size back from the tty. Mainly useful in tests.
    public func size() throws -> PtySize {
        guard !isClosed else { throw PtyError.closed }
        var ws = winsize()
        try retryingSyscall("ioctl(TIOCGWINSZ)") { ttypty_get_winsize(masterFD, &ws) }
        return PtySize(
            columns: Int(ws.ws_col),
            rows: Int(ws.ws_row),
            widthPx: Int(ws.ws_xpixel),
            heightPx: Int(ws.ws_ypixel)
        )
    }

    /// Result of a read attempt on the master.
    public enum ReadOutcome: Equatable, Sendable {
        /// Bytes are available in the buffer's first `count` positions.
        case bytes(count: Int)
        /// Nothing to read right now; the fd is non-blocking.
        case wouldBlock
        /// The child closed the tty. On Darwin this surfaces as `EIO` rather
        /// than a zero-length read, which is easy to mistake for a failure.
        case endOfFile
    }

    /// Reads whatever is available into `buffer`.
    public func read(into buffer: UnsafeMutableRawBufferPointer) throws -> ReadOutcome {
        guard !isClosed else { throw PtyError.closed }
        guard let base = buffer.baseAddress, !buffer.isEmpty else {
            return .bytes(count: 0)
        }

        while true {
            let n = Darwin.read(masterFD, base, buffer.count)
            if n > 0 { return .bytes(count: n) }
            if n == 0 { return .endOfFile }
            switch errno {
            case EINTR: continue
            case EAGAIN: return .wouldBlock
            case EIO: return .endOfFile
            default: throw PtyError.system(call: "read", errno: errno)
            }
        }
    }

    /// Writes all of `bytes` to the tty, looping over partial writes.
    ///
    /// The fd is non-blocking, so a full tty buffer surfaces as `EAGAIN`. This
    /// spins on that rather than dropping input: keystrokes are small and a
    /// full buffer means the program is not reading, which is transient.
    public func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard !isClosed else { throw PtyError.closed }
        guard var base = bytes.baseAddress else { return }
        var remaining = bytes.count

        while remaining > 0 {
            let n = Darwin.write(masterFD, base, remaining)
            if n > 0 {
                base = base.advanced(by: n)
                remaining -= n
                continue
            }
            switch errno {
            case EINTR, EAGAIN: continue
            default: throw PtyError.system(call: "write", errno: errno)
            }
        }
    }

    public func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try write($0) }
    }

    public func write(_ string: String) throws {
        var copy = string
        try copy.withUTF8 { try write(UnsafeRawBufferPointer($0)) }
    }

    /// Closes the master. Idempotent.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        Darwin.close(masterFD)
    }
}
