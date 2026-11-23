import Foundation

/// When each item of a snapshot last changed, so a view can light what
/// just moved: a job that finished, a port that opened, a container that
/// restarted.
///
/// The first snapshot is settled, not changed, for the reason a cell seen
/// for the first time does not glow: opening the panel on a running build
/// is not every job changing at once.
public struct Recency<Key: Hashable & Sendable, Value: Equatable & Sendable>: Sendable {
    public private(set) var values: [Key: Value] = [:]
    public private(set) var changedAt: [Key: Date] = [:]
    public private(set) var hasBaseline = false

    public init() {}

    /// Takes a new snapshot and answers which keys it found changed. A key
    /// that went away is forgotten; one that appeared counts as changed
    /// once there is a baseline.
    @discardableResult
    public mutating func update(_ snapshot: [Key: Value], at now: Date) -> [Key] {
        defer {
            values = snapshot
            hasBaseline = true
        }
        changedAt = changedAt.filter { snapshot[$0.key] != nil }
        guard hasBaseline else { return [] }
        var changed: [Key] = []
        for (key, value) in snapshot where values[key] != value {
            changed.append(key)
            changedAt[key] = now
        }
        return changed
    }

    /// 1 for a change just now, falling to 0 over `fade` seconds.
    public func glow(of key: Key, at now: Date, fade: TimeInterval = 12) -> Double {
        guard let at = changedAt[key] else { return 0 }
        let age = now.timeIntervalSince(at)
        return age >= fade ? 0 : max(0, 1 - age / fade)
    }

    /// When the last glow goes out, so a view animates only until then.
    public func glowEnds(fade: TimeInterval = 12) -> Date? {
        changedAt.values.max().map { $0.addingTimeInterval(fade) }
    }
}

/// Why a source has nothing new to show. Each is one quiet line in its
/// section, never a dialog, and the last good snapshot stays, greyed.
public enum SourceProblem: Equatable, Sendable {
    /// Signed out, or no login for this host: says which command signs in.
    case unauthenticated(hint: String)
    case notFound
    case rateLimited(until: Date)
    case unreachable
    case malformed
}
