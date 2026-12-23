import Foundation

/// Whether a pane has output to draw, and whether its frame loop is asleep.
///
/// The two are one decision, so they share a lock. The loop goes to sleep on
/// the main thread while the pty's read queue may be applying output: with
/// each fact on its own, output landing between "nothing to draw" and "asleep"
/// would wake nobody, and the pane would freeze until the next key.
final class FrameDemand: @unchecked Sendable {
    private let lock = NSLock()
    private var hasOutput = false
    private var isAsleep = false

    /// Output was applied to the terminal; from any thread. True when the
    /// loop was asleep, and the caller has to wake it: only the first of a
    /// burst does, so a program printing without pause costs the main thread
    /// nothing beyond its frames.
    func noteOutput() -> Bool {
        lock.withLock {
            hasOutput = true
            defer { isAsleep = false }
            return isAsleep
        }
    }

    /// True if output arrived since the last call.
    func takeOutput() -> Bool {
        lock.withLock {
            defer { hasOutput = false }
            return hasOutput
        }
    }

    /// Puts the loop to sleep, unless output arrived since it last looked;
    /// false then, and it has to stay up for that.
    func sleep() -> Bool {
        lock.withLock {
            guard !hasOutput else { return false }
            isAsleep = true
            return true
        }
    }

    /// The loop is up, for something other than output.
    func wake() { lock.withLock { isAsleep = false } }
}
