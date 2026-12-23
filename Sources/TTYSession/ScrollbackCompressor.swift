import Dispatch
import Foundation
import TTYVT

/// Compresses a terminal's history while its program is quiet.
///
/// It starts a quarter of a second after output stops and goes one bounded
/// step at a time, a millisecond apart, starting over whenever the terminal
/// reports activity.
/// It never waits for the terminal lock, so it cannot hold up output or a
/// frame, and between passes there is no timer at all -- an idle pane wakes
/// nothing.
final class ScrollbackCompressor: @unchecked Sendable {
    private let terminal: Terminal
    private let terminalLock: TerminalLock
    private let queue = DispatchQueue(label: "dev.scry.compress", qos: .utility)
    private let idle: TimeInterval
    private static let step: TimeInterval = 0.001

    private let stateLock = NSLock()
    /// A pass is scheduled or running; output need not schedule another.
    private var isArmed = false
    /// Woken since the last check, so a pass that just finished looks again.
    private var wasWoken = false
    /// Touched only on `queue`.
    private var activity: UInt64?

    init(terminal: Terminal, lock: TerminalLock, idle: TimeInterval = 0.25) {
        self.terminal = terminal
        terminalLock = lock
        self.idle = idle
    }

    /// Called for every read of output, so it is a flag and no more.
    func wake() {
        let arm = stateLock.withLock { () -> Bool in
            wasWoken = true
            guard !isArmed else { return false }
            isArmed = true
            return true
        }
        if arm { schedule(after: idle) }
    }

    /// For tests: whether a pass is pending.
    var isPending: Bool { stateLock.withLock { isArmed } }

    private func schedule(after delay: TimeInterval) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.run() }
    }

    private func run() {
        stateLock.withLock { wasWoken = false }
        if let delay = advance() { return schedule(after: delay) }
        // Done, unless output arrived while deciding so.
        let again = stateLock.withLock { () -> Bool in
            if !wasWoken { isArmed = false }
            return wasWoken
        }
        if again { schedule(after: idle) }
    }

    /// One step; the delay before the next, or nil when there is no more.
    private func advance() -> TimeInterval? {
        guard terminalLock.try() else { return idle }
        defer { terminalLock.unlock() }
        let now = terminal.compressionActivity
        guard now == activity else {
            activity = now
            return idle
        }
        return terminal.compressScrollbackStep() ? Self.step : nil
    }
}
