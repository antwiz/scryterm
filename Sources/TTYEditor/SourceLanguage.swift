import Foundation

/// What the highlighter needs to know about a language: how its comments
/// and strings are written, and which words are its own.
///
/// A table rather than a grammar. The editor is for reading and touching up
/// what an agent wrote, beside it, and a scanner that knows comments,
/// strings, numbers and keywords colours most code correctly for a fraction
/// of what parsing it would cost; the rare construct it misreads stays
/// readable, because nothing but colour depends on it.
public struct SourceLanguage: Equatable, Sendable {
    public struct Delimited: Equatable, Sendable {
        public let open: String
        public let close: String
        /// Whether a backslash escapes the next character.
        public let escapes: Bool
        /// Whether it may run past the end of a line.
        public let multiline: Bool

        public init(_ open: String, _ close: String, escapes: Bool = true, multiline: Bool = false) {
            self.open = open
            self.close = close
            self.escapes = escapes
            self.multiline = multiline
        }
    }

    public enum Family: Equatable, Sendable {
        case code
        case markdown
        /// Keys are what matter: JSON, YAML, TOML.
        case data
        case markup
    }

    public let name: String
    public let family: Family
    public let lineComments: [String]
    public let blockComments: [Delimited]
    /// Longest opener first, so `"""` is not read as an empty string.
    public let strings: [Delimited]
    public let keywords: Set<String>
    public let literals: Set<String>
    /// Whether a capitalised word is a type, as it is in Swift or Go.
    public let capitalisedAreTypes: Bool
    /// `@Attribute`, `#if`, `$VAR`: a sigil and the word after it.
    public let sigils: Set<Character>
    /// Whether a comment marker counts only at a word boundary, as `#` does
    /// in a shell: `a#b` is one word.
    public let commentNeedsSpace: Bool

    public init(
        name: String, family: Family = .code, lineComments: [String] = [], blockComments: [Delimited] = [],
        strings: [Delimited] = [], keywords: Set<String> = [], literals: Set<String> = [],
        capitalisedAreTypes: Bool = false, sigils: Set<Character> = [], commentNeedsSpace: Bool = false
    ) {
        self.name = name
        self.family = family
        self.lineComments = lineComments
        self.blockComments = blockComments
        self.strings = strings
        self.keywords = keywords
        self.literals = literals
        self.capitalisedAreTypes = capitalisedAreTypes
        self.sigils = sigils
        self.commentNeedsSpace = commentNeedsSpace
    }

    public var isMarkdown: Bool { family == .markdown }

    /// The language for a file, by its name. Plain text when nothing fits.
    public static func detect(fileName: String) -> SourceLanguage {
        let name = (fileName as NSString).lastPathComponent
        let lower = name.lowercased()
        if let exact = byName[lower] { return exact }
        let ext = (lower as NSString).pathExtension
        return byExtension[ext] ?? .plain
    }

    /// A language named in a Markdown fence: ```swift, ```ts, ```sh.
    public static func named(_ hint: String) -> SourceLanguage? {
        let key = hint.lowercased().trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        return byExtension[key] ?? fenceNames[key]
    }

    public static let plain = SourceLanguage(name: "Plain Text")

    // MARK: - The table

    private static let cStrings = [Delimited("\"", "\""), Delimited("'", "'")]
    private static let cBlock = [Delimited("/*", "*/", escapes: false, multiline: true)]

    static let swift = SourceLanguage(
        name: "Swift", lineComments: ["//"], blockComments: cBlock,
        strings: [Delimited("\"\"\"", "\"\"\"", multiline: true), Delimited("\"", "\"")],
        keywords: [
            "actor", "any", "as", "associatedtype", "async", "await", "break", "case", "catch", "class",
            "consume", "continue", "convenience", "default", "defer", "deinit", "didSet", "do", "dynamic",
            "else", "enum", "extension", "fallthrough", "fileprivate", "final", "for", "func", "get", "guard",
            "if", "import", "in", "indirect", "init", "inout", "internal", "is", "isolated", "lazy", "let",
            "mutating", "nonisolated", "nonmutating", "open", "operator", "optional", "override", "package",
            "precedencegroup", "private", "protocol", "public", "repeat", "required", "rethrows", "return",
            "self", "Self", "set", "some", "static", "struct", "subscript", "super", "switch", "throw", "throws",
            "try", "typealias", "unowned", "var", "weak", "where", "while", "willSet",
        ],
        literals: ["true", "false", "nil"], capitalisedAreTypes: true, sigils: ["@", "#"])

    static let cFamily = SourceLanguage(
        name: "C", lineComments: ["//"], blockComments: cBlock, strings: cStrings,
        keywords: [
            "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum",
            "extern", "float", "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return",
            "short", "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void",
            "volatile", "while", "bool", "class", "namespace", "template", "typename", "public", "private",
            "protected", "virtual", "override", "new", "delete", "this", "using", "constexpr", "noexcept",
            "nullptr", "try", "catch", "throw", "operator", "friend", "explicit", "mutable", "static_cast",
            "dynamic_cast", "reinterpret_cast", "const_cast", "self", "super", "id", "instancetype",
        ],
        literals: ["true", "false", "NULL", "nullptr", "nil", "YES", "NO"], capitalisedAreTypes: true,
        sigils: ["#", "@"])

    static let javascript = SourceLanguage(
        name: "JavaScript", lineComments: ["//"], blockComments: cBlock,
        strings: [Delimited("`", "`", multiline: true), Delimited("\"", "\""), Delimited("'", "'")],
        keywords: [
            "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
            "delete", "do", "else", "export", "extends", "finally", "for", "from", "function", "get", "if",
            "import", "in", "instanceof", "let", "new", "of", "return", "set", "static", "super", "switch",
            "this", "throw", "try", "typeof", "var", "void", "while", "with", "yield", "as", "type",
            "interface", "enum", "implements", "private", "protected", "public", "readonly", "declare",
            "namespace", "abstract", "keyof", "satisfies", "infer", "is",
        ],
        literals: ["true", "false", "null", "undefined", "NaN", "Infinity"], capitalisedAreTypes: true,
        sigils: ["@"])

    static let python = SourceLanguage(
        name: "Python", lineComments: ["#"],
        strings: [
            Delimited("\"\"\"", "\"\"\"", multiline: true), Delimited("'''", "'''", multiline: true),
            Delimited("\"", "\""), Delimited("'", "'"),
        ],
        keywords: [
            "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif", "else",
            "except", "finally", "for", "from", "global", "if", "import", "in", "is", "lambda", "match",
            "case", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield",
            "self", "cls",
        ],
        literals: ["True", "False", "None"], capitalisedAreTypes: true, sigils: ["@"])

    static let go = SourceLanguage(
        name: "Go", lineComments: ["//"], blockComments: cBlock,
        strings: [Delimited("`", "`", escapes: false, multiline: true), Delimited("\"", "\""), Delimited("'", "'")],
        keywords: [
            "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough", "for",
            "func", "go", "goto", "if", "import", "interface", "map", "package", "range", "return", "select",
            "struct", "switch", "type", "var", "any", "error", "string", "int", "int64", "int32", "uint",
            "uint64", "byte", "rune", "bool", "float64", "float32",
        ],
        literals: ["true", "false", "nil", "iota"], capitalisedAreTypes: true)

    static let rust = SourceLanguage(
        name: "Rust", lineComments: ["//"], blockComments: cBlock, strings: [Delimited("\"", "\"")],
        keywords: [
            "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
            "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub", "ref",
            "return", "self", "Self", "static", "struct", "super", "trait", "type", "unsafe", "use", "where",
            "while", "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "usize", "isize", "f32", "f64",
            "bool", "char", "str",
        ],
        literals: ["true", "false", "None", "Some", "Ok", "Err"], capitalisedAreTypes: true, sigils: ["#"])

    static let jvm = SourceLanguage(
        name: "Java", lineComments: ["//"], blockComments: cBlock,
        strings: [Delimited("\"\"\"", "\"\"\"", multiline: true), Delimited("\"", "\""), Delimited("'", "'")],
        keywords: [
            "abstract", "boolean", "break", "byte", "case", "catch", "char", "class", "const", "continue",
            "default", "do", "double", "else", "enum", "extends", "final", "finally", "float", "for", "if",
            "implements", "import", "instanceof", "int", "interface", "long", "native", "new", "package",
            "private", "protected", "public", "return", "short", "static", "super", "switch", "synchronized",
            "this", "throw", "throws", "try", "void", "volatile", "while", "var", "val", "fun", "object",
            "when", "is", "in", "data", "sealed", "override", "open", "companion", "suspend", "lateinit",
        ],
        literals: ["true", "false", "null"], capitalisedAreTypes: true, sigils: ["@"])

    static let ruby = SourceLanguage(
        name: "Ruby", lineComments: ["#"], strings: cStrings,
        keywords: [
            "alias", "and", "begin", "break", "case", "class", "def", "defined?", "do", "else", "elsif", "end",
            "ensure", "for", "if", "in", "module", "next", "not", "or", "redo", "rescue", "retry", "return",
            "self", "super", "then", "undef", "unless", "until", "when", "while", "yield", "require",
            "attr_reader", "attr_accessor", "private", "protected", "public",
        ],
        literals: ["true", "false", "nil"], capitalisedAreTypes: true, sigils: ["@", ":"])

    static let shell = SourceLanguage(
        name: "Shell", lineComments: ["#"],
        strings: [Delimited("\"", "\"", multiline: true), Delimited("'", "'", escapes: false, multiline: true)],
        keywords: [
            "if", "then", "else", "elif", "fi", "case", "esac", "for", "while", "until", "do", "done", "in",
            "function", "return", "local", "export", "readonly", "declare", "typeset", "unset", "set",
            "source", "alias", "exit", "shift", "trap", "eval", "exec", "echo", "printf", "cd", "test",
        ],
        literals: ["true", "false"], sigils: ["$"], commentNeedsSpace: true)

    static let json = SourceLanguage(
        name: "JSON", family: .data, lineComments: ["//"], blockComments: cBlock, strings: [Delimited("\"", "\"")],
        literals: ["true", "false", "null"])

    static let yaml = SourceLanguage(
        name: "YAML", family: .data, lineComments: ["#"], strings: cStrings,
        literals: ["true", "false", "null", "yes", "no", "on", "off", "~"], commentNeedsSpace: true)

    static let toml = SourceLanguage(
        name: "TOML", family: .data, lineComments: ["#"],
        strings: [
            Delimited("\"\"\"", "\"\"\"", multiline: true), Delimited("'''", "'''", escapes: false, multiline: true),
            Delimited("\"", "\""), Delimited("'", "'", escapes: false),
        ],
        literals: ["true", "false"])

    static let markup = SourceLanguage(
        name: "HTML", family: .markup,
        blockComments: [Delimited("<!--", "-->", escapes: false, multiline: true)],
        strings: [Delimited("\"", "\"", escapes: false), Delimited("'", "'", escapes: false)])

    static let css = SourceLanguage(
        name: "CSS", lineComments: ["//"], blockComments: cBlock, strings: cStrings,
        keywords: [
            "important", "media", "import", "supports", "keyframes", "font-face", "root", "hover", "focus",
            "active", "before", "after",
        ],
        sigils: ["@", "$", "-"])

    static let sql = SourceLanguage(
        name: "SQL", lineComments: ["--"], blockComments: cBlock, strings: [Delimited("'", "'")],
        keywords: Set(
            [
                "select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create",
                "table", "drop", "alter", "add", "index", "join", "left", "right", "inner", "outer", "on", "as",
                "and", "or", "not", "null", "is", "in", "group", "by", "order", "having", "limit", "offset",
                "primary", "key", "foreign", "references", "default", "unique", "distinct", "union", "case",
                "when", "then", "else", "end", "begin", "commit", "rollback", "with", "returning",
            ].flatMap { [$0, $0.uppercased()] }),
        literals: ["true", "false", "TRUE", "FALSE"])

    static let lua = SourceLanguage(
        name: "Lua", lineComments: ["--"], blockComments: [Delimited("--[[", "]]", escapes: false, multiline: true)],
        strings: cStrings,
        keywords: [
            "and", "break", "do", "else", "elseif", "end", "for", "function", "goto", "if", "in", "local", "not",
            "or", "repeat", "return", "then", "until", "while",
        ],
        literals: ["true", "false", "nil"])

    static let zig = SourceLanguage(
        name: "Zig", lineComments: ["//"], strings: cStrings,
        keywords: [
            "const", "var", "fn", "pub", "return", "if", "else", "while", "for", "switch", "struct", "enum",
            "union", "error", "try", "catch", "defer", "errdefer", "comptime", "inline", "export", "extern",
            "test", "break", "continue", "orelse", "and", "or", "usingnamespace", "anytype", "void", "bool",
            "u8", "u16", "u32", "u64", "usize", "i32", "i64", "f32", "f64",
        ],
        literals: ["true", "false", "null", "undefined"], capitalisedAreTypes: true, sigils: ["@"])

    static let makefile = SourceLanguage(
        name: "Makefile", lineComments: ["#"], strings: cStrings,
        keywords: ["include", "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "define", "endef", "export"],
        sigils: ["$"], commentNeedsSpace: true)

    static let markdown = SourceLanguage(name: "Markdown", family: .markdown)

    private static func named(_ language: SourceLanguage, _ name: String) -> SourceLanguage {
        SourceLanguage(
            name: name, family: language.family, lineComments: language.lineComments,
            blockComments: language.blockComments, strings: language.strings, keywords: language.keywords,
            literals: language.literals, capitalisedAreTypes: language.capitalisedAreTypes,
            sigils: language.sigils, commentNeedsSpace: language.commentNeedsSpace)
    }

    private static let byExtension: [String: SourceLanguage] = {
        var table: [String: SourceLanguage] = [:]
        func add(_ language: SourceLanguage, _ extensions: [String]) {
            for ext in extensions { table[ext] = language }
        }
        add(swift, ["swift"])
        add(cFamily, ["c", "h"])
        add(named(cFamily, "C++"), ["cc", "cpp", "cxx", "hpp", "hh", "hxx"])
        add(named(cFamily, "Objective-C"), ["m", "mm"])
        add(named(cFamily, "Metal"), ["metal"])
        add(javascript, ["js", "jsx", "mjs", "cjs"])
        add(named(javascript, "TypeScript"), ["ts", "tsx", "mts", "cts"])
        add(python, ["py", "pyi"])
        add(go, ["go"])
        add(rust, ["rs"])
        add(jvm, ["java"])
        add(named(jvm, "Kotlin"), ["kt", "kts"])
        add(ruby, ["rb", "rake", "gemspec"])
        add(shell, ["sh", "bash", "zsh", "fish", "ksh", "command"])
        add(json, ["json", "jsonc", "jsonl", "json5"])
        add(yaml, ["yaml", "yml"])
        add(toml, ["toml"])
        add(markup, ["html", "htm", "xml", "plist", "svg", "xib", "storyboard", "entitlements"])
        add(css, ["css", "scss", "sass", "less"])
        add(sql, ["sql"])
        add(lua, ["lua"])
        add(zig, ["zig", "zon"])
        add(makefile, ["mk", "make"])
        add(markdown, ["md", "markdown", "mdx", "mdown"])
        return table
    }()

    private static let byName: [String: SourceLanguage] = [
        "makefile": makefile, "gnumakefile": makefile, "dockerfile": named(shell, "Dockerfile"),
        ".zshrc": shell, ".zshenv": shell, ".zprofile": shell, ".bashrc": shell, ".bash_profile": shell,
        ".profile": shell, ".gitignore": named(shell, "Git Ignore"), ".env": shell,
        "gemfile": ruby, "rakefile": ruby, "package.swift": swift, ".swift-format": json,
    ]

    private static let fenceNames: [String: SourceLanguage] = [
        "javascript": javascript, "typescript": named(javascript, "TypeScript"), "python": python,
        "shell": shell, "console": shell, "bash": shell, "zsh": shell, "golang": go, "rust": rust,
        "java": jvm, "kotlin": named(jvm, "Kotlin"), "ruby": ruby, "objc": named(cFamily, "Objective-C"),
        "objective-c": named(cFamily, "Objective-C"), "c++": named(cFamily, "C++"), "html": markup,
        "xml": markup, "markdown": markdown, "dockerfile": named(shell, "Dockerfile"),
    ]
}
