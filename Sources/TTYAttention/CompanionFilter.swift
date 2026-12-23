import Foundation
import TTYVT

/// What a companion pane keeps back: commands that are withheld whole, by
/// what they run or which file they name.
///
/// A rule is words, each a glob (`*`, `?`, `[…]`), matched against the first
/// words of each command in a line -- after `sudo`, `time` and assignments
/// like `NODE_ENV=test` -- so `gh auth token` withholds `gh auth token` and
/// `gh auth token --hostname x`, not `gh pr list`. Options between the
/// words are passed over, so `kubectl get secret` withholds
/// `kubectl -n prod get secret` too. A file rule is a glob
/// matched against every word naming a path: its whole spelling, its name,
/// and each tail of it from a folder down (`.aws/*` names
/// `~/.aws/credentials`).
public struct CompanionRules: Sendable, Equatable {
    /// Commands that set, list or print secrets, or the environment that
    /// holds them.
    public static let builtInCommands: [String] = [
        "export", "setenv", "typeset -*x*", "declare -*x*", "env", "printenv", "set",
        "history", "fc",
        "security find-*-password", "security dump-keychain",
        "gh auth token", "gh auth status --show-token", "gh auth status -t", "glab auth status -t",
        "glab auth status --show-token",
        "op read", "op item get", "pass", "vault read", "vault kv get",
        "aws configure get", "aws configure export-credentials", "aws sts get-session-token",
        "aws ecr get-login-password",
        "gcloud auth print-*", "gcloud auth application-default print-*", "az account get-access-token",
        "kubectl get secret*", "kubectl describe secret*",
        "heroku auth:token", "npm token *", "doppler secrets*", "docker login",
        "gpg --export-secret-*",
    ]

    /// Files whose contents are secrets, wherever they are named: read,
    /// copied, sourced or opened.
    public static let builtInFiles: [String] = [
        ".env", ".env.*", ".envrc", "*.pem", "*.key", "*.p12", "*.pfx", "*.keystore",
        "id_rsa*", "id_dsa*", "id_ecdsa*", "id_ed25519*",
        ".netrc", ".pgpass", ".npmrc", ".pypirc", ".git-credentials",
        ".ssh/*", ".aws/*", ".kube/config", ".docker/config.json", ".gnupg/*",
        "credentials.json", "service-account*.json",
    ]

    public var commands: [String]
    public var files: [String]

    public init(commands: [String] = Self.builtInCommands, files: [String] = Self.builtInFiles) {
        self.commands = commands
        self.files = files
    }

    /// The rules a config file's lines make: each line adds one, and a line
    /// starting with `-` takes one away -- a built-in, or one added above it.
    public init(commandLines: [String], fileLines: [String]) {
        self.init(
            commands: Self.applying(commandLines, to: Self.builtInCommands),
            files: Self.applying(fileLines, to: Self.builtInFiles))
    }

    public static func applying(_ lines: [String], to builtIns: [String]) -> [String] {
        var rules = builtIns
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("-") {
                let removed = normalized(String(line.dropFirst()))
                rules.removeAll { normalized($0) == removed }
            } else if !line.isEmpty, !rules.contains(where: { normalized($0) == normalized(line) }) {
                rules.append(line)
            }
        }
        return rules
    }

    /// A rule with its spacing evened out, for comparing one with another.
    public static func normalized(_ rule: String) -> String {
        rule.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// One command as a companion shares it.
public struct SharedCommand: Sendable, Equatable {
    /// The command, with its line and output redacted -- or, when withheld,
    /// its first word alone and no output.
    public var command: ShellCommand
    /// Why it was withheld, or nil when it was shared.
    public var withheld: String?
}

/// Decides what of a companion's commands an agent may read, and blanks out
/// the secrets in what it may.
///
/// Layers, each catching what the one before misses: a command typed with a
/// leading space, or one the rules name, is withheld whole; a value assigned
/// or printed in a withheld command is remembered and blanked wherever it
/// shows up later; and everything shared has known secret shapes blanked --
/// tokens, private keys, passwords in URLs and arguments, `NAME=value` where
/// the name says secret.
///
/// It keeps accidents from reaching an agent. It is no boundary against one
/// that goes looking: an agent runs as the user and can read what the user
/// can.
public struct CompanionFilter: Sendable {
    public var rules: CompanionRules
    /// The home folder, so `/Users/me/.aws/credentials` and `~/.aws/…` match
    /// the same rule.
    public var home: String?
    /// Values seen in withheld commands, longest first. Never written down.
    public private(set) var remembered: [String] = []

    public static let marker = "[redacted]"
    static let rememberedLimit = 256

    public init(rules: CompanionRules = CompanionRules(), home: String? = NSHomeDirectory()) {
        self.rules = rules
        self.home = home
    }

    /// Filters a pane's commands, oldest first. Remembers what the
    /// withheld ones reveal before redacting any of them, so a token printed
    /// by a later `gh auth token` is blanked in an earlier `curl` too.
    public mutating func share(_ commands: [ShellCommand]) -> [SharedCommand] {
        let verdicts = commands.map { reason(toWithhold: $0.line) }
        for (command, verdict) in zip(commands, verdicts) {
            if verdict != nil {
                remember(assignmentsIn: command.line, secretNamesOnly: false)
                if let output = command.output { remember(valuesIn: output) }
            } else {
                remember(assignmentsIn: command.line, secretNamesOnly: true)
            }
        }
        return zip(commands, verdicts).map { command, verdict in
            var shared = command
            if let verdict {
                shared.line = verdict == Self.privateReason ? "" : Self.firstWord(of: command.line)
                shared.output = nil
                shared.outputTruncated = false
                return SharedCommand(command: shared, withheld: verdict)
            }
            shared.line = redact(command.line, isLine: true)
            shared.output = command.output.map { redact($0) }
            return SharedCommand(command: shared, withheld: nil)
        }
    }

    static let privateReason = "typed with a leading space"

    /// Why a command line is withheld, or nil when it may be shared.
    public func reason(toWithhold line: String) -> String? {
        if line.first?.isWhitespace == true { return Self.privateReason }
        if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "the shell did not say what ran"
        }
        let (segments, complete) = Self.commandLines(in: line)
        guard complete else { return "runs commands inside commands too deep to read" }
        for words in segments {
            // `TOKEN=…` on its own sets a shell variable: an export without
            // the word.
            if words.allSatisfy({ ShellWords.assignment($0) != nil }) { return "assigns a variable" }
            if let variable = words.lazy.compactMap(Self.secretVariable(in:)).first {
                return "expands $\(variable)"
            }
            for command in Self.commands(in: words) {
                if let rule = rules.commands.first(where: { Self.matches(rule: $0, command) }) {
                    return "matches `\(rule)`"
                }
            }
            for word in words {
                let path = ShellWords.path(in: word, home: home)
                if let rule = rules.files.first(where: { Self.matches(file: $0, path) }) {
                    return "names a file matching `\(rule)`"
                }
            }
        }
        return nil
    }

    // MARK: - Matching

    /// Words a command is introduced by that are not the command.
    static let wrappers: Set<String> = [
        "sudo", "doas", "command", "builtin", "exec", "time", "noglob", "nocorrect", "nohup", "nice",
    ]

    /// A command's own words: wrappers and leading assignments dropped, the
    /// program by its name rather than its path.
    static func commandWords(of words: [String]) -> [String] {
        var rest = words[...]
        while let first = rest.first,
            wrappers.contains(first) || ShellWords.assignment(first) != nil
                || (first.hasPrefix("-") && rest.startIndex != words.startIndex
                    && wrappers.contains(words[rest.startIndex - 1]))
        {
            rest = rest.dropFirst()
        }
        guard let program = rest.first else { return [] }
        return [(program as NSString).lastPathComponent] + rest.dropFirst()
    }

    /// Whether a rule's words are the command's first words, in order.
    /// Options may stand between them, each with a value or without: which
    /// options take one only the program knows, so both are tried.
    static func matches(rule: String, _ command: [String]) -> Bool {
        let patterns = rule.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = patterns.first, let program = command.first, glob(first, program) else { return false }
        // The places in the command the rule could have been read up to.
        var reached: Set<Int> = [1]
        for pattern in patterns.dropFirst() {
            var next: Set<Int> = []
            var frontier = reached
            while let index = frontier.popFirst() {
                guard index < command.count else { continue }
                if glob(pattern, command[index]) { next.insert(index + 1) }
                guard command[index].hasPrefix("-") else { continue }
                for skipped in [index + 1, index + 2] where reached.insert(skipped).inserted {
                    frontier.insert(skipped)
                }
            }
            reached = next
        }
        return !reached.isEmpty
    }

    static func matches(file rule: String, _ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if glob(rule, path) || expands(path, to: rule) { return true }
        // Each tail from a folder down: `.aws/*` names `~/.aws/credentials`.
        var index = path.startIndex
        while let slash = path[index...].firstIndex(of: "/") {
            index = path.index(after: slash)
            guard index < path.endIndex else { break }
            let tail = String(path[index...])
            if glob(rule, tail) || expands(tail, to: rule) { return true }
        }
        return false
    }

    // MARK: - Commands inside commands

    /// The commands a line runs, those it hands to another shell included:
    /// `bash -c 'cat .env'`, `ssh host 'printenv'`, `eval "…"`. Not complete
    /// when they nest past what anyone types: the line is a program's to
    /// choose, and reading one must end.
    static func commandLines(in line: String) -> (segments: [[String]], complete: Bool) {
        var segments: [[String]] = []
        var seen: Set<String> = [line]
        var pending = [line]
        for _ in 0..<5 {
            var inner: [String] = []
            for text in pending {
                let found = ShellWords.segments(of: text)
                segments += found
                for nested in found.flatMap(scripts(in:)) where seen.insert(nested).inserted { inner.append(nested) }
            }
            if inner.isEmpty { return (segments, true) }
            pending = inner
        }
        return (segments, false)
    }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "fish"]
    /// Programs that run the command their later words spell, after options
    /// and a host or a name.
    private static let runners: Set<String> = ["ssh", "xargs", "watch", "su", "parallel"]
    private static let containers: Set<String> = ["docker", "podman", "kubectl"]

    /// What a command may run: itself, and for one that runs another, every
    /// place that one could begin, since where the options and the host end
    /// only the program knows.
    static func commands(in words: [String]) -> [[String]] {
        let own = commandWords(of: words)
        guard let program = own.first else { return [] }
        var found = [own]
        if let start = words.firstIndex(where: wrappers.contains),
            words.dropFirst(start + 1).first?.hasPrefix("-") == true
        {
            // `sudo -u postgres printenv`: the first word left may be the
            // option's value.
            found.append(commandWords(of: Array(own.dropFirst())))
        }
        var from: Int?
        if runners.contains(program) {
            from = 1
        } else if containers.contains(program) {
            from = own.firstIndex(of: "exec").map { $0 + 1 }
        }
        if let from {
            // Not past what anyone types before a command: a line's length is
            // a program's to choose, and every start is read to its end.
            for start in own.indices.dropFirst(from).prefix(32) { found.append(commandWords(of: Array(own[start...]))) }
        }
        return found.filter { !$0.isEmpty }
    }

    /// The command lines a command is given as text.
    static func scripts(in words: [String]) -> [String] {
        var found: [String] = []
        for command in commands(in: words) {
            guard let program = command.first else { continue }
            if program == "eval" { found.append(command.dropFirst().joined(separator: " ")) }
            if shells.contains(program),
                let option = command.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") })
            {
                found += command[(option + 1)...].first { !$0.hasPrefix("-") }.map { [$0] } ?? []
            }
        }
        // One quoted word that is a whole line: `ssh host 'cat .env'`.
        if let program = commandWords(of: words).first, runners.contains(program) {
            found += words.filter { $0.contains(where: \.isWhitespace) }
        }
        return found
    }

    // MARK: - Globs

    /// Whether a word the shell would expand (`.e*`, `~/.aw?/cred*`,
    /// `.en{v,x}`) could name a file `rule` is about. One that begins with a
    /// wildcard names everything, and so nothing in particular; and a lone
    /// `.` before one is as often a regular expression, so that counts only
    /// against a rule that is a plain name.
    static func expands(_ word: String, to rule: String) -> Bool {
        guard let first = rule.first, !"*?[".contains(first) else { return false }
        let pattern = wildcards(in: word)
        let literal = pattern.prefix { $0 != nil }.count
        guard literal < pattern.count, literal > 0 else { return false }
        let plain = !rule.contains(where: { "*?[".contains($0) })
        guard literal > 1 || (pattern[0] == "." && plain) else { return false }
        return overlaps(pattern, wildcards(in: rule))
    }

    /// A glob as its characters, with nil for a run of anything. A set or a
    /// brace list is a run too: near enough to say what it might name.
    private static func wildcards(in glob: String) -> [Character?] {
        var result: [Character?] = []
        var closer: Character?
        for character in glob {
            if let end = closer {
                if character == end { closer = nil }
                continue
            }
            switch character {
            case "*", "?", "[", "{":
                if result.last != .some(nil) { result.append(nil) }
                closer = character == "[" ? "]" : character == "{" ? "}" : nil
            default: result.append(character)
            }
        }
        return result
    }

    /// Whether some name matches both.
    private static func overlaps(_ a: [Character?], _ b: [Character?]) -> Bool {
        // reachable[j]: a's first i and b's first j can be the same text.
        var reachable = [Bool](repeating: false, count: b.count + 1)
        reachable[0] = true
        for j in b.indices where b[j] == nil { reachable[j + 1] = reachable[j] }
        for x in a {
            var next = [Bool](repeating: false, count: b.count + 1)
            if x == nil { next[0] = reachable[0] }
            for (j, y) in b.enumerated() {
                if x == nil || y == nil {
                    next[j + 1] = reachable[j] || (x == nil && (reachable[j + 1] || next[j])) || (y == nil && next[j])
                    if y == nil, reachable[j + 1] { next[j + 1] = true }
                } else {
                    next[j + 1] = x == y && reachable[j]
                }
            }
            reachable = next
        }
        return reachable[b.count]
    }

    static func glob(_ pattern: String, _ text: String) -> Bool {
        fnmatch(pattern, text, 0) == 0
    }

    /// The name of a secret-looking variable a word expands, if any.
    static func secretVariable(in word: String) -> String? {
        var index = word.startIndex
        while let dollar = word[index...].firstIndex(of: "$") {
            var start = word.index(after: dollar)
            if start < word.endIndex, word[start] == "{" { start = word.index(after: start) }
            let name = word[start...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            if !name.isEmpty, isSecretName(String(name)) { return String(name) }
            index = start
        }
        return nil
    }

    /// Whether a name says it holds a secret: `GITHUB_TOKEN`, `apiKey`,
    /// `db.password`, `AWS_SECRET_ACCESS_KEY`. By its parts, so `AUTHOR`
    /// and `KEYBOARD` are not, nor `PWD`, the working directory.
    public static func isSecretName(_ name: String) -> Bool {
        let parts = nameParts(name)
        let secret: Set<String> = [
            "TOKEN", "TOKENS", "SECRET", "SECRETS", "PASSWORD", "PASSWD", "PASS", "PASSPHRASE",
            "CREDENTIAL", "CREDENTIALS", "APIKEY", "AUTH", "PRIVATEKEY", "KEY",
        ]
        return parts.contains { secret.contains($0) }
    }

    /// A name cut at underscores, dashes, dots and lower-to-upper turns.
    static func nameParts(_ name: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previousLower = false
        for character in name {
            if character == "_" || character == "-" || character == "." {
                if !current.isEmpty { parts.append(current.uppercased()) }
                current = ""
                previousLower = false
                continue
            }
            if character.isUppercase, previousLower, !current.isEmpty {
                parts.append(current.uppercased())
                current = ""
            }
            current.append(character)
            previousLower = character.isLowercase
        }
        if !current.isEmpty { parts.append(current.uppercased()) }
        return parts
    }

    static func firstWord(of line: String) -> String {
        let words = ShellWords.segments(of: line).first ?? []
        return commandWords(of: words).first ?? ""
    }

    // MARK: - Remembering

    /// Assigned values (`NAME=value`, `setenv NAME value`) in a line; with
    /// `secretNamesOnly`, only those whose name says secret.
    mutating func remember(assignmentsIn line: String, secretNamesOnly: Bool) {
        for words in Self.commandLines(in: line).segments {
            for (index, word) in words.enumerated() {
                if let (name, value) = ShellWords.assignment(word),
                    !secretNamesOnly || Self.isSecretName(name)
                {
                    remember(value)
                } else if !secretNamesOnly, index >= 2, words[index - 2] == "setenv" {
                    remember(word)
                }
            }
        }
    }

    /// What a withheld command printed: a `NAME=value` line's value, or a
    /// line that is one long word -- a token, a password.
    mutating func remember(valuesIn output: String) {
        for line in output.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if let equals = text.firstIndex(of: "="),
                Self.isSecretName(String(text[..<equals]).trimmingCharacters(in: .whitespaces))
            {
                var value = text[text.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                if let first = value.first, first == "\"" || first == "'", value.last == first, value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                }
                remember(value)
            } else if !text.contains("="), !text.contains(where: \.isWhitespace), text.count >= 8 {
                remember(text)
            }
        }
    }

    mutating func remember(_ value: String) {
        // Short values are words, numbers, booleans: blanking them would blank
        // half the output and hide nothing.
        // Nor is a path, which `printenv HOME` or `export JAVA_HOME=…` would
        // otherwise blank from every listing after; nor an expansion, which
        // is the shell's text, not a value.
        guard value.count >= 6, !value.contains("$"), !value.hasPrefix("/"), !value.hasPrefix("~"),
            !remembered.contains(value)
        else { return }
        remembered.append(value)
        remembered.sort { $0.count > $1.count }
        if remembered.count > Self.rememberedLimit { remembered.removeLast(remembered.count - Self.rememberedLimit) }
    }

    // MARK: - Redacting

    /// Text with every remembered value and known secret shape blanked.
    /// `isLine` adds what only means a secret on a command line: `-p` run
    /// into its value, as `mysql -psecret` takes it; in output, `-pthread`.
    public func redact(_ text: String, isLine: Bool = false) -> String {
        var result = text
        for value in remembered { result = result.replacingOccurrences(of: value, with: Self.marker) }
        for pattern in Self.patterns + (isLine ? Self.linePatterns : []) {
            result = pattern.expression.stringByReplacingMatches(
                in: result, range: NSRange(result.startIndex..., in: result), withTemplate: pattern.template)
        }
        return Self.redactSecretAssignments(in: result)
    }

    struct Pattern: @unchecked Sendable {
        let expression: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String = CompanionFilter.marker, options: NSRegularExpression.Options = [])
        {
            // The patterns are constants; one that does not compile is a bug
            // the tests catch at once.
            expression = try! NSRegularExpression(pattern: pattern, options: options)
            self.template = template
        }
    }

    static let patterns: [Pattern] = [
        Pattern(
            #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----[\s\S]*?(-----END [A-Z0-9 ]*PRIVATE KEY( BLOCK)?-----|\z)"#,
            "[redacted private key]"),
        // Tokens by the shape their issuers give them.
        Pattern(#"\b(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"#),
        Pattern(#"\bglpat-[A-Za-z0-9_\-]{20,}"#),
        Pattern(#"\bsk-ant-[A-Za-z0-9_\-]{20,}"#),
        Pattern(#"\bsk-[A-Za-z0-9_\-]{20,}"#),
        Pattern(#"\b(sk|rk|pk)_(live|test)_[A-Za-z0-9]{16,}"#),
        Pattern(#"\b(AKIA|ASIA)[A-Z0-9]{16}\b"#),
        Pattern(#"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#),
        Pattern(#"\bAIza[0-9A-Za-z_\-]{35,}"#),
        Pattern(#"\bnpm_[A-Za-z0-9]{36}\b"#),
        Pattern(#"\bhf_[A-Za-z0-9]{30,}\b"#),
        Pattern(#"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),
        // A password in a URL keeps the user and host, which say where.
        Pattern(#"\b([a-zA-Z][a-zA-Z0-9+.\-]*://[^\s/:@]+):([^\s/@]+)@"#, "$1:\(CompanionFilter.marker)@"),
        Pattern(
            #"\b((?:proxy-)?authorization:\s*(?:bearer|basic|token|digest)?\s*)\S+"#, "$1\(CompanionFilter.marker)",
            options: [.caseInsensitive]),
        Pattern(#"\b(x-api-key:\s*)\S+"#, "$1\(CompanionFilter.marker)", options: [.caseInsensitive]),
        // Passwords and tokens given as arguments.
        Pattern(
            #"(--(?:password|passwd|pass|token|secret|api-key|apikey|auth-token|access-token|client-secret)(?:=|\s+))("[^"]*"|'[^']*'|\S+)"#,
            "$1\(CompanionFilter.marker)", options: [.caseInsensitive]),
    ]

    static let linePatterns: [Pattern] = [
        Pattern(#"(?<=\s)(-p)(?=[^\s-])\S+"#, "$1\(CompanionFilter.marker)"),
        // `sshpass -p secret`, where the value is a word of its own.
        Pattern(#"(\bsshpass\s+(?:-\S+\s+)*?-p\s+)("[^"]*"|'[^']*'|\S+)"#, "$1\(CompanionFilter.marker)"),
        // `curl -u user:secret` keeps the user, which says who.
        Pattern(
            #"(\bcurl\b[^\n|;&]*?\s(?:-[a-zA-Z]*[uU]|--user|--proxy-user)(?:=|\s*)["']?[^\s:"'-][^\s:"']*:)([^\s"']+)"#,
            "$1\(CompanionFilter.marker)"),
    ]

    /// `NAME=value`, `name: value` and `"name": "value"` where the name says
    /// secret. Found loosely and kept by the name's parts, so `AUTHOR=` and
    /// `author:` in a log go through.
    static func redactSecretAssignments(in text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        var result = text
        for match in assignmentPattern.matches(in: text, range: range).reversed() {
            guard let name = Range(match.range(at: 1), in: text), isSecretName(String(text[name])),
                let value = Range(match.range(at: 3), in: result)
            else { continue }
            let raw = result[value]
            // Already blanked, or empty: nothing to hide.
            if raw.contains(marker) || raw.hasPrefix("[redacted") || raw == "\"\"" || raw == "''" { continue }
            let quote = raw.first == "\"" || raw.first == "'" ? String(raw.first!) : ""
            result.replaceSubrange(value, with: quote + marker + quote)
        }
        return result
    }

    static let assignmentPattern = try! NSRegularExpression(
        pattern: #"([A-Za-z_][A-Za-z0-9_.\-]*)(["']?)[ \t]*[=:][ \t]*("[^"\n]*"|'[^'\n]*'|[^\s,;}\]]+)"#)
}

/// Splitting a shell line into commands and words, closely enough to find
/// what runs and what it names. Not a shell: it gets quotes, escapes and
/// the separators between commands right, and leaves expansions as text.
enum ShellWords {
    /// The words of each command in a line: split at `;`, `&`, `|`,
    /// newlines, parentheses, backquotes and `$(`, outside quotes. Double
    /// quotes do not stop a substitution from running, so one inside them is
    /// commands too, listed after the command it is part of; single quotes
    /// do, and are text throughout.
    static func segments(of line: String) -> [[String]] {
        /// What is being read: the line, or a substitution in double quotes.
        struct Level {
            /// What ends a substitution; nil for the line itself.
            var closer: Character?
            /// Where the command being read began among all of them.
            var order: Int
            var words: [String] = []
            var word = ""
            var inWord = false
            /// Parentheses opened inside a `$(`, whose own must close first.
            var depth = 0

            mutating func endWord() {
                if inWord { words.append(word) }
                word = ""
                inWord = false
            }
        }

        // Numbered as they begin and put in order once, at the end: a
        // substitution ends before the command it is part of does.
        var segments: [(order: Int, words: [String])] = []
        var started = 0
        var level = Level(order: 0)
        // The levels around this one, each inside double quotes. A list, not
        // recursion: the line is a program's to choose, however deep.
        var outer: [Level] = []
        var quote: Character?
        var escaped = false

        func endSegment() {
            level.endWord()
            if !level.words.isEmpty { segments.append((level.order, level.words)) }
            level.words = []
            started += 1
            level.order = started
        }
        func open(until closer: Character) {
            outer.append(level)
            started += 1
            level = Level(closer: closer, order: started)
            quote = nil
        }
        func close() {
            endSegment()
            level = outer.removeLast()
            quote = "\""
        }

        var characters = Array(line)[...]
        while let character = characters.popFirst() {
            if escaped {
                level.word.append(character)
                level.inWord = true
                escaped = false
                continue
            }
            if let delimiter = quote {
                if character == delimiter {
                    quote = nil
                } else if delimiter == "'" {
                    level.word.append(character)
                } else if character == "\\" {
                    escaped = true
                } else if character == "`" {
                    open(until: "`")
                } else if character == "$", characters.first == "(" {
                    characters = characters.dropFirst()
                    open(until: ")")
                } else {
                    level.word.append(character)
                }
                continue
            }
            if character == level.closer, level.depth == 0 {
                close()
                continue
            }
            switch character {
            case "\\":
                escaped = true
                level.inWord = true
            case "\"", "'":
                quote = character
                level.inWord = true
            case " ", "\t":
                level.endWord()
            case "(":
                level.depth += 1
                endSegment()
            case ")":
                level.depth = max(0, level.depth - 1)
                endSegment()
            case ";", "&", "|", "\n", "`":
                endSegment()
            case "$" where characters.first == "(":
                // Its parenthesis is the next character, and is counted there.
                endSegment()
            case "<", ">":
                // A redirection's target is a word of its own: `<.env`.
                level.endWord()
            default:
                if character.isNumber, characters.first == ">", !level.inWord {
                    continue
                }
                level.word.append(character)
                level.inWord = true
            }
        }
        // A line cut short still names what it had begun.
        while !outer.isEmpty { close() }
        endSegment()
        return segments.sorted { $0.order < $1.order }.map(\.words)
    }

    /// `NAME=value` as a name and a value, when the word is one.
    static func assignment(_ word: String) -> (name: String, value: String)? {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return nil }
        let name = word[..<equals]
        guard let first = name.first, first.isLetter || first == "_",
            name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" })
        else { return nil }
        return (String(name), String(word[word.index(after: equals)...]))
    }

    /// The path a word names, if it names one: an option's value
    /// (`--env-file=.env`), with `$HOME` and the home folder spelled `~`.
    static func path(in word: String, home: String?) -> String {
        var path = word
        if path.hasPrefix("-"), let equals = path.firstIndex(of: "=") {
            path = String(path[path.index(after: equals)...])
        }
        for spelling in ["${HOME}", "$HOME"] where path.hasPrefix(spelling) {
            path = "~" + path.dropFirst(spelling.count)
        }
        if let home, !home.isEmpty, path == home || path.hasPrefix(home + "/") {
            path = "~" + path.dropFirst(home.count)
        }
        return path
    }
}
