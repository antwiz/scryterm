import Foundation

/// What a clicked sprite says: one of its preset lines, with facts about
/// the session filled in.
///
/// Deliberately simple. A line names facts in braces -- `{command}`,
/// `{dir}` -- and is only eligible when every fact it names is known, so a
/// line about the branch never appears outside a repository. Nothing is
/// generated; a sheet's lines are the whole repertoire.
public enum SpriteSpeech {
    /// The facts a line may name.
    public enum Fact: String, CaseIterable, Sendable {
        /// The directory, `~`-abbreviated.
        case dir
        /// The git branch.
        case branch
        /// The command running now.
        case command
        /// The last command that finished, and its exit status.
        case last, exit
        /// How long the running command has run, as "3m 12s" -- or, for an
        /// agent, how long its turn has been where it is.
        case elapsed
        /// What the pane's programs report, or what finished.
        case status
        /// How far along reported work is, as "40%".
        case progress
        /// How many panes, and tabs, there are.
        case panes, tabs
        /// The terminal's title.
        case title
        /// The coding agent in the pane, by name: "Claude", "Codex".
        case agent
    }

    public typealias Facts = [Fact: String]

    /// Lines for a sprite that has none of its own. Plain, and about the
    /// session, which is the least a sprite can say.
    public static let fallback: [String: [String]] = [
        "idle": [
            "All quiet in {dir}.", "On {branch}, waiting for orders.", "Last ran {last}: exit {exit}.",
            "{agent} is ready when you are.",
        ],
        "working": [
            "{command} has been going for {elapsed}.", "Running {command}.", "{progress} done.",
            "Working for {elapsed}.", "{agent} has been at it for {elapsed}.",
        ],
        "waiting": ["Something needs you: {status}.", "{command} is waiting on you.", "{agent} is asking for you."],
        "done": ["{last} finished cleanly.", "Done: {status}.", "{agent} replied. Your move."],
        "failed": ["{last} failed with exit {exit}.", "That did not go well: exit {exit}."],
        "any": ["Watching {dir}.", "Nothing to report."],
    ]

    /// The line to say, or nil when nothing fits.
    ///
    /// The mood's own lines come first; `any` is for when none of them can
    /// be filled. `factual` keeps only lines that name a fact, for a sprite
    /// whose job is to report -- a tab's. `avoiding` is the line said last,
    /// skipped when there is another to choose. `pick` chooses an index
    /// below its argument, and exists for tests.
    public static func line(
        from says: [String: [String]], mood: SpriteMood, facts: Facts,
        factual: Bool = false, avoiding last: String? = nil,
        pick: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> String? {
        let repertoire = says.isEmpty ? fallback : says
        func candidates(_ topic: String) -> [String] {
            (repertoire[topic] ?? [])
                .filter { !factual || !names($0).isEmpty }
                .compactMap { fill($0, facts) }
        }
        var lines = candidates(mood.rawValue)
        if lines.isEmpty { lines = candidates("any") }
        if lines.count > 1, let last { lines.removeAll { $0 == last } }
        guard !lines.isEmpty else { return nil }
        return lines[min(max(0, pick(lines.count)), lines.count - 1)]
    }

    /// `line` with its facts filled in, or nil when one is unknown.
    public static func fill(_ line: String, _ facts: Facts) -> String? {
        var result = ""
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "{") {
            guard let close = rest[open...].firstIndex(of: "}") else { break }
            result += rest[..<open]
            let name = rest[rest.index(after: open)..<close]
            // An unknown name is text, so a line can still say "{braces}".
            if let fact = Fact(rawValue: String(name)) {
                guard let value = facts[fact], !value.isEmpty else { return nil }
                result += value
            } else {
                result += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    /// The facts a line names.
    public static func names(_ line: String) -> [Fact] {
        var found: [Fact] = []
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            if let fact = Fact(rawValue: String(rest[rest.index(after: open)..<close])) { found.append(fact) }
            rest = rest[rest.index(after: close)...]
        }
        return found
    }

    /// "42s", "3m 12s", "1h 5m": short, for a cloud.
    public static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total)s" }
        if total < 3600 { return "\(total / 60)m \(total % 60)s" }
        return "\(total / 3600)h \((total % 3600) / 60)m"
    }
}
