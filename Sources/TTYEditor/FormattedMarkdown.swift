import Foundation

/// Markdown laid out for reading, with every visible character traced back
/// to the source it came from, so the formatted view can be edited and the
/// edit lands in the Markdown.
///
/// The source stays the document. An edit in the formatted text is turned
/// into an edit of the source (`edit(replacing:with:)`), the source is
/// parsed again, and the formatted text is rebuilt from it; nothing is
/// edited twice, and the two can never disagree. That needs a parser that
/// knows positions, which Foundation's Markdown does not report, so this is
/// a small one of its own: the common blocks and inline marks, line by line.
///
/// Only text is editable. Markers the formatting hides or draws -- `#`,
/// `**`, a list's bullet, a fence -- have no characters on screen to type
/// into, and an edit that would reach one is refused rather than guessed.
public struct FormattedMarkdown: Equatable, Sendable {
    public enum Block: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case quote
        case listItem(depth: Int)
        case code(language: String?)
        case table
        case html
        case rule
    }

    public struct Inline: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let strong = Inline(rawValue: 1)
        public static let emphasis = Inline(rawValue: 2)
        public static let code = Inline(rawValue: 4)
        public static let strikethrough = Inline(rawValue: 8)
        public static let link = Inline(rawValue: 16)
    }

    public enum Role: Equatable, Sendable {
        /// The source's own characters.
        case text
        /// Drawn for the formatting: a bullet, a checkbox, a rule, an image's name.
        case marker
        /// Between blocks.
        case separator
    }

    public struct Run: Equatable, Sendable {
        public var text: String
        /// Where the run's characters are in the source. Nil for what the
        /// formatting draws, which cannot be edited.
        public var source: NSRange?
        /// Whether `text` is exactly the source's characters. An escape (`\*`
        /// shown as `*`) or a paragraph's line break shown as a space is not:
        /// an edit of it replaces its whole source.
        public var exact: Bool
        public var role: Role
        public var block: Block
        public var inline: Inline = []
        public var link: String?
        /// Where the run's block starts in the source, for Enter at its start.
        public var blockStart: Int
        /// What Enter inserts in this run: a new paragraph, the next list
        /// item, or a plain line in code.
        public var newline: String
    }

    /// An edit of the source: ranges in ascending order, each replaced by its
    /// string, and where the caret goes afterwards, in the edited source.
    public struct SourceEdit: Equatable, Sendable {
        public var ranges: [NSRange]
        public var strings: [String]
        public var caret: Int
    }

    public let source: String
    public private(set) var runs: [Run] = []
    /// Each run's start in `text`, in UTF-16 units.
    public private(set) var starts: [Int] = []
    public private(set) var text = ""

    public init(_ source: String) {
        self.source = source
        var parser = Parser(source as NSString)
        runs = parser.parse()
        var offset = 0
        var joined = ""
        for run in runs {
            starts.append(offset)
            joined += run.text
            offset += run.text.utf16.count
        }
        text = joined
    }

    private func end(_ index: Int) -> Int { starts[index] + runs[index].text.utf16.count }

    // MARK: - Mapping

    /// Where a place in the source is in the formatted text. A place the
    /// formatting hides goes to the next text after it.
    public func renderedOffset(forSource offset: Int) -> Int {
        var boundary: Int?
        for (index, run) in runs.enumerated() {
            guard let source = run.source, run.exact else { continue }
            if source.location <= offset, offset < NSMaxRange(source) {
                return starts[index] + offset - source.location
            }
            if offset == NSMaxRange(source), boundary == nil { boundary = end(index) }
        }
        if let boundary { return boundary }
        for (index, run) in runs.enumerated() {
            if let source = run.source, source.location >= offset { return starts[index] }
        }
        return (text as NSString).length
    }

    /// Where a place in the formatted text is in the source.
    public func sourceOffset(forRendered offset: Int) -> Int {
        var boundary: Int?
        for (index, run) in runs.enumerated() {
            guard let source = run.source else { continue }
            if starts[index] <= offset, offset < end(index) {
                return run.exact ? source.location + offset - starts[index] : source.location
            }
            if offset == end(index), boundary == nil { boundary = run.exact ? NSMaxRange(source) : source.location }
        }
        if let boundary { return boundary }
        for (index, run) in runs.enumerated() where starts[index] >= offset {
            if let source = run.source { return source.location }
        }
        return (source as NSString).length
    }

    // MARK: - Editing

    /// The source edit that makes `string` replace `range` of the formatted
    /// text, or nil when the range reaches what the formatting draws.
    /// A typed newline becomes what the block means by one: a new
    /// paragraph, the next list item, a line of code.
    public func edit(replacing range: NSRange, with string: String) -> SourceEdit? {
        let enter = string == "\n" || string == "\r" || string == "\r\n"
        if range.length == 0 {
            guard let index = editableRun(at: range.location), let source = runs[index].source else { return nil }
            let run = runs[index]
            let at = run.exact ? source.location + range.location - starts[index] : source.location
            var insert = string
            if enter {
                if source.length == 0, run.text.isEmpty {
                    insert = "\n"
                } else if range.location == starts[index], isFirstText(index) {
                    // At a block's start: a blank line above it, leaving its
                    // markers where they are.
                    return SourceEdit(
                        ranges: [NSRange(location: run.blockStart, length: 0)], strings: ["\n"], caret: at + 1)
                } else {
                    insert = run.newline
                }
            }
            return SourceEdit(
                ranges: [NSRange(location: at, length: 0)], strings: [insert], caret: at + insert.utf16.count)
        }

        var ranges: [NSRange] = []
        var first: Run?
        for (index, run) in runs.enumerated() {
            let span = NSRange(location: starts[index], length: run.text.utf16.count)
            let overlap = NSIntersectionRange(span, range)
            guard overlap.length > 0 else { continue }
            guard let source = run.source else {
                // Backspace over the break before an empty paragraph removes
                // that paragraph's blank line: the only way to take back an
                // Enter.
                if range.length == 1, run.role == .separator, index + 1 < runs.count,
                    let next = runs[index + 1].source, next.length == 0, runs[index + 1].text.isEmpty, next.location > 0
                {
                    return SourceEdit(
                        ranges: [NSRange(location: next.location - 1, length: 1)], strings: [""],
                        caret: next.location - 1)
                }
                return nil
            }
            if first == nil { first = run }
            ranges.append(
                run.exact
                    ? NSRange(location: source.location + overlap.location - span.location, length: overlap.length)
                    : source)
        }
        guard let first, !ranges.isEmpty else { return nil }
        let insert = enter ? first.newline : string
        let strings = [insert] + Array(repeating: "", count: ranges.count - 1)
        return SourceEdit(ranges: ranges, strings: strings, caret: ranges[0].location + insert.utf16.count)
    }

    /// The run a caret at `location` types into: one it is inside, an empty
    /// paragraph there, the run ending there -- so typing after bold text
    /// stays bold -- or the run starting there.
    private func editableRun(at location: Int) -> Int? {
        var left: Int?
        var right: Int?
        for (index, run) in runs.enumerated() where run.source != nil && run.exact {
            let start = starts[index]
            let stop = end(index)
            if start < location, location < stop { return index }
            if start == location, stop == location { return index }
            if stop == location, left == nil { left = index }
            if start == location, right == nil { right = index }
        }
        return left ?? right
    }

    private func isFirstText(_ index: Int) -> Bool {
        var i = index - 1
        while i >= 0 {
            if runs[i].role == .separator { return true }
            if runs[i].role == .text, runs[i].blockStart == runs[index].blockStart { return false }
            i -= 1
        }
        return true
    }
}

// MARK: - Parsing

private struct Parser {
    let s: NSString
    var runs: [FormattedMarkdown.Run] = []

    init(_ s: NSString) { self.s = s }

    private struct Line {
        let range: NSRange
        var text: String
    }

    private enum Piece {
        /// Lines of inline text, joined by spaces when shown.
        case text(FormattedMarkdown.Block, lines: [NSRange], start: Int, marker: String?, newline: String)
        /// Shown character for character.
        case raw(FormattedMarkdown.Block, NSRange, start: Int)
        case rule(start: Int)
        case empty(Int)
    }

    mutating func parse() -> [FormattedMarkdown.Run] {
        let lines = splitLines()
        var pieces: [Piece] = []
        var index = 0
        var blanks: [Int] = []

        func flushBlanks(into pieces: inout [Piece]) {
            // The first blank line between blocks is the gap itself; each
            // further one shows as an empty paragraph, so a typed Enter has
            // somewhere to put the caret.
            for start in blanks.dropFirst() { pieces.append(.empty(start)) }
            blanks.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                blanks.append(line.range.location)
                index += 1
                continue
            }
            flushBlanks(into: &pieces)

            // A fence: everything to the closing fence, as written.
            if let fence = Self.match(Self.fence, line.text) {
                let marker = fence[1]
                let language = fence[2].isEmpty ? nil : fence[2]
                var body: [NSRange] = []
                index += 1
                var closing: Int?
                while index < lines.count {
                    let inner = lines[index].text.trimmingCharacters(in: .whitespaces)
                    if inner.hasPrefix(String(repeating: marker.first!, count: marker.count)),
                        inner.allSatisfy({ $0 == marker.first! })
                    {
                        closing = lines[index].range.location
                        index += 1
                        break
                    }
                    body.append(lines[index].range)
                    index += 1
                }
                let range: NSRange
                if let first = body.first, let last = body.last {
                    range = NSRange(location: first.location, length: NSMaxRange(last) - first.location)
                } else {
                    range = NSRange(location: closing ?? min(NSMaxRange(line.range) + 1, s.length), length: 0)
                }
                pieces.append(.raw(.code(language: language), range, start: line.range.location))
                continue
            }

            if let heading = Self.matchRanges(Self.heading, line.text) {
                let level = heading[1].length
                let content = Self.trimmed(heading[2], in: line)
                pieces.append(
                    .text(.heading(level), lines: [content], start: line.range.location, marker: nil, newline: "\n\n"))
                index += 1
                continue
            }

            if Self.match(Self.rule, line.text) != nil {
                pieces.append(.rule(start: line.range.location))
                index += 1
                continue
            }

            // Tables and HTML are shown as written, a line at a time.
            if trimmed.hasPrefix("|") || (trimmed.hasPrefix("<") && Self.match(Self.htmlTag, trimmed) != nil) {
                let block: FormattedMarkdown.Block = trimmed.hasPrefix("|") ? .table : .html
                let first = line.range
                var last = line.range
                index += 1
                while index < lines.count {
                    let next = lines[index].text.trimmingCharacters(in: .whitespaces)
                    if next.isEmpty || (block == .table && !next.hasPrefix("|")) { break }
                    last = lines[index].range
                    index += 1
                }
                pieces.append(
                    .raw(
                        block, NSRange(location: first.location, length: NSMaxRange(last) - first.location),
                        start: first.location))
                continue
            }

            if let quote = Self.matchRanges(Self.quote, line.text) {
                var contents = [Self.trimmed(quote[1], in: line)]
                index += 1
                while index < lines.count, let more = Self.matchRanges(Self.quote, lines[index].text) {
                    contents.append(Self.trimmed(more[1], in: lines[index]))
                    index += 1
                }
                pieces.append(
                    .text(
                        .quote, lines: contents.filter { $0.length > 0 }.ifEmpty(contents),
                        start: line.range.location, marker: nil, newline: "\n\n"))
                continue
            }

            if let item = Self.matchRanges(Self.listItem, line.text) {
                let indent = item[1].length
                let bullet = (line.text as NSString).substring(with: item[2])
                let task = item[3].location != NSNotFound ? (line.text as NSString).substring(with: item[3]) : nil
                var contents = [Self.trimmed(item[4], in: line)]
                index += 1
                while index < lines.count {
                    let next = lines[index]
                    let nextTrimmed = next.text.trimmingCharacters(in: .whitespaces)
                    if nextTrimmed.isEmpty || Self.startsBlock(next.text) { break }
                    contents.append(Self.trimmed(Self.leading(next.text), in: next))
                    index += 1
                }
                let ordered = bullet.first?.isNumber == true
                let number = Int(bullet.filter(\.isNumber)) ?? 1
                let delimiter = bullet.last.map(String.init) ?? "."
                let marker: String
                if let task {
                    marker = task.lowercased().contains("x") ? "☑" : "☐"
                } else {
                    marker = ordered ? "\(number)." : "•"
                }
                let pad = String(repeating: " ", count: indent)
                let next =
                    ordered ? "\(number + 1)\(delimiter) " : "\(bullet) " + (task != nil ? "[ ] " : "")
                pieces.append(
                    .text(
                        .listItem(depth: indent / 2), lines: contents, start: line.range.location, marker: marker,
                        newline: "\n" + pad + next))
                continue
            }

            // A paragraph, to the next blank line or block. An underline of
            // `=` or `-` makes it a heading.
            var contents = [Self.trimmed(Self.leading(line.text), in: line)]
            var start = line.range.location
            var block: FormattedMarkdown.Block = .paragraph
            index += 1
            while index < lines.count {
                let next = lines[index]
                if next.text.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if let underline = Self.match(Self.setext, next.text) {
                    block = .heading(underline[1].hasPrefix("=") ? 1 : 2)
                    index += 1
                    break
                }
                if Self.startsBlock(next.text) { break }
                contents.append(Self.trimmed(Self.leading(next.text), in: next))
                index += 1
            }
            _ = start
            start = line.range.location
            pieces.append(.text(block, lines: contents, start: start, marker: nil, newline: "\n\n"))
        }
        flushBlanks(into: &pieces)

        for (number, piece) in pieces.enumerated() {
            if number > 0 {
                let previous = runs.last
                runs.append(
                    .init(
                        text: "\n", source: nil, exact: false, role: .separator, block: previous?.block ?? .paragraph,
                        blockStart: previous?.blockStart ?? 0, newline: "\n\n"))
            }
            emit(piece)
        }
        return runs
    }

    private mutating func emit(_ piece: Piece) {
        switch piece {
        case .text(let block, let lines, let start, let marker, let newline):
            if let marker {
                runs.append(
                    .init(
                        text: marker + "\t", source: nil, exact: false, role: .marker, block: block, blockStart: start,
                        newline: newline))
            }
            for (number, line) in lines.enumerated() {
                if number > 0 {
                    // The source's line break inside a paragraph, shown as a space.
                    let breakAt = NSMaxRange(lines[number - 1])
                    let gap = NSRange(location: breakAt, length: max(1, line.location - breakAt))
                    runs.append(
                        .init(
                            text: " ", source: gap, exact: false, role: .text, block: block, blockStart: start,
                            newline: newline))
                }
                let before = runs.count
                inline(line, [], nil, block: block, start: start, newline: newline)
                if runs.count == before {
                    runs.append(
                        .init(
                            text: "", source: NSRange(location: line.location, length: 0), exact: true, role: .text,
                            block: block, blockStart: start, newline: newline))
                }
            }
        case .raw(let block, let range, let start):
            runs.append(
                .init(
                    text: s.substring(with: range), source: range, exact: true, role: .text, block: block,
                    blockStart: start, newline: "\n"))
        case .rule(let start):
            runs.append(
                .init(
                    text: String(repeating: "─", count: 24), source: nil, exact: false, role: .marker, block: .rule,
                    blockStart: start, newline: "\n\n"))
        case .empty(let at):
            runs.append(
                .init(
                    text: "", source: NSRange(location: at, length: 0), exact: true, role: .text, block: .paragraph,
                    blockStart: at, newline: "\n"))
        }
    }

    // MARK: Inline

    private mutating func inline(
        _ range: NSRange, _ traits: FormattedMarkdown.Inline, _ link: String?, block: FormattedMarkdown.Block,
        start: Int, newline: String
    ) {
        var i = range.location
        let end = NSMaxRange(range)
        var textStart = i

        func text(_ r: NSRange, _ t: FormattedMarkdown.Inline, _ l: String?) -> FormattedMarkdown.Run {
            .init(
                text: s.substring(with: r), source: r, exact: true, role: .text, block: block, inline: t, link: l,
                blockStart: start, newline: newline)
        }
        func flush(_ upTo: Int) {
            if upTo > textStart {
                runs.append(text(NSRange(location: textStart, length: upTo - textStart), traits, link))
            }
        }

        while i < end {
            let c = s.character(at: i)
            switch c {
            case backslash where i + 1 < end && isPunctuation(s.character(at: i + 1)):
                flush(i)
                runs.append(
                    .init(
                        text: s.substring(with: NSRange(location: i + 1, length: 1)),
                        source: NSRange(location: i, length: 2), exact: false, role: .text, block: block,
                        inline: traits, link: link, blockStart: start, newline: newline))
                i += 2
                textStart = i
                continue
            case backtick:
                let n = count(backtick, from: i, end: end)
                if let close = closingRun(of: backtick, length: n, from: i + n, end: end) {
                    flush(i)
                    let content = NSRange(location: i + n, length: close - i - n)
                    if content.length > 0 { runs.append(text(content, traits.union(.code), link)) }
                    i = close + n
                    textStart = i
                    continue
                }
                i += n
                continue
            case bang where i + 1 < end && s.character(at: i + 1) == bracketOpen:
                if let found = linkParts(at: i + 1, end: end) {
                    flush(i)
                    let alt = s.substring(with: found.text)
                    runs.append(
                        .init(
                            text: "[" + (alt.isEmpty ? "image" : alt) + "]", source: nil, exact: false, role: .marker,
                            block: block, inline: traits, blockStart: start, newline: newline))
                    i = found.end
                    textStart = i
                    continue
                }
            case bracketOpen:
                if let found = linkParts(at: i, end: end) {
                    flush(i)
                    inline(found.text, traits.union(.link), found.url, block: block, start: start, newline: newline)
                    i = found.end
                    textStart = i
                    continue
                }
            case lessThan:
                let rest = s.substring(with: NSRange(location: i, length: end - i))
                if let m = Self.autolink.firstMatch(
                    in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
                {
                    flush(i)
                    let url = NSRange(location: i + m.range(at: 1).location, length: m.range(at: 1).length)
                    runs.append(text(url, traits.union(.link), s.substring(with: url)))
                    i += m.range.length
                    textStart = i
                    continue
                }
            case star, underscore, tilde:
                let n = count(c, from: i, end: end)
                let length = c == tilde ? 2 : min(n, 3)
                if c == tilde && n != 2 {
                    i += n
                    continue
                }
                let opensWord = i + n < end && !isSpace(s.character(at: i + n))
                let wordBefore = i > range.location && isWordCharacter(s.character(at: i - 1))
                if opensWord, !(c == underscore && wordBefore),
                    let close = closingDelimiter(c, length: length, from: i + length, end: end)
                {
                    flush(i)
                    var added: FormattedMarkdown.Inline =
                        c == tilde
                        ? .strikethrough : length == 1 ? .emphasis : length == 2 ? .strong : [.strong, .emphasis]
                    if length == 3 { added = [.strong, .emphasis] }
                    inline(
                        NSRange(location: i + length, length: close - i - length), traits.union(added), link,
                        block: block, start: start, newline: newline)
                    i = close + length
                    textStart = i
                    continue
                }
                i += n
                continue
            default:
                break
            }
            i += 1
        }
        flush(end)
    }

    private func count(_ c: UInt16, from i: Int, end: Int) -> Int {
        var j = i
        while j < end, s.character(at: j) == c { j += 1 }
        return j - i
    }

    private func closingRun(of c: UInt16, length: Int, from: Int, end: Int) -> Int? {
        var j = from
        while j < end {
            if s.character(at: j) == c {
                let n = count(c, from: j, end: end)
                if n == length { return j }
                j += n
            } else {
                j += 1
            }
        }
        return nil
    }

    private func closingDelimiter(_ c: UInt16, length: Int, from: Int, end: Int) -> Int? {
        var j = from
        while j + length <= end {
            if s.character(at: j) == c, count(c, from: j, end: end) >= length, j > from,
                !isSpace(s.character(at: j - 1))
            {
                let after = j + length
                if c == underscore, after < end, isWordCharacter(s.character(at: after)) {
                    j += 1
                    continue
                }
                return j
            }
            j += 1
        }
        return nil
    }

    /// `[text](url)` starting at the bracket: the text's range, the URL and
    /// where the whole link ends.
    private func linkParts(at i: Int, end: Int) -> (text: NSRange, url: String, end: Int)? {
        var depth = 0
        var j = i
        var close: Int?
        while j < end {
            let c = s.character(at: j)
            if c == backslash {
                j += 2
                continue
            }
            if c == bracketOpen { depth += 1 }
            if c == bracketClose {
                depth -= 1
                if depth == 0 {
                    close = j
                    break
                }
            }
            j += 1
        }
        guard let close, close + 1 < end, s.character(at: close + 1) == parenOpen else { return nil }
        var k = close + 2
        var parens = 1
        while k < end {
            let c = s.character(at: k)
            if c == parenOpen { parens += 1 }
            if c == parenClose {
                parens -= 1
                if parens == 0 { break }
            }
            k += 1
        }
        guard k < end else { return nil }
        let target = s.substring(with: NSRange(location: close + 2, length: k - close - 2))
            .trimmingCharacters(in: .whitespaces)
        let url = target.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        return (
            NSRange(location: i + 1, length: close - i - 1),
            url.trimmingCharacters(in: CharacterSet(charactersIn: "<>")), k + 1
        )
    }

    // MARK: Lines

    private func splitLines() -> [Line] {
        var lines: [Line] = []
        var start = 0
        let length = s.length
        while start < length {
            let found = s.range(of: "\n", range: NSRange(location: start, length: length - start))
            let stop = found.location == NSNotFound ? length : found.location
            let range = NSRange(location: start, length: stop - start)
            lines.append(Line(range: range, text: s.substring(with: range)))
            start = stop + 1
        }
        // The place after a final newline is a line too, so a blank line at
        // the end -- an Enter after the last paragraph -- has somewhere to be.
        if length > 0, s.character(at: length - 1) == newlineUnit {
            lines.append(Line(range: NSRange(location: length, length: 0), text: ""))
        }
        return lines
    }

    /// A range within a line, made absolute and stripped of trailing spaces.
    private static func trimmed(_ relative: NSRange, in line: Line) -> NSRange {
        guard relative.location != NSNotFound else { return NSRange(location: NSMaxRange(line.range), length: 0) }
        let text = line.text as NSString
        var length = relative.length
        while length > 0, text.character(at: relative.location + length - 1) == space { length -= 1 }
        return NSRange(location: line.range.location + relative.location, length: length)
    }

    /// The range of a line after its leading spaces.
    private static func leading(_ text: String) -> NSRange {
        let ns = text as NSString
        var i = 0
        while i < ns.length, ns.character(at: i) == space || ns.character(at: i) == tab { i += 1 }
        return NSRange(location: i, length: ns.length - i)
    }

    private static func startsBlock(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return match(fence, text) != nil || matchRanges(heading, text) != nil || matchRanges(quote, text) != nil
            || matchRanges(listItem, text) != nil || match(rule, text) != nil || trimmed.hasPrefix("|")
    }

    private static func match(_ pattern: NSRegularExpression, _ text: String) -> [String]? {
        guard let found = matchRanges(pattern, text) else { return nil }
        let ns = text as NSString
        return found.map { $0.location == NSNotFound ? "" : ns.substring(with: $0) }
    }

    private static func matchRanges(_ pattern: NSRegularExpression, _ text: String) -> [NSRange]? {
        guard let found = pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        else { return nil }
        return (0..<found.numberOfRanges).map { found.range(at: $0) }
    }

    private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,}|~{3,})\s*([^\s`]*)"#)
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})(?:[ \t]+(.*?))?[ \t#]*$"#)
    private static let rule = try! NSRegularExpression(pattern: #"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
    private static let setext = try! NSRegularExpression(pattern: #"^ {0,3}(=+|-+)[ \t]*$"#)
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}(?:>[ \t]?)+(.*)$"#)
    private static let listItem = try! NSRegularExpression(
        pattern: #"^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(\[[ xX]\][ \t]+)?(.*)$"#)
    private static let htmlTag = try! NSRegularExpression(pattern: #"^</?[A-Za-z][A-Za-z0-9-]*[\s/>]|^<!--"#)
    private static let autolink = try! NSRegularExpression(pattern: #"^<((?:https?|mailto|ftp):[^>\s]+)>"#)
}

extension Array {
    fileprivate func ifEmpty(_ fallback: [Element]) -> [Element] { isEmpty ? Array(fallback.prefix(1)) : self }
}

private let newlineUnit = UInt16(UInt8(ascii: "\n"))
private let space = UInt16(UInt8(ascii: " "))
private let tab = UInt16(UInt8(ascii: "\t"))
private let backslash = UInt16(UInt8(ascii: "\\"))
private let backtick = UInt16(UInt8(ascii: "`"))
private let bang = UInt16(UInt8(ascii: "!"))
private let bracketOpen = UInt16(UInt8(ascii: "["))
private let bracketClose = UInt16(UInt8(ascii: "]"))
private let parenOpen = UInt16(UInt8(ascii: "("))
private let parenClose = UInt16(UInt8(ascii: ")"))
private let lessThan = UInt16(UInt8(ascii: "<"))
private let star = UInt16(UInt8(ascii: "*"))
private let underscore = UInt16(UInt8(ascii: "_"))
private let tilde = UInt16(UInt8(ascii: "~"))

private func isSpace(_ c: UInt16) -> Bool { c == space || c == tab || c == newlineUnit }

private func isWordCharacter(_ c: UInt16) -> Bool {
    (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c > 127
}

private func isPunctuation(_ c: UInt16) -> Bool {
    (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126)
}
