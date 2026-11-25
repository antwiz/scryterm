import Foundation
import Testing

@testable import TTYIntegrations

struct ScheduleTests {
    let schedule = PollSchedule(running: 5, settled: 60, hidden: 30)

    @Test func anOpenSectionPollsOftenWhileSomethingRunsAndRarelyOnceSettled() {
        #expect(schedule.delay(busy: true, visible: true) == 5)
        #expect(schedule.delay(busy: false, visible: true) == 60)
    }

    @Test func aClosedSectionStopsUnlessSomethingRunsThatItShouldReport() {
        #expect(schedule.delay(busy: false, visible: false) == nil)
        #expect(schedule.delay(busy: true, visible: false) == 30)
        let silent = PollSchedule(running: 5)
        #expect(silent.delay(busy: true, visible: false) == nil)
    }

    @Test func errorsBackOffDoublingToACeiling() {
        let waits = (1...10).map { schedule.delay(busy: true, visible: true, failures: $0, jitter: 0.5)! }
        #expect(waits.prefix(3) == [5, 10, 20])
        #expect(waits.last == 300)
    }

    @Test func aServersRetryAfterWins() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(schedule.delay(busy: true, visible: true, now: now, notBefore: now.addingTimeInterval(90)) == 90)
    }

    @Test func retryAfterIsReadFromSecondsOrAnExhaustedRateLimit() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(
            retryAfter(HTTPResponse(status: 429, headers: ["Retry-After": "12"]), now: now)?.timeIntervalSince1970
                == 1012)
        let spent = HTTPResponse(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "5000"])
        #expect(retryAfter(spent, now: now)?.timeIntervalSince1970 == 5000)
        let fine = HTTPResponse(status: 200, headers: ["X-RateLimit-Remaining": "4000", "X-RateLimit-Reset": "5000"])
        #expect(retryAfter(fine, now: now) == nil)
    }
}

struct RecencyTests {
    @Test func theFirstSnapshotIsSettledAndLaterChangesGlowThenFade() {
        var recency = Recency<String, String>()
        let start = Date(timeIntervalSince1970: 0)
        #expect(recency.update(["build": "running", "test": "queued"], at: start).isEmpty)
        #expect(recency.glow(of: "build", at: start) == 0)

        let later = start.addingTimeInterval(10)
        #expect(
            recency.update(["build": "passed", "test": "queued", "lint": "running"], at: later).sorted() == [
                "build", "lint",
            ])
        #expect(recency.glow(of: "build", at: later) == 1)
        #expect(recency.glow(of: "test", at: later) == 0)
        #expect(recency.glow(of: "build", at: later.addingTimeInterval(6)) == 0.5)
        #expect(recency.glowEnds() == later.addingTimeInterval(12))
    }
}

struct CredentialsTests {
    @Test func aTokenIsAskedForTheExactHostAndOnlyOnce() async {
        let asked = Asked()
        let credentials = Credentials { kind, host in
            asked.add("\(kind.rawValue):\(host)")
            return host == "github.com" ? "secret" : nil
        }
        #expect(await credentials.token(.github, host: "GitHub.com") == "secret")
        #expect(await credentials.token(.github, host: "github.com") == "secret")
        // A remote naming another host gets no token, github.com's least of all.
        #expect(await credentials.token(.github, host: "evil.example") == nil)
        #expect(asked.all == ["github:github.com", "github:evil.example"])
    }

    @Test func aRefusedTokenIsAskedForAgain() async {
        let asked = Asked()
        let credentials = Credentials { _, host in
            asked.add(host)
            return "t"
        }
        _ = await credentials.token(.gitlab, host: "gitlab.com")
        await credentials.forget(.gitlab, host: "gitlab.com")
        _ = await credentials.token(.gitlab, host: "gitlab.com")
        #expect(asked.all.count == 2)
    }
}

struct PollerTests {
    @Test func itFetchesWhenOpenedThenWaitsAsTheScheduleSays() async throws {
        let sleeper = RecordingSleeper(stopAfter: 3)
        let fetches = Counter()
        let poller = Poller(schedule: PollSchedule(running: 5, settled: 60), sleeper: sleeper) {
            fetches.increment()
            return Poller.Outcome(busy: fetches.value < 3)
        }
        await poller.setVisible(true)
        try await sleeper.finished()
        // Busy twice, then settled: two short waits and a long one.
        #expect(sleeper.waits == [5, 5, 60])
        #expect(fetches.value == 3)
    }

    @Test func aSourceWhoseOwnerHasGoneStopsPolling() async throws {
        let sleeper = RecordingSleeper(stopAfter: 10)
        let poller = Poller(schedule: PollSchedule(running: 5), sleeper: sleeper) { nil }
        await poller.setVisible(true)
        for _ in 0..<50 where await poller.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await poller.isRunning == false)
        #expect(sleeper.waits.isEmpty, "it never went back to sleep")
    }

    @Test func aClosedQuietSourceStopsRunning() async throws {
        let sleeper = RecordingSleeper(stopAfter: 10)
        let poller = Poller(schedule: PollSchedule(running: 5), sleeper: sleeper) { Poller.Outcome(busy: false) }
        await poller.setVisible(true)
        await poller.setVisible(false)
        for _ in 0..<50 where await poller.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await poller.isRunning == false)
    }
}

// MARK: - Helpers

final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ item: String) { lock.withLock { items.append(item) } }
    var all: [String] { lock.withLock { items } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

/// Records each wait and returns at once; after `stopAfter` waits it
/// throws, which ends the poller's loop.
final class RecordingSleeper: Sleeper, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TimeInterval] = []
    private let stopAfter: Int

    init(stopAfter: Int) { self.stopAfter = stopAfter }

    var waits: [TimeInterval] { lock.withLock { recorded } }

    func sleep(for seconds: TimeInterval) async throws {
        let count = lock.withLock {
            recorded.append(seconds)
            return recorded.count
        }
        if count >= stopAfter { throw CancellationError() }
        await Task.yield()
    }

    func finished() async throws {
        for _ in 0..<200 where waits.count < stopAfter { try await Task.sleep(for: .milliseconds(5)) }
    }
}
