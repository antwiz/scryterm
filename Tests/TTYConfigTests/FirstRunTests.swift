import Foundation
import Testing

@testable import TTYConfig

private func firstRun() -> FirstRun {
    FirstRun(
        marker: FileManager.default.temporaryDirectory
            .appendingPathComponent("first-run-\(UUID().uuidString)/scry/welcomed"))
}

private func cleanUp(_ run: FirstRun) {
    try? FileManager.default.removeItem(at: run.marker.deletingLastPathComponent().deletingLastPathComponent())
}

@Test func aFirstRunIsClaimedOnce() {
    let run = firstRun()
    defer { cleanUp(run) }
    #expect(run.claim(hasConfig: false, hasSession: false))
    #expect(!run.claim(hasConfig: false, hasSession: false), "quitting half way through is an answer too")
}

@Test(arguments: [(true, false), (false, true), (true, true)])
func someoneWhoHasUsedTheAppIsNotNew(hasConfig: Bool, hasSession: Bool) {
    let run = firstRun()
    defer { cleanUp(run) }
    #expect(!run.claim(hasConfig: hasConfig, hasSession: hasSession))
    // Closing every window forgets the session, which does not make them new.
    #expect(!run.claim(hasConfig: false, hasSession: false))
}

@Test func nothingIsReadOnceTheMarkerIsThere() {
    let run = firstRun()
    defer { cleanUp(run) }
    _ = run.claim(hasConfig: false, hasSession: false)
    var asked = 0
    func ask() -> Bool {
        asked += 1
        return false
    }
    _ = run.claim(hasConfig: ask(), hasSession: ask())
    #expect(asked == 0)
}
