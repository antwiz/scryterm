import Dispatch
import Foundation
import Testing
import os

@testable import TTYSession

@Test func aFrameGetsItsTurnDuringAFlood() throws {
    // A plain lock goes again to the thread that just let go of it, and a
    // frame waited for the parser to pause.
    let lock = TerminalLock()
    let turns = OSAllocatedUnfairLock(initialState: 0)
    let stop = DispatchSemaphore(value: 0)
    let stopped = DispatchSemaphore(value: 0)
    Thread {
        while stop.wait(timeout: .now()) != .success {
            lock.withLock {
                turns.withLock { $0 += 1 }
                usleep(2000)
            }
        }
        stopped.signal()
    }.start()
    usleep(20_000)
    var passedOver = 0
    for _ in 0..<40 {
        let before = turns.withLock { $0 }
        lock.withLock { passedOver += turns.withLock { $0 } - before }
        usleep(1000)
    }
    stop.signal()
    stopped.wait()
    // Turns, not milliseconds: a sleep of 2 ms takes 8 on some machines. The
    // parser can begin one more as the frame arrives, so one each is fair; a
    // plain lock lets it go hundreds of times.
    #expect(passedOver <= 40, "the parser went \(passedOver) times first, over 40 frames")
}

@Test func theLockIsNotTakenOutOfTurn() {
    let lock = TerminalLock()
    #expect(lock.try())
    #expect(!lock.try())
    lock.unlock()
    #expect(lock.try())
    lock.unlock()
}
