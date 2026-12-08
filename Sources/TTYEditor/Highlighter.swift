import Foundation

/// What a span of source is, for colouring it.
public enum TokenKind: String, CaseIterable, Sendable {
    case comment, string, number, keyword, literal, type, attribute
    /// A key in a data file: JSON, YAML, TOML.
    case property
    case heading, emphasis, strong, code, link, listMarker, quote
}

public struct Token: Equatable, Sendable {
    /// In UTF-16 units, which is what a text view's ranges count.
    public let range: NSRange
    public let kind: TokenKind

    public init(_ kind: TokenKind, _ range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Colours source by scanning it once, left to right.
///
/// Comments and strings first, because inside either nothing else counts;
/// then numbers and words. Ranges are UTF-16, so they apply to a text view
/// unchanged.
public enum Highlighter {
    /// Above this the editor shows text uncoloured: scanning is linear, but
    /// re-colouring a file this large on every pause in typing is not free.
    public static let sizeLimit = 2_000_000

    public static func tokens(in text: String, language: SourceLanguage) -> [Token] {
        let units = Array(text.utf16)
        guard units.count <= sizeLimit else { return [] }
        switch language.family {
        case .markdown: return Markdown.tokens(units)
        case .code, .data, .markup:
            var scanner = Scanner(units: units, language: language)
            return scanner.run()
        }
    }

    // MARK: - Code

    private struct Scanner {
        let units: [UInt16]
        let language: SourceLanguage
        var tokens: [Token] = []
        let lineComments: [[UInt16]]
        let blockComments: [(open: [UInt16], close: [UInt16])]
        let strings: [(open: [UInt16], close: [UInt16], spec: SourceLanguage.Delimited)]

        init(units: [UInt16], language: SourceLanguage) {
            self.units = units
            self.language = language
            lineComments = language.lineComments.map { Array($0.utf16) }
            blockComments = language.blockComments.map { (Array($0.open.utf16), Array($0.close.utf16)) }
            strings = language.strings.map { (Array($0.open.utf16), Array($0.close.utf16), $0) }
        }

        mutating func run() -> [Token] {
            var i = 0
            let count = units.count
            while i < count {
                let unit = units[i]
                if let end = blockComment(at: i) {
                    tokens.append(Token(.comment, NSRange(location: i, length: end - i)))
                    i = end
                    continue
                }
                if lineComment(at: i) {
                    let end = endOfLine(from: i)
                    tokens.append(Token(.comment, NSRange(location: i, length: end - i)))
                    i = end
                    continue
                }
                if let (end, spec) = string(at: i) {
                    let kind: TokenKind = isKey(endingAt: end, spec: spec) ? .property : .string
                    tokens.append(Token(kind, NSRange(location: i, length: end - i)))
                    i = end
                    continue
                }
                if language.family == .markup, unit == lt, let end = tag(at: i) {
                    i = end
                    continue
                }
                if isDigit(unit), i == 0 || !isWord(units[i - 1]) {
                    let end = number(from: i)
                    tokens.append(Token(.number, NSRange(location: i, length: end - i)))
                    i = end
                    continue
                }
                if let sigil = Character(unicodeScalarOf: unit), language.sigils.contains(sigil),
                    i + 1 < count, isWordStart(units[i + 1]) || (sigil == "$" && units[i + 1] == braceOpen)
                {
                    let end = word(from: i + 1)
                    tokens.append(Token(.attribute, NSRange(location: i, length: end - i)))
                    i = end
                    continue
                }
                if isWordStart(unit) {
                    let end = word(from: i)
                    classify(NSRange(location: i, length: end - i))
                    i = end
                    continue
                }
                i += 1
            }
            if language.family == .data { dataKeys() }
            return tokens
        }

        private mutating func classify(_ range: NSRange) {
            let word = String(utf16CodeUnits: Array(units[range.location..<NSMaxRange(range)]), count: range.length)
            if language.keywords.contains(word) {
                tokens.append(Token(.keyword, range))
            } else if language.literals.contains(word) {
                tokens.append(Token(.literal, range))
            } else if language.capitalisedAreTypes, let first = word.unicodeScalars.first,
                CharacterSet.uppercaseLetters.contains(first), word.count > 1
            {
                tokens.append(Token(.type, range))
            }
        }

        /// A quoted string followed by a colon is a key, in JSON and in the
        /// object literals of every language that borrowed its syntax.
        private func isKey(endingAt end: Int, spec: SourceLanguage.Delimited) -> Bool {
            guard language.family == .data, spec.open == "\"" else { return false }
            var j = end
            while j < units.count, units[j] == space || units[j] == tab { j += 1 }
            return j < units.count && units[j] == colon
        }

        /// YAML's `key:` and TOML's `key =` and `[table]`, at a line's start.
        private mutating func dataKeys() {
            var lineStart = 0
            while lineStart < units.count {
                let end = endOfLine(from: lineStart)
                var i = lineStart
                while i < end, units[i] == space || units[i] == tab || units[i] == dash { i += 1 }
                if i < end, units[i] == bracketOpen {
                    tokens.append(Token(.heading, NSRange(location: i, length: end - i)))
                } else {
                    var j = i
                    while j < end, isWord(units[j]) || units[j] == dash || units[j] == dot { j += 1 }
                    var k = j
                    while k < end, units[k] == space { k += 1 }
                    if j > i, k < end, units[k] == colon || units[k] == equals,
                        !tokens.contains(where: { NSLocationInRange(i, $0.range) })
                    {
                        tokens.append(Token(.property, NSRange(location: i, length: j - i)))
                    }
                }
                lineStart = end + 1
            }
            tokens.sort { $0.range.location < $1.range.location }
        }

        /// An HTML or XML tag: its name is a keyword and its attribute
        /// names are properties; quoted values go through `string`.
        private mutating func tag(at start: Int) -> Int? {
            var i = start + 1
            if i < units.count, units[i] == slash || units[i] == bang || units[i] == question { i += 1 }
            guard i < units.count, isWordStart(units[i]) else { return nil }
            let nameEnd = word(from: i, extra: [colon, dash, dot])
            tokens.append(Token(.keyword, NSRange(location: i, length: nameEnd - i)))
            i = nameEnd
            while i < units.count, units[i] != gt {
                if let (end, _) = string(at: i) {
                    tokens.append(Token(.string, NSRange(location: i, length: end - i)))
                    i = end
                } else if isWordStart(units[i]) {
                    let end = word(from: i, extra: [colon, dash, dot])
                    tokens.append(Token(.property, NSRange(location: i, length: end - i)))
                    i = end
                } else {
                    i += 1
                }
            }
            return min(i + 1, units.count)
        }

        private func lineComment(at i: Int) -> Bool {
            for marker in lineComments where matches(marker, at: i) {
                if language.commentNeedsSpace, i > 0, units[i - 1] != space, units[i - 1] != tab,
                    units[i - 1] != newline
                {
                    continue
                }
                return true
            }
            return false
        }

        private func blockComment(at i: Int) -> Int? {
            for (open, close) in blockComments where matches(open, at: i) {
                var j = i + open.count
                while j < units.count {
                    if matches(close, at: j) { return j + close.count }
                    j += 1
                }
                return units.count
            }
            return nil
        }

        private func string(at i: Int) -> (Int, SourceLanguage.Delimited)? {
            for (open, close, spec) in strings where matches(open, at: i) {
                // An apostrophe inside a word is English, not a string: `don't`
                // in a comment-free YAML value or a shell argument.
                if open == [apostrophe], i > 0, isWord(units[i - 1]),
                    language.family != .code
                        || language.name == "Shell"
                {
                    continue
                }
                var j = i + open.count
                while j < units.count {
                    if spec.escapes, units[j] == backslash {
                        j += 2
                        continue
                    }
                    if matches(close, at: j) { return (j + close.count, spec) }
                    if !spec.multiline, units[j] == newline { return (j, spec) }
                    j += 1
                }
                return (units.count, spec)
            }
            return nil
        }

        private func number(from start: Int) -> Int {
            var i = start
            var previous: UInt16 = 0
            while i < units.count {
                let unit = units[i]
                let exponentSign = (unit == plus || unit == dash) && (previous == e || previous == upperE)
                guard isWord(unit) || unit == dot || exponentSign else { break }
                // `1..<n` and `x.y` after a number: the dot belongs to them.
                if unit == dot, i + 1 < units.count, !isDigit(units[i + 1]) { break }
                previous = unit
                i += 1
            }
            return i
        }

        private func word(from start: Int, extra: Set<UInt16> = []) -> Int {
            var i = start
            if i < units.count, units[i] == braceOpen {
                while i < units.count, units[i] != braceClose, units[i] != newline { i += 1 }
                return min(i + 1, units.count)
            }
            while i < units.count, isWord(units[i]) || extra.contains(units[i]) { i += 1 }
            return i
        }

        private func endOfLine(from start: Int) -> Int {
            var i = start
            while i < units.count, units[i] != newline { i += 1 }
            return i
        }

        private func matches(_ marker: [UInt16], at i: Int) -> Bool {
            guard !marker.isEmpty, i + marker.count <= units.count else { return false }
            for (offset, unit) in marker.enumerated() where units[i + offset] != unit { return false }
            return true
        }
    }

    // MARK: - Markdown

    /// Markdown by line: headings, quotes, list markers and fenced code
    /// are decided by how a line starts; emphasis, code spans and links
    /// inside the rest.
    enum Markdown {
        static func tokens(_ units: [UInt16]) -> [Token] {
            let text = String(utf16CodeUnits: units, count: units.count) as NSString
            var tokens: [Token] = []
            var fence: String?
            text.enumerateSubstrings(
                in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]
            ) { _, lineRange, _, _ in
                let line = text.substring(with: lineRange)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if let open = fence {
                    tokens.append(Token(.code, lineRange))
                    if trimmed.hasPrefix(open) { fence = nil }
                    return
                }
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    fence = String(trimmed.prefix(3))
                    tokens.append(Token(.code, lineRange))
                    return
                }
                if trimmed.hasPrefix("#"), let match = heading.firstMatch(in: line, range: whole(line)) {
                    _ = match
                    tokens.append(Token(.heading, lineRange))
                    return
                }
                if trimmed.hasPrefix(">") {
                    tokens.append(Token(.quote, lineRange))
                    return
                }
                if let marker = listMarker.firstMatch(in: line, range: whole(line)) {
                    let range = marker.range(at: 1)
                    tokens.append(
                        Token(.listMarker, NSRange(location: lineRange.location + range.location, length: range.length))
                    )
                }
                for (pattern, kind) in inline {
                    for match in pattern.matches(in: line, range: whole(line)) {
                        let range = match.range
                        tokens.append(
                            Token(kind, NSRange(location: lineRange.location + range.location, length: range.length)))
                    }
                }
            }
            return tokens.sorted { $0.range.location < $1.range.location }
        }

        private static func whole(_ line: String) -> NSRange { NSRange(location: 0, length: (line as NSString).length) }

        private static let heading = try! NSRegularExpression(pattern: #"^\s{0,3}#{1,6}(\s|$)"#)
        private static let listMarker = try! NSRegularExpression(pattern: #"^\s*([-*+]|\d+[.)])\s"#)
        // Order matters only for display: code spans are applied last, so a
        // `*` inside one is not emphasis on screen.
        private static let inline: [(NSRegularExpression, TokenKind)] = [
            (try! NSRegularExpression(pattern: #"\*\*[^*\n]+\*\*|__[^_\n]+__"#), .strong),
            (
                try! NSRegularExpression(
                    pattern: #"(?<![*\w])\*[^*\s][^*\n]*\*(?!\*)|(?<![_\w])_[^_\s][^_\n]*_(?![_\w])"#), .emphasis
            ),
            (try! NSRegularExpression(pattern: #"!?\[[^\]\n]*\]\([^)\n]*\)|<https?://[^>\s]+>"#), .link),
            (try! NSRegularExpression(pattern: #"`[^`\n]+`"#), .code),
        ]
    }
}

// MARK: - Characters

private let newline = UInt16(UInt8(ascii: "\n"))
private let space = UInt16(UInt8(ascii: " "))
private let tab = UInt16(UInt8(ascii: "\t"))
private let backslash = UInt16(UInt8(ascii: "\\"))
private let apostrophe = UInt16(UInt8(ascii: "'"))
private let colon = UInt16(UInt8(ascii: ":"))
private let equals = UInt16(UInt8(ascii: "="))
private let dash = UInt16(UInt8(ascii: "-"))
private let plus = UInt16(UInt8(ascii: "+"))
private let dot = UInt16(UInt8(ascii: "."))
private let slash = UInt16(UInt8(ascii: "/"))
private let bang = UInt16(UInt8(ascii: "!"))
private let question = UInt16(UInt8(ascii: "?"))
private let lt = UInt16(UInt8(ascii: "<"))
private let gt = UInt16(UInt8(ascii: ">"))
private let e = UInt16(UInt8(ascii: "e"))
private let upperE = UInt16(UInt8(ascii: "E"))
private let braceOpen = UInt16(UInt8(ascii: "{"))
private let braceClose = UInt16(UInt8(ascii: "}"))
private let bracketOpen = UInt16(UInt8(ascii: "["))

private func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }

private func isWordStart(_ unit: UInt16) -> Bool {
    (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 95 || unit > 127
}

private func isWord(_ unit: UInt16) -> Bool { isWordStart(unit) || isDigit(unit) }

extension Character {
    fileprivate init?(unicodeScalarOf unit: UInt16) {
        guard let scalar = Unicode.Scalar(unit) else { return nil }
        self.init(scalar)
    }
}
