import Dispatch
import Foundation
import Testing

@testable import TTYSession

@Test func aFrameGetsItsTurnDuringAFlood() throws {
    // A plain lock goes again to the thread that just let go of it, and a
    // frame waited for the parser to pause.
    let lock = TerminalLock()
    let stop = DispatchSemaphore(value: 0)
    let stopped = DispatchSemaphore(value: 0)
    Thread {
        while stop.wait(timeout: .now()) != .success {
            lock.withLock { _ = usleep(2000) }
        }
        stopped.signal()
    }.start()
    usleep(20_000)
    var waits: [Double] = []
    for _ in 0..<40 {
        let start = DispatchTime.now().uptimeNanoseconds
        lock.withLock { waits.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
        usleep(1000)
    }
    stop.signal()
    stopped.wait()
    // One hold is 2 ms and more. The middle one, since a busy machine can
    // delay any single wait.
    #expect(waits.sorted()[20] < 6, "waited \(waits.sorted()[20]) ms")
}

@Test func theLockIsNotTakenOutOfTurn() {
    let lock = TerminalLock()
    #expect(lock.try())
    #expect(!lock.try())
    lock.unlock()
    #expect(lock.try())
    lock.unlock()
}
