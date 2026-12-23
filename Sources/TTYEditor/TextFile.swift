import Foundation

/// How a file's text was stored, so a save writes it back the same way.
///
/// The editor works on `\n`-separated text: highlighting, line numbers and
/// jumping to a line all count lines one way. A file with Windows line
/// endings, a byte-order mark or a legacy encoding is written back with
/// them, or opening a file to fix a typo would rewrite every line of it in
/// the diff an agent and a reviewer then read.
public struct TextFile: Equatable, Sendable {
    public enum LineEnding: String, Equatable, Sendable {
        case lf = "\n"
        case crlf = "\r\n"
        case cr = "\r"
    }

    public var encoding: String.Encoding
    /// What most of the file's lines end with, and what a new line gets.
    public var lineEnding: LineEnding
    public var byteOrderMark: Bool
    /// A UTF-16 file's byte order, which its mark told.
    public var bigEndian = false
    /// The lines as they were read and what ended each, in a file that does
    /// not end them all one way; nil in the usual one that does.
    var mixed: MixedEndings?

    public init(encoding: String.Encoding = .utf8, lineEnding: LineEnding = .lf, byteOrderMark: Bool = false) {
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.byteOrderMark = byteOrderMark
    }

    /// Above this a file is shown in the Finder rather than opened: a text
    /// view holding it would be slow to type into, and nobody edits a
    /// fifty-megabyte log by hand.
    public static let sizeLimit = 16 * 1024 * 1024

    public enum Failure: Error, Equatable, Sendable {
        /// A NUL byte near the start: an image, an archive, a compiled file.
        case binary
        case tooLarge
    }

    /// The file's text with `\n` line endings, and how it was stored.
    public static func decode(_ data: Data) throws(Failure) -> (text: String, file: TextFile) {
        guard data.count <= sizeLimit else { throw .tooLarge }
        let bytes = [UInt8](data.prefix(4))
        var file = TextFile()
        var text: String?
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            file.byteOrderMark = true
            text = String(data: data.dropFirst(3), encoding: .utf8)
        } else if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            file.byteOrderMark = true
            file.encoding = .utf16
            file.bigEndian = bytes[0] == 0xFE
            text = String(data: data, encoding: .utf16)
        } else {
            if data.prefix(8000).contains(0) { throw .binary }
            if let utf8 = String(data: data, encoding: .utf8) {
                text = utf8
            } else {
                // Not UTF-8: Latin-1 maps every byte, so the file opens and
                // saves back byte for byte rather than refusing.
                file.encoding = .isoLatin1
                text = String(data: data, encoding: .isoLatin1)
            }
        }
        guard let text else { throw .binary }
        let endings = Self.lineEndings(text)
        file.lineEnding = dominantLineEnding(endings)
        let normal = normalized(text)
        if Set(endings).count > 1 { file.mixed = MixedEndings(lines: MixedEndings.lines(of: normal), endings: endings) }
        return (normal, file)
    }

    /// The bytes to save: the text with this file's line endings, encoding
    /// and byte-order mark.
    public func encode(_ text: String) -> Data {
        let stored =
            mixed?.restored(in: text, new: lineEnding)
            ?? (lineEnding == .lf ? text : text.replacingOccurrences(of: "\n", with: lineEnding.rawValue))
        var data = Data()
        switch encoding {
        case .utf16:
            // `.utf16` picks the order of the machine; say which, and write
            // the mark, so the bytes match what was read.
            if byteOrderMark { data.append(contentsOf: bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]) }
            data.append(stored.data(using: bigEndian ? .utf16BigEndian : .utf16LittleEndian) ?? Data())
        default:
            if byteOrderMark, encoding == .utf8 { data.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
            data.append(stored.data(using: encoding, allowLossyConversion: false) ?? Data(stored.utf8))
        }
        return data
    }

    /// Whether `text` can be saved in this file's encoding without losing
    /// characters: a Latin-1 file that was given an emoji cannot.
    public func canEncode(_ text: String) -> Bool {
        text.data(using: encoding, allowLossyConversion: false) != nil
    }

    /// This file as it is once `data` has been written to it, so the next
    /// save knows how each line now ends.
    public func saved(as data: Data) -> TextFile {
        guard mixed != nil, let stored = try? Self.decode(data).file else { return self }
        var file = self
        file.mixed = stored.mixed
        return file
    }

    /// What ends each line, in order.
    static func lineEndings(_ text: String) -> [LineEnding] {
        var endings: [LineEnding] = []
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == 10 {
                endings.append(previous == 13 ? .crlf : .lf)
            } else if previous == 13 {
                endings.append(.cr)
            }
            previous = byte
        }
        if previous == 13 { endings.append(.cr) }
        return endings
    }

    private static func dominantLineEnding(_ endings: [LineEnding]) -> LineEnding {
        let crlf = endings.count { $0 == .crlf }
        let cr = endings.count { $0 == .cr }
        let lf = endings.count - crlf - cr
        if crlf > lf && crlf >= cr { return .crlf }
        if cr > lf && cr > crlf { return .cr }
        return .lf
    }

    static func normalized(_ text: String) -> String {
        // "\r\n" is one Character, so look at the bytes, not the characters.
        guard text.utf8.contains(13) else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

/// The endings of a file whose lines do not all end one way.
///
/// Such a file is usually an accident, and putting it right is the user's to
/// decide: a save that did it for them would change lines they never
/// touched, in the diff they are about to read.
struct MixedEndings: Equatable, Sendable {
    var lines: [String]
    /// One for each line but the last.
    var endings: [TextFile.LineEnding]

    /// Past this many lines between the first change and the last, matching
    /// them is not worth a pause in a save; they get the file's usual ending.
    static let matchedLines = 4000

    static func lines(of text: String) -> [String] {
        text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { String(Substring($0)) }
    }

    /// `text` with each line that was in the file ending as it did there,
    /// and each new one with `new`.
    func restored(in text: String, new: TextFile.LineEnding) -> String {
        let edited = Self.lines(of: text)
        var result = [TextFile.LineEnding](repeating: new, count: edited.count)
        func keep(_ index: Int, from old: Int) {
            if endings.indices.contains(old) { result[index] = endings[old] }
        }
        let shorter = min(lines.count, edited.count)
        var head = 0
        while head < shorter, lines[head] == edited[head] {
            keep(head, from: head)
            head += 1
        }
        var tail = 0
        while tail < shorter - head, lines[lines.count - 1 - tail] == edited[edited.count - 1 - tail] {
            keep(edited.count - 1 - tail, from: lines.count - 1 - tail)
            tail += 1
        }
        let before = lines[head..<(lines.count - tail)]
        let after = edited[head..<(edited.count - tail)]
        if before.count <= Self.matchedLines, after.count <= Self.matchedLines {
            // Numbers for lines, since each is compared many times.
            var numbers: [String: Int] = [:]
            func number(_ line: String) -> Int {
                if let known = numbers[line] { return known }
                numbers[line] = numbers.count
                return numbers.count - 1
            }
            let old = before.map(number)
            let changes = after.map(number).difference(from: old)
            let removed = Set(changes.removals.map(Self.offset))
            let inserted = Set(changes.insertions.map(Self.offset))
            let kept = zip(
                before.indices.filter { !removed.contains($0 - head) },
                after.indices.filter { !inserted.contains($0 - head) })
            for (old, index) in kept { keep(index, from: old) }
        }
        var output = ""
        for (index, line) in edited.enumerated() {
            output += line
            if index < edited.count - 1 { output += result[index].rawValue }
        }
        return output
    }

    private static func offset(_ change: CollectionDifference<Int>.Change) -> Int {
        switch change {
        case .insert(let offset, _, _), .remove(let offset, _, _): offset
        }
    }
}

/// A place in a file: a line and a column, both from 1, as compilers and
/// agents print them.
public struct FileLocation: Equatable, Sendable {
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }

    /// `Sources/a.swift:12:5`, `a.swift:12`, or a plain path.
    public static func parse(_ text: String) -> FileLocation {
        var parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var numbers: [Int] = []
        while parts.count > 1, let last = parts.last, let number = Int(last), number > 0, numbers.count < 2 {
            numbers.insert(number, at: 0)
            parts.removeLast()
        }
        return FileLocation(path: parts.joined(separator: ":"), line: numbers.first, column: numbers.dropFirst().first)
    }

    /// A `file:` URL's location, with a line from `#L12` or `#12` if it
    /// carries one, which is how some tools link a line.
    public static func from(fileURL url: URL) -> FileLocation {
        var location = FileLocation(path: url.path)
        if let fragment = url.fragment {
            let digits = fragment.drop { $0 == "L" || $0 == "l" }.prefix { $0.isNumber || $0 == ":" || $0 == "C" }
            let numbers = digits.split(whereSeparator: { $0 == ":" || $0 == "C" }).compactMap { Int($0) }
            location.line = numbers.first
            location.column = numbers.dropFirst().first
        }
        return location
    }

    /// Where the caret goes in `text`, in UTF-16 units: the start of the
    /// line, moved along by the column, clamped to the line.
    public func offset(in text: String) -> Int? {
        guard let line else { return nil }
        let string = text as NSString
        var current = 1
        var start = 0
        while current < line {
            let next = string.range(of: "\n", range: NSRange(location: start, length: string.length - start))
            guard next.location != NSNotFound else { return string.length }
            start = NSMaxRange(next)
            current += 1
        }
        let lineEnd = string.range(of: "\n", range: NSRange(location: start, length: string.length - start))
        let end = lineEnd.location == NSNotFound ? string.length : lineEnd.location
        return min(start + max((column ?? 1) - 1, 0), end)
    }
}

/// File paths written in text: what a compiler, a test runner or an agent
/// prints when it means a file. Whether one exists is for the caller.
public enum FileMention {
    public struct Match: Equatable, Sendable {
        /// In UTF-16 units of the searched text.
        public let range: NSRange
        public let location: FileLocation
    }

    /// Every candidate in `text`. A word counts if it has a slash or a
    /// file extension; anything else is too likely to be a word.
    public static func find(in text: String) -> [Match] {
        let string = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { found in
            var range = found.range
            var candidate = string.substring(with: range)
            while let last = candidate.last, ".,;!?)]}'\"`".contains(last) {
                candidate.removeLast()
                range.length -= String(last).utf16.count
            }
            let location = FileLocation.parse(candidate)
            let path = location.path
            guard !path.isEmpty, path.contains("/") || hasExtension(path), !path.hasSuffix("/"),
                !path.contains("://")
            else { return nil }
            return Match(range: range, location: location)
        }
    }

    private static func hasExtension(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        return !ext.isEmpty && ext.count <= 10 && ext.contains(where: \.isLetter) && !path.hasPrefix(".")
            || path.hasPrefix(".") && path.count > 1 && !path.dropFirst().contains(".")
    }

    // A run of path characters, optionally ending `:line` or `:line:col`.
    // Brackets, quotes and spaces end it, which is how paths sit in prose.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![\w/.~-])(?:~|\.{1,2})?/?[\w@+.-]+(?:/[\w@+.-]+)*(?::\d+){0,2}"#
    )
}
