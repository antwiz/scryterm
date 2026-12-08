import Foundation

/// A commit as the History section draws it.
public struct Commit: Equatable, Sendable {
    public enum Ref: Equatable, Sendable {
        /// The branch checked out here.
        case head(String)
        /// HEAD detached at this commit.
        case detached
        case branch(String)
        case remote(String)
        case tag(String)
    }

    public var hash: String
    public var parents: [String]
    /// The author's name, as written in the commit: untrusted.
    public var author: String
    public var date: Date
    /// The subject line: untrusted.
    public var subject: String
    public var refs: [Ref]
    /// The coding agent a `Co-authored-by` trailer names, when it is one
    /// Scry knows. A commit an agent made carries its trailer whoever ran
    /// it, so this needs nothing from the agent at all.
    public var agent: String?
    public var files: Int
    public var added: Int
    public var removed: Int

    public init(
        hash: String, parents: [String] = [], author: String = "", date: Date = .distantPast, subject: String = "",
        refs: [Ref] = [], agent: String? = nil, files: Int = 0, added: Int = 0, removed: Int = 0
    ) {
        self.hash = hash
        self.parents = parents
        self.author = author
        self.date = date
        self.subject = subject
        self.refs = refs
        self.agent = agent
        self.files = files
        self.added = added
        self.removed = removed
    }

    public var shortHash: String { String(hash.prefix(7)) }
    public var isMerge: Bool { parents.count > 1 }
}

/// `git log`, asked for in a shape that parses without guessing, and read
/// back into commits.
public enum CommitLog {
    /// Fields split by unit separators and commits by record separators,
    /// which no subject or name can contain: git strips control characters
    /// from both. The trailers come last, joined by group separators.
    public static let format =
        "%x1e%H%x1f%P%x1f%an%x1f%at%x1f%s%x1f%D%x1f%(trailers:key=Co-authored-by,valueonly=true,separator=%x1d)"

    /// The arguments for the newest `limit` commits of HEAD and the local
    /// branches, newest first, with each commit's size.
    public static func arguments(limit: Int) -> [String] {
        [
            "log", "--date-order", "-n", String(limit), "--format=" + format, "--shortstat", "--no-color",
            "--no-ext-diff", "--no-textconv", "HEAD", "--branches", "--",
        ]
    }

    public static func parse(_ text: String) -> [Commit] {
        var commits: [Commit] = []
        for record in text.split(separator: "\u{1e}", omittingEmptySubsequences: true) {
            // The shortstat follows the format's line, after a blank one.
            let lines = record.split(separator: "\n", omittingEmptySubsequences: true)
            guard let header = lines.first else { continue }
            let fields = header.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 6, fields[0].count >= 7, fields[0].allSatisfy(\.isHexDigit) else { continue }
            var commit = Commit(
                hash: fields[0],
                parents: fields[1].split(separator: " ").map(String.init),
                author: fields[2],
                date: Date(timeIntervalSince1970: TimeInterval(fields[3]) ?? 0),
                subject: fields[4],
                refs: refs(fields[5]),
                agent: fields.count > 6 ? agent(in: fields[6]) : nil)
            for line in lines.dropFirst() where line.contains("changed") {
                (commit.files, commit.added, commit.removed) = shortstat(String(line))
            }
            commits.append(commit)
        }
        return commits
    }

    /// `HEAD -> main, origin/main, tag: v1.0`.
    static func refs(_ field: String) -> [Commit.Ref] {
        field.split(separator: ",").compactMap { part in
            let name = part.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return nil }
            if name == "HEAD" { return .detached }
            if name.hasPrefix("HEAD -> ") { return .head(String(name.dropFirst(8))) }
            if name.hasPrefix("tag: ") { return .tag(String(name.dropFirst(5))) }
            if name.hasSuffix("/HEAD") { return nil }
            // A remote branch has the remote's name before a slash; a local
            // branch may have slashes too, but git lists remotes after the
            // locals and only remotes are named for a configured remote --
            // which this cannot know, so a slash in the first segment that
            // matches a common remote name is the tell.
            if let slash = name.firstIndex(of: "/"), ["origin", "upstream", "fork"].contains(String(name[..<slash])) {
                return .remote(name)
            }
            return .branch(name)
        }
    }

    /// " 3 files changed, 10 insertions(+), 2 deletions(-)", in any of the
    /// forms git leaves parts out of.
    static func shortstat(_ line: String) -> (Int, Int, Int) {
        var files = 0
        var added = 0
        var removed = 0
        for part in line.split(separator: ",") {
            let words = part.split(separator: " ")
            guard let number = words.first.flatMap({ Int($0) }) else { continue }
            if part.contains("file") {
                files = number
            } else if part.contains("insertion") {
                added = number
            } else if part.contains("deletion") {
                removed = number
            }
        }
        return (files, added, removed)
    }

    /// Agents known by the name their commits' trailers give. Anything else
    /// a trailer names is a person, and stays unnamed here.
    static let agents: [(match: String, name: String)] = [
        ("claude", "Claude"), ("codex", "Codex"), ("gemini", "Gemini"), ("copilot", "Copilot"),
        ("cursor", "Cursor"), ("aider", "Aider"), ("devin", "Devin"), ("amp", "Amp"), ("opencode", "OpenCode"),
    ]

    static func agent(in trailers: String) -> String? {
        for trailer in trailers.split(separator: "\u{1d}") {
            // "Claude Opus 5.5 <noreply@anthropic.com>": the name, not the address.
            let name = trailer.split(separator: "<").first.map { $0.lowercased() } ?? ""
            let words = name.split(whereSeparator: { !$0.isLetter }).map(String.init)
            if let known = agents.first(where: { words.contains($0.match) }) { return known.name }
        }
        return nil
    }

    /// Which lines of a file each commit last touched, from
    /// `git blame --incremental`: the lines a commit introduced that are
    /// still there, in the file as it is now.
    public static func blamedLines(_ text: String, commit: String) -> [Int] {
        var lines: [Int] = []
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard words.count == 4, words[0].count == 40, words[0].allSatisfy(\.isHexDigit),
                let start = Int(words[2]), let count = Int(words[3])
            else { continue }
            if words[0] == commit { lines.append(contentsOf: start..<(start + count)) }
        }
        return lines.sorted()
    }
}

/// Lanes for a commit graph: where each commit sits and which lines pass,
/// arrive and leave at its row. Pure, so the drawing only paints.
public enum CommitGraph {
    public struct Row: Equatable, Sendable {
        /// The commit's lane.
        public var lane: Int
        /// Lanes with a line from the row above that continues past this
        /// commit unchanged.
        public var through: [Int]
        /// Lanes whose line from above ends at this commit: its children.
        public var arriving: [Int]
        /// Lanes a line leaves this commit by, towards its parents.
        public var leaving: [Int]
        /// How many lanes the row needs.
        public var width: Int
    }

    public static func rows(_ commits: [Commit]) -> [Row] {
        // Each lane holds the commit its line is heading for.
        var lanes: [String?] = []
        var rows: [Row] = []
        for commit in commits {
            let arriving = lanes.indices.filter { lanes[$0] == commit.hash }
            let lane: Int
            if let first = arriving.first {
                lane = first
            } else if let free = lanes.firstIndex(where: { $0 == nil }) {
                lane = free
            } else {
                lane = lanes.count
                lanes.append(nil)
            }
            for index in arriving { lanes[index] = nil }
            let through = lanes.indices.filter { lanes[$0] != nil }

            var leaving: [Int] = []
            for (number, parent) in commit.parents.enumerated() {
                if number == 0 {
                    // The first parent carries on in the commit's own lane,
                    // even when another line heads there too: the two meet
                    // at the parent, which is where they truly join.
                    lanes[lane] = parent
                    leaving.append(lane)
                } else if let existing = lanes.firstIndex(where: { $0 == parent }) {
                    leaving.append(existing)
                } else if let free = lanes.firstIndex(where: { $0 == nil }) {
                    lanes[free] = parent
                    leaving.append(free)
                } else {
                    lanes.append(parent)
                    leaving.append(lanes.count - 1)
                }
            }
            while let last = lanes.last, last == nil { lanes.removeLast() }
            let width = ([lane] + through + arriving + leaving).max().map { $0 + 1 } ?? 1
            rows.append(Row(lane: lane, through: through, arriving: arriving, leaving: leaving, width: width))
        }
        return rows
    }
}
