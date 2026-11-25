import Foundation

/// Waits between polls. Tests give the poller one that records what it was
/// asked to wait and returns at once, so no test sleeps.
public protocol Sleeper: Sendable {
    func sleep(for seconds: TimeInterval) async throws
}

public struct TaskSleeper: Sleeper {
    public init() {}
    public func sleep(for seconds: TimeInterval) async throws {
        try await Task.sleep(for: .milliseconds(Int((seconds * 1000).rounded())))
    }
}

/// Runs a source's fetch on its `PollSchedule`: at once when its section
/// opens or something local says the answer moved (a push), then as the
/// schedule says, and not at all while nothing needs it.
public actor Poller {
    /// What one fetch found.
    public struct Outcome: Sendable, Equatable {
        /// Something it watches is still running.
        public var busy: Bool
        public var failed: Bool
        /// A server's "not before": `Retry-After`, a rate-limit reset.
        public var notBefore: Date?

        public init(busy: Bool, failed: Bool = false, notBefore: Date? = nil) {
            self.busy = busy
            self.failed = failed
            self.notBefore = notBefore
        }
    }

    /// One fetch. Nil means its owner has gone, which ends the loop: a
    /// loop sleeping in an actor holds the actor alive, so without this a
    /// source whose view closed would poll for the rest of the process.
    public typealias Fetch = @Sendable () async -> Outcome?

    private let schedule: PollSchedule
    private let sleeper: Sleeper
    private let fetch: Fetch
    private var visible = false
    private var busy = false
    private var failures = 0
    private var notBefore: Date?
    private var task: Task<Void, Never>?

    public init(schedule: PollSchedule, sleeper: Sleeper = TaskSleeper(), fetch: @escaping Fetch) {
        self.schedule = schedule
        self.sleeper = sleeper
        self.fetch = fetch
    }

    /// Whether the section is open. Opening fetches now; closing lets the
    /// schedule decide whether anything runs at all.
    public func setVisible(_ visible: Bool) {
        guard visible != self.visible else { return }
        self.visible = visible
        restart(fetchNow: visible)
    }

    /// Something local says the answer moved: fetch now, if anything is
    /// watching.
    public func poke() {
        guard visible || schedule.hidden != nil else { return }
        restart(fetchNow: true)
    }

    public func stop() {
        visible = false
        task?.cancel()
        task = nil
    }

    /// Whether a loop is running, for tests and for "nothing runs while
    /// closed".
    public var isRunning: Bool { task != nil }

    private func restart(fetchNow: Bool) {
        task?.cancel()
        task = Task { [weak self] in await self?.loop(fetchNow: fetchNow) }
    }

    private func loop(fetchNow: Bool) async {
        var fetchNext = fetchNow
        while !Task.isCancelled {
            if fetchNext {
                guard let outcome = await fetch() else {
                    task = nil
                    return
                }
                guard !Task.isCancelled else { return }
                busy = outcome.busy
                failures = outcome.failed ? failures + 1 : 0
                notBefore = outcome.notBefore
            }
            guard
                let wait = schedule.delay(
                    busy: busy, visible: visible, failures: failures, notBefore: notBefore,
                    jitter: Double.random(in: 0...1))
            else {
                task = nil
                return
            }
            do { try await sleeper.sleep(for: wait) } catch { return }
            fetchNext = true
        }
    }
}
