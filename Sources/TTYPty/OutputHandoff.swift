import Darwin
import Dispatch
import Foundation

/// Lets the tty be read while earlier output is still being parsed.
///
/// A read of a pty's master returns about a kilobyte, however much room it
/// is given, and the program writing cannot go on until that read is made.
/// Parsed where it is read, output that is slow to parse -- styled, wide --
/// keeps the program waiting for every kilobyte of it. Handed over here, the
/// program fills the tty again meanwhile.
///
/// It costs a wake and a copy, which output that parses faster than the tty
/// delivers it never earns back. So output is parsed in place until parsing
/// is what the program waits for, and again once it no longer is.
///
/// Everything but the parsing happens on the reader's own serial queue.
final class OutputHandoff: @unchecked Sendable {
    typealias Handler = @Sendable (UnsafeRawBufferPointer) -> Void

    /// What may be read ahead of the parser, and so what can still appear
    /// after ^C: a few milliseconds of parsing at the slowest.
    static let capacity = 128 * 1024
    /// The most parsed in one call. The handler takes the terminal lock, and
    /// a frame waits for it: about a tenth of a millisecond at this size.
    static let slice = 4 * 1024
    /// How much output is judged before choosing again.
    private static let window = 256 * 1024
    /// Parsing slower than this, in nanoseconds a kilobyte, is handed over,
    /// and it is taken back below the second. About what a read of the tty
    /// costs; two numbers, so output near one does not switch back and forth.
    private static let slow: UInt64 = 2500
    private static let quick: UInt64 = 2000

    private let handler: Handler
    private let parseQueue: DispatchQueue

    // Read and written on the reader's queue alone.
    private(set) var isHandingOver = false
    private var judged = 0

    private let condition = NSCondition()
    // Under the condition's lock.
    private var filling: [UInt8] = []
    private var isParsing = false
    private var nanoseconds: UInt64 = 0
    private var parsed = 0

    init(label: String, qos: DispatchQoS, handler: @escaping Handler) {
        self.handler = handler
        self.parseQueue = DispatchQueue(label: label, qos: qos)
    }

    /// Takes output in order. The bytes are the caller's again on return.
    /// Waits only when the parser is a whole buffer behind, which is what
    /// holds back a program that prints faster than it can be shown.
    ///
    /// Parsed in place whatever it costs unless `mayHandOver`.
    func take(_ bytes: UnsafeRawBufferPointer, mayHandOver: Bool = true) {
        guard mayHandOver else {
            if isHandingOver {
                finish()
                isHandingOver = false
            }
            handler(bytes)
            return
        }
        if isHandingOver { hand(bytes) } else { parse(bytes) }
        judged += bytes.count
        if judged >= Self.window { choose() }
    }

    /// Returns once everything taken has been handled.
    func finish() {
        condition.withLock {
            while isParsing { condition.wait() }
        }
    }

    private func choose() {
        judged = 0
        // Nothing may be parsed in place while older output is waiting.
        if isHandingOver { finish() }
        let rate = condition.withLock {
            defer {
                nanoseconds = 0
                parsed = 0
            }
            return nanoseconds * 1024 / UInt64(max(1, parsed))
        }
        isHandingOver = rate > (isHandingOver ? Self.quick : Self.slow)
        if !isHandingOver { condition.withLock { filling = [] } }
    }

    private func hand(_ bytes: UnsafeRawBufferPointer) {
        let start = condition.withLock {
            while !filling.isEmpty, filling.count + bytes.count > Self.capacity { condition.wait() }
            filling.append(contentsOf: bytes)
            defer { isParsing = true }
            return !isParsing
        }
        if start { parseQueue.async { self.parseWhatWaits() } }
    }

    private func parseWhatWaits() {
        var batch: [UInt8] = []
        while true {
            batch.removeAll(keepingCapacity: true)
            let more = condition.withLock {
                swap(&batch, &filling)
                isParsing = !batch.isEmpty
                condition.broadcast()
                return isParsing
            }
            guard more else { return }
            batch.withUnsafeBytes { bytes in
                var start = 0
                while start < bytes.count {
                    let end = min(start + Self.slice, bytes.count)
                    parse(UnsafeRawBufferPointer(rebasing: bytes[start..<end]))
                    start = end
                }
            }
        }
    }

    private func parse(_ bytes: UnsafeRawBufferPointer) {
        let start = DispatchTime.now().uptimeNanoseconds
        handler(bytes)
        let spent = DispatchTime.now().uptimeNanoseconds - start
        condition.withLock {
            nanoseconds += spent
            parsed += bytes.count
        }
    }
}

/// How many panes may read ahead at once.
///
/// Reading ahead spends a second core to finish sooner. With a flood in
/// every pane there is none to spare, and all of them finish later for it.
final class ReadAheadSlots: @unchecked Sendable {
    static let shared = ReadAheadSlots(max(1, ProcessInfo.processInfo.activeProcessorCount / 4))

    private let lock = NSLock()
    private var free: Int

    init(_ count: Int) { free = count }

    func take() -> Bool {
        lock.withLock {
            guard free > 0 else { return false }
            free -= 1
            return true
        }
    }

    func give() { lock.withLock { free += 1 } }
}
