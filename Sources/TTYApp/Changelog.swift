import Foundation

/// What is new in this version, read from `CHANGELOG.md`.
///
/// The app reads the same file the repository keeps, copied into the
/// bundle's Resources, so a release updates one file and the sidebar's card
/// follows. Only the newest section is read: it is what is new.
public struct Changelog: Equatable, Sendable {
    /// A piece of the section: a paragraph, a subheading such as "Fixed", or
    /// a bullet at a depth (0 for a top-level one).
    public enum Block: Equatable, Sendable {
        case paragraph([Span])
        case heading(String)
        case item([Span], depth: Int)
    }

    /// A run of text and how it is set.
    public struct Span: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case plain, strong, code }
        public var text: String
        public var kind: Kind

        public init(_ text: String, _ kind: Kind = .plain) {
            self.text = text
            self.kind = kind
        }
    }

    /// "0.1.0", from the section's heading.
    public var version: String
    /// What follows the version in the heading: "unreleased", a date.
    public var note: String?
    public var blocks: [Block]

    /// The newest section of a changelog: the first `## ` heading and
    /// everything up to the next. Nil when there is none.
    public static func latest(in markdown: String) -> Changelog? {
        var lines = markdown.components(separatedBy: .newlines)[...]
        while let line = lines.first, !line.hasPrefix("## ") { lines = lines.dropFirst() }
        guard let heading = lines.popFirst() else { return nil }
        let title = heading.dropFirst(3).trimmingCharacters(in: .whitespaces)
        // "0.1.0 -- unreleased" or "0.1.0 - 2026-12-20": the version, then a
        // note after a dash.
        let parts = title.components(separatedBy: " -")
        let version = parts[0].trimmingCharacters(in: .whitespaces)
        let note = parts.dropFirst().joined(separator: " -")
            .trimmingCharacters(in: CharacterSet(charactersIn: "- ").union(.whitespaces))

        var blocks: [Block] = []
        // The block being gathered: its kind and its text so far, since a
        // paragraph or a bullet runs on over wrapped lines.
        var open: (depth: Int?, text: String)?
        func close() {
            guard let block = open else { return }
            let spans = Self.spans(block.text)
            blocks.append(block.depth.map { .item(spans, depth: $0) } ?? .paragraph(spans))
            open = nil
        }
        for line in lines {
            if line.hasPrefix("## ") { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                close()
            } else if line.hasPrefix("#") {
                close()
                blocks.append(.heading(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                close()
                let indent = line.prefix { $0 == " " }.count
                open = (indent / 2, String(trimmed.dropFirst(2)))
            } else if let current = open {
                open = (current.depth, current.text + " " + trimmed)
            } else {
                open = (nil, trimmed)
            }
        }
        close()
        return Changelog(version: version, note: note.isEmpty ? nil : note, blocks: blocks)
    }

    /// Inline Markdown as spans: `**strong**`, `` `code` ``, and a link as
    /// its text alone, since the card opens nothing.
    static func spans(_ text: String) -> [Span] {
        var spans: [Span] = []
        var plain = ""
        var rest = Substring(text)
        func flush() {
            // The file writes a dash as two hyphens; the card sets it.
            if !plain.isEmpty { spans.append(Span(plain.replacingOccurrences(of: " -- ", with: " – "))) }
            plain = ""
        }
        while let c = rest.first {
            if rest.hasPrefix("**"), let end = rest.dropFirst(2).range(of: "**") {
                flush()
                spans.append(Span(String(rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound]), .strong))
                rest = rest[end.upperBound...]
            } else if c == "`", let end = rest.dropFirst().firstIndex(of: "`") {
                flush()
                spans.append(Span(String(rest[rest.index(after: rest.startIndex)..<end]), .code))
                rest = rest[rest.index(after: end)...]
            } else if c == "[", let close = rest.firstIndex(of: "]"),
                rest[rest.index(after: close)...].hasPrefix("("),
                let end = rest[close...].firstIndex(of: ")")
            {
                plain += rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: end)...]
            } else {
                plain.append(c)
                rest = rest.dropFirst()
            }
        }
        flush()
        return spans
    }

    /// The changelog this app ships with: `CHANGELOG.md` in the bundle's
    /// Resources, or, run from a checkout, the one at its root, found by
    /// walking up from the executable as the themes are.
    public static func bundled() -> Changelog? {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("CHANGELOG.md"))
        }
        var folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        while let current = folder, current.path != "/" {
            candidates.append(current.appendingPathComponent("CHANGELOG.md"))
            folder = current.deletingLastPathComponent()
        }
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8), let log = latest(in: text) { return log }
        }
        return nil
    }
}
