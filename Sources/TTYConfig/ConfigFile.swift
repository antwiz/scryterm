import Foundation

/// A config file: `key = value` lines, `#` comments on
/// lines of their own, a key given again overriding it, and an empty value
/// resetting it to the default.
///
/// Kept as lines rather than parsed into a dictionary, because the settings
/// window writes this file back: a person's comments, blank lines and order
/// are theirs, and a save that reformatted them would make hand-editing and
/// the window fight each other.
public struct ConfigFile: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let key: String
        public let value: String
        /// 1-based, for diagnostics.
        public let line: Int
    }

    private enum Line: Sendable, Equatable {
        case entry(key: String, value: String)
        /// A comment, a blank, or something unparseable -- kept verbatim.
        case other(String)
        /// A line that is neither blank, a comment nor `key = value`.
        case malformed(String)
    }

    private var lines: [Line]

    public init(parsing text: String) {
        lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { return .other(line) }
            guard let equals = trimmed.firstIndex(of: "=") else { return .malformed(line) }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { return .malformed(line) }
            return .entry(
                key: key,
                value: Self.unquote(
                    trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                ))
        }
        // A file ending in a newline splits into a final empty line; keep
        // it out of the model so writing back does not add another.
        if case .other("") = lines.last { lines.removeLast() }
    }

    public init() { lines = [] }

    /// Every `key = value`, in file order.
    public var entries: [Entry] {
        lines.enumerated().compactMap { index, line in
            guard case .entry(let key, let value) = line else { return nil }
            return Entry(key: key, value: value, line: index + 1)
        }
    }

    /// Lines that are not `key = value`, with their line numbers.
    public var malformedLines: [(line: Int, text: String)] {
        lines.enumerated().compactMap { index, line in
            guard case .malformed(let text) = line else { return nil }
            return (index + 1, text)
        }
    }

    /// The value that counts: the last one given.
    public func value(_ key: String) -> String? {
        entries.last { $0.key == key }?.value
    }

    /// Sets `key`, editing the line that counted in place and dropping any
    /// earlier ones it overrode, or appending when the key is new. Nil
    /// removes every line for the key, so the default applies.
    /// Sets a key given on several lines, one value per line: existing lines
    /// are rewritten in place and in order, extras dropped, new ones added
    /// after the last. Unchanged values leave their lines untouched.
    public mutating func setAll(_ key: String, _ values: [String]) {
        let matching = lines.indices.filter {
            if case .entry(key, _) = lines[$0] { return true }
            return false
        }
        for (index, value) in zip(matching, values) {
            if case .entry(_, let current) = lines[index], current == value { continue }
            lines[index] = .entry(key: key, value: value)
        }
        if matching.count > values.count {
            for index in matching.dropFirst(values.count).reversed() { lines.remove(at: index) }
        } else if values.count > matching.count {
            let new = values.dropFirst(matching.count).map { Line.entry(key: key, value: $0) }
            let at = matching.last.map { $0 + 1 } ?? lines.endIndex
            lines.insert(contentsOf: new, at: at)
        }
    }

    public mutating func set(_ key: String, _ value: String?) {
        let matching = lines.indices.filter {
            if case .entry(key, _) = lines[$0] { return true }
            return false
        }
        guard let value else {
            for index in matching.reversed() { lines.remove(at: index) }
            return
        }
        guard let last = matching.last else {
            lines.append(.entry(key: key, value: value))
            return
        }
        lines[last] = .entry(key: key, value: value)
        for index in matching.dropLast().reversed() { lines.remove(at: index) }
    }

    public var text: String {
        lines.map { line in
            switch line {
            case .entry(let key, let value): "\(key) = \(Self.quote(value))"
            case .other(let text), .malformed(let text): text
            }
        }.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { return value }
        return String(value.dropFirst().dropLast())
    }

    /// Quoted only when the value would not survive unquoted: surrounding
    /// spaces, or one that already looks quoted.
    private static func quote(_ value: String) -> String {
        let needs =
            value != value.trimmingCharacters(in: .whitespaces)
            || (value.hasPrefix("\"") && value.hasSuffix("\""))
        return needs ? "\"\(value)\"" : value
    }
}
