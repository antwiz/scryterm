import Foundation

/// Which agent wrote which file in a checkout, as far as can be told,
/// where each agent wrote last, and which files more than one has changed.
///
/// Git says what changed and when; it never says who. A change is put down
/// to an agent when the agent reported writing it, or else when exactly one
/// was working in the checkout as it landed. With two at once and no
/// report, or none, it is nobody's: a guess drawn in an agent's colour
/// would send the user to the wrong tab.
public struct AgentTrails: Sendable, Equatable {
    public struct Write: Sendable, Equatable {
        /// The agent, or nil when it could not be told.
        public var agent: Int?
        public var at: Date
    }

    /// The last write to each path, for as long as it might still glow.
    public private(set) var writes: [String: Write] = [:]
    /// Where each agent wrote last: where it is, for as long as it stays.
    public private(set) var latest: [Int: String] = [:]
    /// The agents known to have changed each file since it was last
    /// committed, in the order they first did. Kept past a write's glow:
    /// two agents' work stays tangled in a file until one commits it.
    public private(set) var authors: [String: [Int]] = [:]
    /// Writes agents reported themselves, which outrank inference for the
    /// snapshot that finds them.
    private var reported: [String: Write] = [:]
    /// How long a write is kept. Longer than any glow drawn from it.
    public var span: TimeInterval = 60
    /// How far behind a report the snapshot of its write can run.
    public var reportSpan: TimeInterval = 3

    public init() {}

    /// Records the paths one snapshot found changed, by `agent` if it is
    /// known. A snapshot names its paths in git's order, so which of them
    /// counts as "last" is arbitrary but stable.
    public mutating func record(_ paths: [String], by agent: Int?, at now: Date) {
        expire(at: now)
        for path in paths { note(path, by: reported[path]?.agent ?? agent, at: now) }
    }

    /// Records a write its agent reported.
    public mutating func report(_ path: String, by agent: Int, at now: Date) {
        expire(at: now)
        reported[path] = Write(agent: agent, at: now)
        note(path, by: agent, at: now)
    }

    private mutating func expire(at now: Date) {
        writes = writes.filter { now.timeIntervalSince($0.value.at) < span }
        reported = reported.filter { now.timeIntervalSince($0.value.at) < reportSpan }
    }

    private mutating func note(_ path: String, by agent: Int?, at now: Date) {
        writes[path] = Write(agent: agent, at: now)
        guard let agent else { return }
        latest[agent] = path
        if authors[path]?.contains(agent) != true { authors[path, default: []].append(agent) }
    }

    /// The agent a path was last written by, if one could be told.
    public func agent(of path: String) -> Int? { writes[path]?.agent }

    /// The files more than one agent has changed and nobody has committed.
    public var contested: [String: [Int]] { authors.filter { $0.value.count > 1 } }

    /// The contested files one agent is party to, by name.
    public func contested(by agent: Int) -> [String] {
        contested.filter { $0.value.contains(agent) }.map(\.key).sorted()
    }

    /// Forgets who changed the files that no longer differ from the last
    /// commit: committed, or put back. `among` limits it to the files that
    /// were asked about; nil means `uncommitted` is every one there is.
    public mutating func settle(uncommitted: Set<String>, among: Set<String>? = nil) {
        authors = authors.filter { uncommitted.contains($0.key) || among?.contains($0.key) == false }
    }

    /// Forgets agents that have gone.
    public mutating func keep(agents live: Set<Int>) {
        latest = latest.filter { live.contains($0.key) }
        authors = authors.compactMapValues { agents in
            let left = agents.filter(live.contains)
            return left.isEmpty ? nil : left
        }
    }

    /// The one agent a change landing now belongs to, given the agents
    /// working in its checkout: the only one, or nobody.
    public static func author(among working: [Int]) -> Int? {
        let distinct = Set(working)
        return distinct.count == 1 ? distinct.first : nil
    }
}
