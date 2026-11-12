import Foundation

/// A theme for a pane by what it is doing: which host it is connected to,
/// which directory it is in, which program it is running.
///
/// Written in the config file, one per line, first match wins:
///
/// ```
/// theme-rule = host prod-* -> red-alert
/// theme-rule = directory ~/work/payments -> red-alert
/// theme-rule = command psql -> fantasy
/// ```
public struct ThemeRule: Sendable, Equatable {
    public enum Subject: String, Sendable, CaseIterable {
        case host, directory, command
    }

    public let subject: Subject
    /// A shell glob: `*`, `?` and `[…]`.
    public let pattern: String
    /// A theme by name or path, as the `theme` setting takes it.
    public let theme: String

    public init(subject: Subject, pattern: String, theme: String) {
        self.subject = subject
        self.pattern = pattern
        self.theme = theme
    }

    /// Reads `<subject> <pattern> -> <theme>`, or says what is wrong with it.
    public static func parse(_ text: String) -> Result<ThemeRule, ParseError> {
        let halves = text.components(separatedBy: "->")
        guard halves.count == 2 else { return .failure(ParseError("expected `<subject> <pattern> -> <theme>`")) }
        let theme = halves[1].trimmingCharacters(in: .whitespaces)
        let left = halves[0].trimmingCharacters(in: .whitespaces)
        guard let space = left.firstIndex(of: " ") else {
            return .failure(ParseError("expected a subject and a pattern before ->"))
        }
        let word = String(left[..<space]).lowercased()
        let pattern = left[space...].trimmingCharacters(in: .whitespaces)
        guard let subject = Subject(rawValue: word) else {
            let known = Subject.allCases.map(\.rawValue).joined(separator: ", ")
            return .failure(ParseError("unknown subject '\(word)'; known: \(known)"))
        }
        guard !pattern.isEmpty, !theme.isEmpty else {
            return .failure(ParseError("a rule needs a pattern and a theme"))
        }
        return .success(ThemeRule(subject: subject, pattern: pattern, theme: theme))
    }

    public struct ParseError: Error, Equatable {
        public let message: String
        init(_ message: String) { self.message = message }
    }

    /// What a rule is matched against: one pane, now.
    public struct Context: Sendable, Equatable {
        /// The machine the pane is talking to, when it is not this one.
        public var host: String?
        public var directory: String?
        /// The program in the foreground, when it is not the shell.
        public var command: String?

        public init(host: String? = nil, directory: String? = nil, command: String? = nil) {
            self.host = host
            self.directory = directory
            self.command = command
        }
    }

    public func matches(_ context: Context, home: String = NSHomeDirectory()) -> Bool {
        switch subject {
        case .host:
            guard let host = context.host else { return false }
            return Self.glob(pattern.lowercased(), host.lowercased())
        case .command:
            guard let command = context.command else { return false }
            return Self.glob(pattern, command)
        case .directory:
            guard let directory = context.directory else { return false }
            // A directory covers everything inside it: a rule for a project
            // should not stop applying at its first subfolder.
            var expanded = pattern.hasPrefix("~") ? home + pattern.dropFirst() : pattern
            while expanded.count > 1, expanded.hasSuffix("/") { expanded.removeLast() }
            var path = directory
            while true {
                if Self.glob(expanded, path) { return true }
                guard path != "/", let slash = path.lastIndex(of: "/") else { return false }
                path = slash == path.startIndex ? "/" : String(path[..<slash])
            }
        }
    }

    /// The theme the first matching rule names.
    public static func theme(for context: Context, in rules: [ThemeRule]) -> String? {
        rules.first { $0.matches(context) }?.theme
    }

    private static func glob(_ pattern: String, _ text: String) -> Bool {
        fnmatch(pattern, text, 0) == 0
    }
}
