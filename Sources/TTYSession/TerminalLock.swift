import Foundation

/// The lock on a session's terminal, taken in turns.
///
/// A plain lock may go again to the thread that just let go of it. Parsing
/// a flood of output takes it thousands of times a second with nothing in
/// between, and a frame waited milliseconds for a turn. Here whoever comes
/// next holds `turn` while it waits, so the parser queues behind it, and a
/// frame waits for the one write in progress.
final class TerminalLock: NSLocking, @unchecked Sendable {
    private let turn = NSLock()
    private let held = NSLock()

    func lock() {
        turn.lock()
        held.lock()
        turn.unlock()
    }

    func unlock() { held.unlock() }

    /// Takes it only if nobody holds it or waits for it.
    func `try`() -> Bool {
        guard turn.try() else { return false }
        defer { turn.unlock() }
        return held.try()
    }
}
