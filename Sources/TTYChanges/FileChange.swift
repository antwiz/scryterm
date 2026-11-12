import Foundation

/// One run of changed lines, as a unified diff's `@@` header gives it.
/// A count of zero is an insertion or a deletion with nothing on the other
/// side; the start is then the line the change sits after.
public struct Hunk: Equatable, Sendable {
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int

    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
    }

    public enum Kind: Sendable { case added, removed, modified }

    /// What the hunk did, which is what it is painted as: lines that only
    /// arrived, lines that only went, or lines that were rewritten.
    public var kind: Kind {
        if oldCount == 0 { return .added }
        if newCount == 0 { return .removed }
        return .modified
    }
}

/// A file that differs from the last commit.
public struct FileChange: Equatable, Sendable {
    public enum Status: Sendable { case modified, added, deleted, untracked }

    /// Relative to the repository's root, with `/` separators.
    public var path: String
    public var status: Status
    public var isBinary: Bool
    public var hunks: [Hunk]
    public var added: Int
    public var removed: Int
    /// The file's length now, in lines, which is what a hunk's position is
    /// a fraction of. Nil for a deleted or binary file, or one too big to
    /// count.
    public var lineCount: Int?

    public init(
        path: String, status: Status, isBinary: Bool = false, hunks: [Hunk] = [],
        added: Int = 0, removed: Int = 0, lineCount: Int? = nil
    ) {
        self.path = path
        self.status = status
        self.isBinary = isBinary
        self.hunks = hunks
        self.added = added
        self.removed = removed
        self.lineCount = lineCount
    }

    /// How much the file changed, for sizing it against the others. A
    /// binary file or an empty new one still changed, so it is never zero.
    public var weight: Int { max(1, added + removed) }

    /// Whether the file is new to the repository, committed or not.
    public var isNew: Bool { status == .added || status == .untracked }

    public var name: String { (path as NSString).lastPathComponent }

    /// The folder it sits in, relative to the root; empty at the root.
    public var directory: String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent == "." ? "" : parent
    }

    /// How much of the file the change has touched, from 0 to 1: the lines
    /// that arrived or were rewritten, and the ones that only went, out of
    /// the file plus those. A new, deleted or binary file is all change.
    public var coverage: Double {
        if isNew || status == .deleted || isBinary { return 1 }
        let gone = hunks.reduce(0) { $0 + ($1.newCount == 0 ? $1.oldCount : 0) }
        let touched = hunks.reduce(0) { $0 + $1.newCount } + gone
        let total = (lineCount ?? 0) + gone
        guard total > 0 else { return touched > 0 ? 1 : 0 }
        return min(1, Double(touched) / Double(total))
    }

    /// The share of the change that removed lines: 0 for a file that only
    /// grew, 1 for one that only shrank.
    public var removedFraction: Double {
        let total = added + removed
        return total == 0 ? (status == .deleted ? 1 : 0) : Double(removed) / Double(total)
    }
}

extension Array where Element == FileChange {
    public var added: Int { reduce(0) { $0 + $1.added } }
    public var removed: Int { reduce(0) { $0 + $1.removed } }
}
