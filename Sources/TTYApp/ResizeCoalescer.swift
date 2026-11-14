import Foundation

/// Decides when a stream of resizes reaches the program.
///
/// Every resize that reaches a tty sends SIGWINCH, and a full-screen program
/// answers each one by clearing and redrawing everything -- often for a
/// width that changed again before its frame arrived. A drag produces one
/// per cell crossed. This holds a resize for 25ms and applies only the newest, with two exceptions. The first resize after a quiet spell applies
/// at once, so a split or a zoom costs nothing. And a resize arriving while
/// one is held pushes the deadline back, but never past `longest` from the
/// first, so a long drag still updates the program as it goes.
///
/// Plain values and caller-supplied times, so the policy is tested without
/// a timer; the view owns the timer and asks this what to do.
struct ResizeCoalescer<Value: Equatable> {
    /// How long a resize is held after the one before it.
    static var quiet: TimeInterval { 0.025 }
    /// The longest the program goes without hearing of a resize while a
    /// burst lasts.
    static var longest: TimeInterval { 0.1 }

    enum Decision: Equatable {
        /// Apply this now.
        case apply(Value)
        /// Hold it; ask ``due(at:)`` at this time.
        case hold(until: Date)
    }

    /// The newest resize held, if any.
    private(set) var pending: Value?
    private var deadline: Date?
    private var burstStart: Date?
    private var lastApplied = Date.distantPast

    mutating func request(_ value: Value, at now: Date) -> Decision {
        if pending == nil, now.timeIntervalSince(lastApplied) >= Self.quiet {
            lastApplied = now
            return .apply(value)
        }
        pending = value
        // A burst begins with the resize the program last heard, so it is
        // never more than `longest` behind the window.
        let start = burstStart ?? min(lastApplied, now)
        burstStart = start
        let until = min(now.addingTimeInterval(Self.quiet), start.addingTimeInterval(Self.longest))
        deadline = until
        return .hold(until: until)
    }

    /// The held resize, once its deadline has passed. Nil for a timer that a
    /// later request has already moved.
    mutating func due(at now: Date) -> Value? {
        guard let deadline, now >= deadline else { return nil }
        return take(at: now)
    }

    /// The held resize, now, whatever its deadline: for a change that must
    /// not wait, or the end of a drag.
    mutating func flush(at now: Date) -> Value? {
        take(at: now)
    }

    private mutating func take(at now: Date) -> Value? {
        defer {
            pending = nil
            deadline = nil
            burstStart = nil
        }
        guard pending != nil else { return nil }
        lastApplied = now
        return pending
    }
}
