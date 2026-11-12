import Foundation
import TTYVT

/// Finding a URL in a row of terminal text, and deciding whether to open it.
///
/// A program can mark a link with OSC 8, and that wins wherever it is
/// present. Most output just prints URLs, so the row's text is searched too.
public enum Links {
    public struct Match: Equatable, Sendable {
        public let url: URL
        /// The cells the link covers, for highlighting it.
        public let columns: ClosedRange<Int>
    }

    /// The URL covering `column` in `row`, if there is one.
    public static func detect(in row: [Terminal.CellText], at column: Int) -> Match? {
        // The row as one string, remembering the column each piece came from.
        // UTF-16 offsets, because that is what NSRegularExpression reports.
        var text = ""
        var columnAtOffset: [Int] = []
        for (index, cell) in row.enumerated() {
            let piece: String
            switch cell {
            case .text(let value): piece = value
            // A blank cell ends a URL; a wide character's tail is no character.
            case .blank: piece = " "
            case .wideTail: continue
            }
            text += piece
            columnAtOffset += Array(repeating: index, count: piece.utf16.count)
        }

        let range = NSRange(text.startIndex..., in: text)
        for found in pattern.matches(in: text, range: range) {
            guard let span = Range(found.range, in: text) else { continue }
            let trimmed = trim(String(text[span]))
            let start = found.range.location
            let end = start + trimmed.utf16.count - 1
            guard end >= start, end < columnAtOffset.count else { continue }
            let columns = columnAtOffset[start]...columnAtOffset[end]
            guard columns.contains(column), let url = URL(string: trimmed) else { continue }
            return Match(url: url, columns: columns)
        }
        return nil
    }

    /// Whether a link is one a click may open.
    ///
    /// Links come from program output, which anyone can put on screen: a file
    /// listing, a log line, a page fetched with curl. Opening a URL hands it
    /// to whichever app claims its scheme, and some apps act on the URL alone,
    /// so only schemes that open a page, a message or a file are followed.
    public static func isSafeToOpen(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return openableSchemes.contains(scheme)
    }

    static let openableSchemes: Set<String> = ["http", "https", "ftp", "mailto", "file"]

    public enum Opening: Equatable, Sendable {
        case open
        /// Selected in the Finder instead of opened.
        case reveal
    }

    /// How to follow a link that is safe to open at all.
    ///
    /// Opening a file means handing it to its default app, and for some files
    /// that app runs them: an application, a `.command` script, an executable,
    /// a Python file under Python Launcher, a `.webloc` that opens a URL of any
    /// scheme. A file name in program output is no reason to run anything, so
    /// those are shown in the Finder; everything else opens.
    public static func opening(_ url: URL) -> Opening {
        guard url.isFileURL else { return .open }
        if runnableExtensions.contains(url.pathExtension.lowercased()) { return .reveal }
        let values = try? url.resourceValues(forKeys: [.isPackageKey, .isDirectoryKey])
        if values?.isPackage == true { return .reveal }
        if values?.isDirectory != true, FileManager.default.isExecutableFile(atPath: url.path) { return .reveal }
        return .open
    }

    static let runnableExtensions: Set<String> = [
        "app", "command", "tool", "terminal", "workflow", "action", "pkg", "mpkg",
        "sh", "bash", "zsh", "csh", "py", "rb", "pl", "jar",
        "scpt", "scptd", "applescript", "webloc", "inetloc", "fileloc",
    ]

    // Up to the first character that cannot be in a URL as printed: space,
    // quotes, angle brackets and the backtick, which is how URLs are usually
    // delimited in prose and markdown.
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:(?:https?|ftp|file)://|mailto:)[^\s<>"'`]+"#,
        options: [.caseInsensitive]
    )

    /// Drops punctuation that ended the sentence rather than the URL: a
    /// trailing period or comma, or a closing bracket the URL never opened --
    /// "(see https://example.com/a_(b))" keeps its own pair.
    static func trim(_ candidate: String) -> String {
        var url = candidate
        while let last = url.last {
            if ".,;:!?".contains(last) {
                url.removeLast()
            } else if let open = ["]": "[", ")": "(", "}": "{"][String(last)],
                url.filter({ String($0) == open }).count < url.filter({ $0 == last }).count
            {
                url.removeLast()
            } else {
                break
            }
        }
        return url
    }
}
