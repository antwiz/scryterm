import Foundation

/// Reads `git diff -U0 --no-renames` into files and hunks.
///
/// Zero lines of context is what makes the hunk headers alone describe
/// the change: each one is exactly the lines that went and the lines that
/// came. The parser counts its way through a hunk's body by those headers
/// rather than recognising lines by their first character, because a
/// removed line that began `-- ` reads as a `--- ` file header otherwise.
public enum DiffParser {
    public static func parse(_ text: String) -> [FileChange] {
        var files: [FileChange] = []
        var current: FileChange?
        var oldLeft = 0
        var newLeft = 0

        func finish() {
            if let file = current { files.append(file) }
            current = nil
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if oldLeft > 0 || newLeft > 0 {
                if line.hasPrefix("-") { oldLeft -= 1 } else if line.hasPrefix("+") { newLeft -= 1 }
                // "\ No newline at end of file" belongs to the line before.
                continue
            }
            if line.hasPrefix("diff --git ") {
                finish()
                let path = gitPaths(String(line.dropFirst("diff --git ".count))) ?? ""
                current = FileChange(path: path, status: .modified)
                continue
            }
            guard current != nil else { continue }
            if line.hasPrefix("new file mode") {
                current?.status = .added
            } else if line.hasPrefix("deleted file mode") {
                current?.status = .deleted
            } else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
                current?.isBinary = true
            } else if line.hasPrefix("+++ "), let path = headerPath(line.dropFirst(4)) {
                current?.path = path
            } else if line.hasPrefix("--- "), current?.status == .deleted, let path = headerPath(line.dropFirst(4)) {
                current?.path = path
            } else if line.hasPrefix("@@ "), let hunk = hunk(line) {
                current?.hunks.append(hunk)
                current?.added += hunk.newCount
                current?.removed += hunk.oldCount
                oldLeft = hunk.oldCount
                newLeft = hunk.newCount
            }
        }
        finish()
        return files.filter { !$0.path.isEmpty }
    }

    /// `@@ -a,b +c,d @@`, where a missing count means one line.
    static func hunk(_ line: Substring) -> Hunk? {
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else { return nil }
        func range(_ text: Substring) -> (Int, Int)? {
            let numbers = text.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let start = numbers.first.flatMap({ Int($0) }) else { return nil }
            let count = numbers.count > 1 ? Int(numbers[1]) : 1
            return count.map { (start, $0) }
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else { return nil }
        return Hunk(oldStart: old.0, oldCount: old.1, newStart: new.0, newCount: new.1)
    }

    /// The path in a `---` or `+++` header, without its `a/` or `b/`; nil
    /// for `/dev/null`.
    static func headerPath(_ text: Substring) -> String? {
        var value = String(text)
        // A trailing tab separates a timestamp some diffs add.
        if !value.hasPrefix("\""), let tab = value.firstIndex(of: "\t") { value = String(value[..<tab]) }
        if value.hasPrefix("\"") { value = unquote(value) ?? value }
        if value == "/dev/null" { return nil }
        if value.hasPrefix("a/") || value.hasPrefix("b/") { value.removeFirst(2) }
        return value
    }

    /// The path in `diff --git a/<p> b/<p>`. Without renames both halves are
    /// the same path, so an unquoted pair splits down the middle even when
    /// the path has spaces in it.
    static func gitPaths(_ text: String) -> String? {
        if text.hasPrefix("\"") {
            guard let first = quotedPrefix(text), let path = unquote(first) else { return nil }
            return path.hasPrefix("a/") ? String(path.dropFirst(2)) : path
        }
        let characters = Array(text)
        guard characters.count >= 5, (characters.count - 5) % 2 == 0 else { return nil }
        let length = (characters.count - 5) / 2
        guard String(characters[0..<2]) == "a/" else { return nil }
        return String(characters[2..<(2 + length)])
    }

    /// The leading `"..."` of a string, quotes included.
    private static func quotedPrefix(_ text: String) -> String? {
        var escaped = false
        for index in text.indices.dropFirst() {
            let character = text[index]
            if escaped {
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
            } else if character == "\"" {
                return String(text[...index])
            }
        }
        return nil
    }

    /// Undoes git's C-style quoting: `\t`, `\"`, `\\` and octal bytes, which
    /// is how a name with control characters or, without
    /// `core.quotepath=off`, any non-ASCII letter is written.
    static func unquote(_ text: String) -> String? {
        guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return nil }
        var bytes: [UInt8] = []
        var iterator = Array(text.utf8.dropFirst().dropLast()).makeIterator()
        while let byte = iterator.next() {
            guard byte == UInt8(ascii: "\\") else {
                bytes.append(byte)
                continue
            }
            guard let next = iterator.next() else { return nil }
            switch next {
            case UInt8(ascii: "t"): bytes.append(9)
            case UInt8(ascii: "n"): bytes.append(10)
            case UInt8(ascii: "r"): bytes.append(13)
            case UInt8(ascii: "a"): bytes.append(7)
            case UInt8(ascii: "b"): bytes.append(8)
            case UInt8(ascii: "f"): bytes.append(12)
            case UInt8(ascii: "v"): bytes.append(11)
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var value = Int(next - UInt8(ascii: "0"))
                for _ in 0..<2 {
                    guard let digit = iterator.next(), (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(digit) else {
                        return nil
                    }
                    value = value * 8 + Int(digit - UInt8(ascii: "0"))
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
            default: bytes.append(next)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
