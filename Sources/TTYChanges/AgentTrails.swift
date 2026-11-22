import Foundation

/// Which agent wrote which file in a repository, as far as can be told,
/// and where each agent wrote last.
///
/// Git says what changed and when; it never says who. A change is put down
/// to an agent only when exactly one was working in the repository as it
/// landed. With two at once, or none, it is nobody's: a guess drawn in an
/// agent's colour would send the user to the wrong tab.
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
    /// How long a write is kept. Longer than any glow drawn from it.
    public var span: TimeInterval = 60

    public init() {}

    /// Records the paths one snapshot found changed, by `agent` if it is
    /// known. A snapshot names its paths in git's order, so which of them
    /// counts as "last" is arbitrary but stable.
    public mutating func record(_ paths: [String], by agent: Int?, at now: Date) {
        writes = writes.filter { now.timeIntervalSince($0.value.at) < span }
        for path in paths { writes[path] = Write(agent: agent, at: now) }
        if let agent, let last = paths.last { latest[agent] = last }
    }

    /// The agent a path was last written by, if one could be told.
    public func agent(of path: String) -> Int? { writes[path]?.agent }

    /// Forgets where agents that have gone were.
    public mutating func keep(agents live: Set<Int>) {
        latest = latest.filter { live.contains($0.key) }
    }

    /// The one agent a change landing now belongs to, given the agents
    /// working in its repository: the only one, or nobody.
    public static func author(among working: [Int]) -> Int? {
        let distinct = Set(working)
        return distinct.count == 1 ? distinct.first : nil
    }
}
