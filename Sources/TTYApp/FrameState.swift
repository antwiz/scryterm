import Foundation
import TTYVT

/// The render state a pane draws from, and whether a program is holding it.
///
/// A hold begins inside a terminal write, on the pty's read queue, and has to
/// capture the frame there and then; the main thread may be drawing the last
/// one. So this has a lock of its own, always taken inside the terminal's and
/// never the other way round: whoever holds it must not ask for the terminal.
/// A reader that has to wait waits for one frame to be built.
final class FrameState: @unchecked Sendable {
    /// What a program may hold the screen for: long enough for
    /// any redraw, short enough that one that crashed holding it is not
    /// mistaken for a hung terminal.
    static let longestHold: TimeInterval = 1

    private let lock = NSLock()
    private let state: RenderState
    private var heldSince: TimeInterval?
    private let now: @Sendable () -> TimeInterval

    init(now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws {
        state = try RenderState()
        self.now = now
    }

    /// The program took hold of the screen, or let go. Under the terminal
    /// lock.
    func setHeld(_ held: Bool, by terminal: Terminal) {
        lock.withLock {
            heldSince = held ? now() : nil
            // The frame the program wants left up: what is on the screen
            // now, not whatever was drawn last. A failed capture leaves that.
            if held { try? state.update(from: terminal) }
        }
    }

    /// Starts catching up with the terminal, under its lock; false while a
    /// hold says not to. When true, ``endUpdate()`` must follow, and the
    /// state belongs to the caller until it does.
    func beginUpdate(from terminal: Terminal) throws -> Bool {
        lock.lock()
        guard heldSince == nil else {
            lock.unlock()
            return false
        }
        do {
            try state.beginUpdate(from: terminal)
            return true
        } catch {
            lock.unlock()
            throw error
        }
    }

    func endUpdate() throws {
        defer { lock.unlock() }
        try state.endUpdate()
    }

    func withState<T>(_ body: (RenderState) throws -> T) rethrows -> T {
        try lock.withLock { try body(state) }
    }

    /// A program has held the screen for too long.
    var holdHasExpired: Bool {
        lock.withLock { heldSince.map { now() - $0 >= Self.longestHold } ?? false }
    }

    /// How long the hold in force has left, or nil when there is none: the
    /// frame loop sleeps through a hold, and has to be up for its end.
    var holdTimeRemaining: TimeInterval? {
        lock.withLock { heldSince.map { max(0, $0 + Self.longestHold - now()) } }
    }

    /// Stops honouring the hold in force: it ran out, or the user scrolled
    /// and wants to see what is there.
    func ignoreHold() { lock.withLock { heldSince = nil } }
}
