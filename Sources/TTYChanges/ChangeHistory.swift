import Foundation

/// A repository's changes over the time they have been watched: what
/// differs now, which files changed last, and how much changed when.
///
/// Snapshots say only what differs from the last commit. Comparing each
/// with the one before is what turns them into a story: the file an agent
/// is in right now, the one it keeps returning to, the bursts of writing
/// between stretches of reading.
public struct ChangeHistory: Sendable, Equatable {
    public struct Burst: Sendable, Equatable {
        public var at: Date
        /// Lines that came or went since the snapshot before.
        public var lines: Int
        public var paths: [String]
    }

    public private(set) var files: [FileChange] = []
    public private(set) var changedAt: [String: Date] = [:]
    /// How many snapshots found each file changed again: a file rewritten
    /// eight times is a file someone is struggling with.
    public private(set) var edits: [String: Int] = [:]
    public private(set) var bursts: [Burst] = []
    /// Each changed file's coverage before its latest change, which is
    /// where its fill grows from.
    public private(set) var coverageBefore: [String: Double] = [:]
    public private(set) var hasBaseline = false
    /// How far back bursts are kept.
    public var span: TimeInterval = 30 * 60

    public init() {}

    /// Takes a new snapshot, and answers which files it found changed.
    ///
    /// The first snapshot is the baseline and counts as settled, not
    /// changed, for the same reason a cell first seen does not glow:
    /// opening the panel on a busy branch is not twenty files changing at
    /// once. A file that stops differing -- committed, or put back -- just
    /// leaves; a commit is not a burst of work.
    @discardableResult
    public mutating func update(_ snapshot: [FileChange], at now: Date) -> [String] {
        defer { bursts.removeAll { now.timeIntervalSince($0.at) > span } }
        let previous = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        files = snapshot
        let present = Set(snapshot.map(\.path))
        changedAt = changedAt.filter { present.contains($0.key) }
        edits = edits.filter { present.contains($0.key) }
        coverageBefore = coverageBefore.filter { present.contains($0.key) }
        guard hasBaseline else {
            hasBaseline = true
            return []
        }
        var changed: [String] = []
        var lines = 0
        for file in snapshot {
            let before = previous[file.path]
            guard before != file else { continue }
            changed.append(file.path)
            changedAt[file.path] = now
            edits[file.path, default: 0] += 1
            coverageBefore[file.path] = before?.coverage ?? 0
            // An edit that swapped a line for another moves no count, and
            // still happened.
            lines += max(1, abs(file.added - (before?.added ?? 0)) + abs(file.removed - (before?.removed ?? 0)))
        }
        if !changed.isEmpty { bursts.append(Burst(at: now, lines: lines, paths: changed)) }
        return changed
    }

    /// The files, the most recently changed first and the rest by how much
    /// they changed: the top of the list is where the work is.
    public var ordered: [FileChange] {
        files.sorted { a, b in
            let ta = changedAt[a.path]
            let tb = changedAt[b.path]
            if ta != tb {
                guard let ta else { return false }
                guard let tb else { return true }
                return ta > tb
            }
            if a.weight != b.weight { return a.weight > b.weight }
            return a.path < b.path
        }
    }

    /// 1 for a file changed just now, falling to 0 over `fade` seconds.
    public func recency(of path: String, at now: Date, fade: TimeInterval = 12) -> Double {
        guard let at = changedAt[path] else { return 0 }
        let age = now.timeIntervalSince(at)
        return age >= fade ? 0 : max(0, 1 - age / fade)
    }

    /// How much of a file its change covers, as drawn at `now`: its
    /// coverage, except just after a change, when it grows there from what
    /// it was over `duration` seconds, fast and then settling. A file
    /// watched since the baseline and unchanged is simply its coverage.
    public func fill(of file: FileChange, at now: Date, duration: TimeInterval = 1) -> Double {
        let target = file.coverage
        guard let at = changedAt[file.path], let from = coverageBefore[file.path] else { return target }
        let t = now.timeIntervalSince(at) / duration
        guard t < 1 else { return target }
        let eased = 1 - pow(1 - max(0, t), 3)
        return from + (target - from) * eased
    }

    /// How far through its fill animation a file is, from 0 to 1, or nil
    /// when it is not animating.
    public func filling(_ path: String, at now: Date, duration: TimeInterval = 1) -> Double? {
        guard let at = changedAt[path] else { return nil }
        let t = now.timeIntervalSince(at) / duration
        return t >= 0 && t < 1 ? t : nil
    }

    /// When the newest glow goes out, so a view animates only until then.
    public func glowEnds(fade: TimeInterval = 12) -> Date? {
        changedAt.values.max().map { $0.addingTimeInterval(fade) }
    }

    /// Lines changed per slice of the last `span` seconds, oldest first.
    public func activity(slices: Int, span: TimeInterval, at now: Date) -> [Int] {
        guard slices > 0, span > 0 else { return [] }
        var counts = Array(repeating: 0, count: slices)
        let width = span / Double(slices)
        for burst in bursts {
            let age = now.timeIntervalSince(burst.at)
            guard age >= 0, age < span else { continue }
            counts[slices - 1 - Int(age / width)] += burst.lines
        }
        return counts
    }
}
