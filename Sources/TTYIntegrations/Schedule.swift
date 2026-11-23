import Foundation

/// How long a polled source waits before asking again.
///
/// One table for every source, so no source grows a timer of its own and
/// the battery rule is written once: nothing polls a section nobody can
/// see, and a settled answer is asked for rarely.
public struct PollSchedule: Sendable, Equatable {
    /// While the section is open and something is still running.
    public var running: TimeInterval
    /// While the section is open and everything has settled.
    public var settled: TimeInterval
    /// While the section is closed but something is running, so its end
    /// can still be told; nil stops a closed section entirely.
    public var hidden: TimeInterval?
    /// The first retry after an error, doubled per failure up to `ceiling`.
    public var backoff: TimeInterval
    public var ceiling: TimeInterval

    public init(
        running: TimeInterval, settled: TimeInterval = 60, hidden: TimeInterval? = nil,
        backoff: TimeInterval = 5, ceiling: TimeInterval = 300
    ) {
        self.running = running
        self.settled = settled
        self.hidden = hidden
        self.backoff = backoff
        self.ceiling = ceiling
    }

    public static let ci = PollSchedule(running: 5, settled: 60, hidden: 30)

    /// The wait before the next poll, or nil to stop until something
    /// starts it again.
    ///
    /// - Parameters:
    ///   - busy: something the source watches is still running.
    ///   - visible: its section is open on screen.
    ///   - failures: errors in a row since the last success.
    ///   - notBefore: a server's `Retry-After` or rate-limit reset.
    ///   - jitter: from 0 to 1, spreading retries so windows do not poll in step.
    public func delay(
        busy: Bool, visible: Bool, failures: Int = 0, now: Date = Date(), notBefore: Date? = nil,
        jitter: Double = 0.5
    ) -> TimeInterval? {
        var wait: TimeInterval
        if failures > 0 {
            let doubled = backoff * pow(2, Double(min(failures - 1, 16)))
            wait = min(ceiling, doubled) * (0.8 + 0.4 * jitter)
        } else if visible {
            wait = busy ? running : settled
        } else if busy, let hidden {
            wait = hidden
        } else {
            return nil
        }
        if let notBefore { wait = max(wait, notBefore.timeIntervalSince(now)) }
        return max(0, wait)
    }
}

/// When a server says to come back: `Retry-After` in seconds or as a date,
/// or a rate-limit reset in epoch seconds once the budget is spent.
public func retryAfter(_ response: HTTPResponse, now: Date = Date()) -> Date? {
    if let value = response[header: "retry-after"] {
        if let seconds = TimeInterval(value) { return now.addingTimeInterval(seconds) }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = format.date(from: value) { return date }
    }
    if let remaining = response[header: "x-ratelimit-remaining"].flatMap(Int.init), remaining <= 0,
        let reset = response[header: "x-ratelimit-reset"].flatMap(TimeInterval.init)
    {
        return Date(timeIntervalSince1970: reset)
    }
    return nil
}
