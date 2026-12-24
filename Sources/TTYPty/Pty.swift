import CTTYPty
import Darwin
import Dispatch
import Foundation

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
/// The child claims the tty as its controlling terminal with `TIOCSCTTY`
/// once it leads a session (`ttypty_spawn`); without one, job control and
/// signal delivery break -- no program ever hears of a resize.
///
/// Writes come from the main thread (typing) and the read queue (the
/// terminal's replies, under the terminal lock) while the read queue may
/// close the master, so the descriptor's state is behind a lock: a write
/// that lost the race to a close would otherwise land on whatever file
/// reused the number.
public final class Pty: @unchecked Sendable {
    /// The master file descriptor. Non-blocking and close-on-exec. Read it
    /// only for a dispatch source; every other use goes through the lock.
    public let masterFD: Int32

    /// Filesystem path of the slave device.
    public let slavePath: String

    /// The parent's slave descriptor, held only until a child has the tty.
    /// Nil once ``releaseSlave()`` has run.
    public private(set) var slaveFD: Int32?

    private let lock = NSLock()
    /// No more reads or writes. The descriptor itself may stay open a little
    /// longer, until the write source lets go of it.
    private var isClosed = false
    private var isDescriptorClosed = false
    /// Bytes the tty would not take yet, oldest first.
    private var pending: [UInt8] = []
    /// Watches for room in the tty, and exists only while `pending` does.
    private var writeSource: DispatchSourceWrite?
    /// Write sources cancelled whose cancel handler has not run: the
    /// descriptor stays open until it has, as dispatch requires.
    private var cancellingSources = 0
    private let writeQueue = DispatchQueue(label: "dev.scry.pty.write")

    /// What may wait for a program that is not reading its input. Far more
    /// than any paste or reply; past it a program is not coming back for it.
    static let pendingLimit = 16 << 20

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
        // A live write source holds this object, so none is left by now.
        if !isDescriptorClosed { Darwin.close(masterFD) }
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
        lock.lock()
        defer { lock.unlock() }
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
        lock.lock()
        defer { lock.unlock() }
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
        guard !lock.withLock({ isClosed }) else { throw PtyError.closed }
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

    /// Reads, giving a program in full flow a moment to write again.
    ///
    /// It does so within microseconds of each read, a kilobyte at a time,
    /// which is less than any way of sleeping until then costs. So it asks
    /// again for ten microseconds, then sleeps for up to a millisecond, and
    /// only then says there is nothing. Only on the queue that reads, which
    /// is what keeps the descriptor open meanwhile.
    func readLingering(into buffer: UnsafeMutableRawBufferPointer) throws -> ReadOutcome {
        var outcome = try read(into: buffer)
        guard outcome == .wouldBlock else { return outcome }
        let sleepsAt = DispatchTime.now().uptimeNanoseconds + 10_000
        while outcome == .wouldBlock, DispatchTime.now().uptimeNanoseconds < sleepsAt {
            outcome = try read(into: buffer)
        }
        guard outcome == .wouldBlock else { return outcome }
        var watched = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
        return poll(&watched, 1, 1) > 0 ? try read(into: buffer) : .wouldBlock
    }

    /// Runs `body` with the master while it cannot be closed; nil once it is.
    func withDescriptor<T>(_ body: (Int32) -> T) -> T? {
        lock.withLock { isClosed ? nil : body(masterFD) }
    }

    /// The foreground process group of the tty, or nil once it is closed.
    public var foregroundProcessGroup: pid_t? {
        lock.withLock {
            guard !isClosed else { return nil }
            let group = tcgetpgrp(masterFD)
            return group > 0 ? group : nil
        }
    }

    /// Hands `bytes` to the tty, in order after everything written before.
    ///
    /// Never blocks and never spins. What the tty takes now goes at once;
    /// the rest waits for a write source to say there is room. A program
    /// that is not reading its input -- busy, stopped, or asking questions
    /// faster than it reads the answers -- fills the tty, and the terminal's
    /// replies are written under the terminal lock: waiting there would stop
    /// the program's output and every frame of its pane.
    ///
    /// Throws ``PtyError/closed`` once closed, `EIO` when the child has
    /// closed its side, and `ENOBUFS` past ``pendingLimit``.
    public func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard !bytes.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { throw PtyError.closed }
        guard pending.isEmpty else {
            guard pending.count + bytes.count <= Self.pendingLimit else {
                throw PtyError.system(call: "write", errno: ENOBUFS)
            }
            pending.append(contentsOf: bytes)
            return
        }
        let written = try writeAvailable(bytes)
        guard written < bytes.count else { return }
        pending.append(contentsOf: bytes[written...])
        armWriteSource()
    }

    public func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try write($0) }
    }

    public func write(_ string: String) throws {
        var copy = string
        try copy.withUTF8 { try write(UnsafeRawBufferPointer($0)) }
    }

    /// Writes what the tty will take now and says how much that was. Under
    /// the lock.
    private func writeAvailable(_ bytes: UnsafeRawBufferPointer) throws -> Int {
        guard let base = bytes.baseAddress else { return 0 }
        var written = 0
        while written < bytes.count {
            let n = Darwin.write(masterFD, base + written, bytes.count - written)
            if n > 0 {
                written += n
                continue
            }
            switch errno {
            case EINTR: continue
            case EAGAIN: return written
            default: throw PtyError.system(call: "write", errno: errno)
            }
        }
        return written
    }

    /// Waits for room in the tty. Under the lock, with bytes pending.
    private func armWriteSource() {
        guard writeSource == nil else { return }
        let source = DispatchSource.makeWriteSource(fileDescriptor: masterFD, queue: writeQueue)
        source.setEventHandler { [weak self] in self?.writePending() }
        // Strong: the descriptor must outlive the source.
        source.setCancelHandler { [self] in
            lock.withLock {
                cancellingSources -= 1
                closeDescriptorIfReleased()
            }
        }
        writeSource = source
        source.resume()
    }

    /// The tty has room: sends what waited, and stops watching once
    /// nothing does. On the write queue.
    private func writePending() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        do {
            let written = try pending.withUnsafeBytes { try writeAvailable($0) }
            pending.removeFirst(written)
        } catch {
            // The child closed its side; nobody will read these.
            pending.removeAll()
        }
        if pending.isEmpty { cancelWriteSource() }
    }

    /// Under the lock.
    private func cancelWriteSource() {
        guard let source = writeSource else { return }
        writeSource = nil
        cancellingSources += 1
        source.cancel()
    }

    /// Under the lock.
    private func closeDescriptorIfReleased() {
        guard isClosed, !isDescriptorClosed, cancellingSources == 0 else { return }
        isDescriptorClosed = true
        Darwin.close(masterFD)
    }

    /// Closes the master, dropping anything still waiting to be written.
    /// Idempotent. A dispatch source reading the master must be cancelled
    /// first, and this called from its cancel handler.
    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        pending.removeAll()
        cancelWriteSource()
        closeDescriptorIfReleased()
    }
}
