import Foundation

/// Parses the CSS subset themes are written in.
///
/// Deliberately a subset: compound selectors only (element, `.class`,
/// `:state`), no combinators, no nesting, and one media query, for day and
/// night. What is accepted is valid CSS, so every editor highlights a theme correctly without being
/// told what it is.
public enum StyleSheetParser {
    public static func parse(_ source: String, file: String = "<input>") throws -> StyleSheet {
        var tokenizer = Tokenizer(source: Array(source.utf8), file: file)
        let tokens = try tokenizer.tokenize()
        var parser = Parser(tokens: tokens, file: file)
        return try parser.parseSheet()
    }
}

// MARK: - Tokens

struct Token {
    enum Kind: Equatable {
        case ident(String)
        case hash(String)
        case number(Double)
        case string(String)
        case atKeyword(String)
        case delim(UInt8)
        case whitespace
        case eof
    }

    let kind: Kind
    /// Line and column only. The file is the same for every token, and
    /// carrying its name per token cost a retain and release each -- the
    /// largest single overhead in parsing a theme.
    let line: Int
    let column: Int
}

extension UInt8 {
    fileprivate var isDigit: Bool { self >= 0x30 && self <= 0x39 }
    fileprivate var isLetter: Bool { (self >= 0x41 && self <= 0x5A) || (self >= 0x61 && self <= 0x7A) }
    fileprivate var isWhitespace: Bool { self == 0x20 || self == 0x09 || self == 0x0A || self == 0x0D || self == 0x0C }
    /// Non-ASCII bytes are allowed in identifiers, so a theme can name a
    /// variable in any script.
    fileprivate var isIdentStart: Bool { isLetter || self == UInt8(ascii: "_") || self >= 0x80 }
    fileprivate var isIdentBody: Bool { isIdentStart || isDigit || self == UInt8(ascii: "-") }
}

struct Tokenizer {
    let source: [UInt8]
    let file: String
    private var index = 0
    private var line = 1
    private var column = 1

    init(source: [UInt8], file: String) {
        self.source = source
        self.file = file
    }

    private var location: SourceLocation {
        SourceLocation(file: file, line: line, column: column)
    }

    private var position: (line: Int, column: Int) { (line, column) }

    private func token(_ kind: Token.Kind, at start: (line: Int, column: Int)) -> Token {
        Token(kind: kind, line: start.line, column: start.column)
    }

    private func peek(_ offset: Int = 0) -> UInt8? {
        let position = index + offset
        return position < source.count ? source[position] : nil
    }

    private mutating func advance() {
        if source[index] == 0x0A {
            line += 1
            column = 1
        } else {
            column += 1
        }
        index += 1
    }

    mutating func tokenize() throws -> [Token] {
        var tokens: [Token] = []
        tokens.reserveCapacity(source.count / 3)

        while let byte = peek() {
            let start = position

            // Whitespace and comments collapse to a single token, which only
            // selectors care about: `tab:active` and `tab :active` differ.
            if byte.isWhitespace || (byte == UInt8(ascii: "/") && peek(1) == UInt8(ascii: "*")) {
                try skipTrivia()
                if tokens.last?.kind != .whitespace {
                    tokens.append(token(.whitespace, at: start))
                }
                continue
            }

            if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                tokens.append(token(.string(try readString(quote: byte)), at: start))
                continue
            }

            if byte == UInt8(ascii: "#") {
                advance()
                tokens.append(token(.hash(readWhile { $0.isIdentBody }), at: start))
                continue
            }

            if byte == UInt8(ascii: "@") {
                advance()
                tokens.append(token(.atKeyword(readWhile { $0.isIdentBody }), at: start))
                continue
            }

            if startsNumber() {
                tokens.append(token(.number(readNumber()), at: start))
                continue
            }

            if startsIdent() {
                tokens.append(token(.ident(readWhile { $0.isIdentBody }), at: start))
                continue
            }

            advance()
            tokens.append(token(.delim(byte), at: start))
        }

        tokens.append(token(.eof, at: position))
        return tokens
    }

    private mutating func skipTrivia() throws {
        while let byte = peek() {
            if byte.isWhitespace {
                advance()
            } else if byte == UInt8(ascii: "/"), peek(1) == UInt8(ascii: "*") {
                let start = location
                advance()
                advance()
                var closed = false
                while let next = peek() {
                    if next == UInt8(ascii: "*"), peek(1) == UInt8(ascii: "/") {
                        advance()
                        advance()
                        closed = true
                        break
                    }
                    advance()
                }
                guard closed else { throw StyleSheetError("unterminated comment", at: start) }
            } else {
                return
            }
        }
    }

    private func startsIdent() -> Bool {
        guard let byte = peek() else { return false }
        if byte.isIdentStart { return true }
        // `--neon` and `-moz-thing` are identifiers; `-2` is a number.
        if byte == UInt8(ascii: "-"), let next = peek(1) {
            return next.isIdentStart || next == UInt8(ascii: "-")
        }
        return false
    }

    private func startsNumber() -> Bool {
        guard let byte = peek() else { return false }
        if byte.isDigit { return true }
        if byte == UInt8(ascii: "."), peek(1)?.isDigit == true { return true }
        if byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") {
            if peek(1)?.isDigit == true { return true }
            if peek(1) == UInt8(ascii: "."), peek(2)?.isDigit == true { return true }
        }
        return false
    }

    private mutating func readWhile(_ predicate: (UInt8) -> Bool) -> String {
        let start = index
        while let byte = peek(), predicate(byte) { advance() }
        return String(decoding: source[start..<index], as: UTF8.self)
    }

    private mutating func readNumber() -> Double {
        let start = index
        if peek() == UInt8(ascii: "-") || peek() == UInt8(ascii: "+") { advance() }
        while peek()?.isDigit == true { advance() }
        if peek() == UInt8(ascii: "."), peek(1)?.isDigit == true {
            advance()
            while peek()?.isDigit == true { advance() }
        }
        let text = String(decoding: source[start..<index], as: UTF8.self)
        // A unit is tolerated and dropped -- every length here is points, and
        // people will type `14px` regardless.
        while let byte = peek(), byte.isLetter || byte == UInt8(ascii: "%") { advance() }
        return Double(text) ?? 0
    }

    private mutating func readString(quote: UInt8) throws -> String {
        let start = location
        advance()
        var bytes: [UInt8] = []
        while let byte = peek() {
            if byte == quote {
                advance()
                return String(decoding: bytes, as: UTF8.self)
            }
            if byte == 0x0A { break }
            if byte == UInt8(ascii: "\\"), let next = peek(1) {
                advance()
                advance()
                bytes.append(next)
                continue
            }
            bytes.append(byte)
            advance()
        }
        throw StyleSheetError("unterminated string", at: start)
    }
}

// MARK: - Parser

struct Parser {
    let tokens: [Token]
    let file: String
    private var index = 0
    /// Set by whatever depends on the appearance, for `StyleSheet.adapts`.
    private var adapts = false

    init(tokens: [Token], file: String) {
        self.tokens = tokens
        self.file = file
    }

    private var current: Token { tokens[index] }

    /// Built on demand -- for a declaration, a rule or an error -- rather than
    /// carried by every token.
    private func location(_ token: Token) -> SourceLocation {
        SourceLocation(file: file, line: token.line, column: token.column)
    }

    private mutating func advance() {
        if index < tokens.count - 1 { index += 1 }
    }

    private mutating func skipWhitespace() {
        while current.kind == .whitespace { advance() }
    }

    private func isDelim(_ character: Character) -> Bool {
        current.kind == .delim(character.asciiValue!)
    }

    private mutating func expect(_ character: Character, _ context: String) throws {
        skipWhitespace()
        guard isDelim(character) else {
            throw StyleSheetError("expected '\(character)' \(context)", at: location(current))
        }
        advance()
    }

    mutating func parseSheet() throws -> StyleSheet {
        var sheet = StyleSheet(
            name: nil, description: nil, imports: [], rules: [], file: file
        )

        while true {
            skipWhitespace()
            if case .eof = current.kind { break }

            if case .atKeyword(let keyword) = current.kind {
                try parseAtRule(keyword, into: &sheet)
                continue
            }
            sheet.rules.append(try parseRule())
        }
        sheet.adapts = adapts
        return sheet
    }

    /// `@media (prefers-color-scheme: light) { … }`, the one query there is:
    /// day and night is the only thing about its surroundings a theme can
    /// answer to.
    private mutating func parseMedia(at start: SourceLocation, into sheet: inout StyleSheet) throws {
        guard let appearance = parseColorScheme() else {
            throw StyleSheetError(
                "@media takes (prefers-color-scheme: light) or (prefers-color-scheme: dark)", at: start
            )
        }
        try expect("{", "to open @media")
        adapts = true
        while true {
            skipWhitespace()
            if isDelim("}") {
                advance()
                return
            }
            if case .eof = current.kind {
                throw StyleSheetError("unclosed @media", at: start)
            }
            if case .atKeyword(let keyword) = current.kind {
                throw StyleSheetError("@\(keyword) does not go inside @media", at: location(current))
            }
            var rule = try parseRule()
            rule.appearance = appearance
            sheet.rules.append(rule)
        }
    }

    /// The query in its parentheses, or nil for any other.
    private mutating func parseColorScheme() -> ThemeAppearance? {
        func take(_ kind: Token.Kind) -> Bool {
            skipWhitespace()
            guard current.kind == kind else { return false }
            advance()
            return true
        }
        guard take(.delim(UInt8(ascii: "("))), take(.ident("prefers-color-scheme")),
            take(.delim(UInt8(ascii: ":")))
        else { return nil }
        skipWhitespace()
        guard case .ident(let word) = current.kind, let appearance = ThemeAppearance(rawValue: word)
        else { return nil }
        advance()
        return take(.delim(UInt8(ascii: ")"))) ? appearance : nil
    }

    /// One side of `light-dark()`. A colour, or a variable that holds one:
    /// CSS allows nothing else there, and what differs otherwise goes in
    /// `@media`.
    private mutating func parseLightDarkSide(property: String) throws -> StyleToken {
        skipWhitespace()
        let start = location(current)
        switch current.kind {
        case .hash, .ident("var"), .ident("light-dark"):
            return try parseValueToken(property: property)
        default:
            throw StyleSheetError("light-dark() takes two colours, light then dark", at: start)
        }
    }

    private mutating func parseAtRule(_ keyword: String, into sheet: inout StyleSheet) throws {
        let start = location(current)
        advance()
        if keyword == "media" { return try parseMedia(at: start, into: &sheet) }
        skipWhitespace()

        guard case .string(let argument) = current.kind else {
            throw StyleSheetError("@\(keyword) needs a quoted argument", at: location(current))
        }
        advance()
        try expect(";", "after @\(keyword)")

        switch keyword {
        case "theme": sheet.name = argument
        case "description": sheet.description = argument
        case "import": sheet.imports.append(argument)
        default:
            throw StyleSheetError("unknown at-rule @\(keyword)", at: start)
        }
    }

    private mutating func parseRule() throws -> Rule {
        let start = location(current)
        let selectors = try parseSelectorList()
        try expect("{", "to open a block")

        var declarations: [Declaration] = []
        while true {
            skipWhitespace()
            if isDelim("}") {
                advance()
                break
            }
            if case .eof = current.kind {
                throw StyleSheetError("unclosed block", at: location(current))
            }
            if isDelim(";") {
                advance()
                continue
            }
            declarations.append(try parseDeclaration())
        }
        return Rule(selectors: selectors, declarations: declarations, location: start)
    }

    private mutating func parseSelectorList() throws -> [StyleSelector] {
        var selectors: [StyleSelector] = []
        while true {
            skipWhitespace()
            selectors.append(try parseSelector())
            skipWhitespace()
            guard isDelim(",") else { break }
            advance()
        }
        return selectors
    }

    private mutating func parseSelector() throws -> StyleSelector {
        let start = location(current)
        var selector = StyleSelector(element: nil, classes: [], states: [], isRoot: false)
        var consumed = false

        if case .ident(let name) = current.kind {
            selector.element = name
            advance()
            consumed = true
        } else if isDelim("*") {
            advance()
            consumed = true
        }

        // Compound parts must touch: whitespace here would be a descendant
        // combinator, which this subset does not have.
        while true {
            if isDelim(".") {
                advance()
                guard case .ident(let name) = current.kind else {
                    throw StyleSheetError("expected a class name after '.'", at: location(current))
                }
                selector.classes.insert(name)
                advance()
                consumed = true
            } else if isDelim(":") {
                advance()
                guard case .ident(let name) = current.kind else {
                    throw StyleSheetError("expected a state after ':'", at: location(current))
                }
                if name == "root" {
                    selector.isRoot = true
                } else {
                    selector.states.insert(name)
                }
                advance()
                consumed = true
            } else {
                break
            }
        }

        guard consumed else {
            throw StyleSheetError("expected a selector", at: start)
        }

        if case .whitespace = current.kind {
            let save = index
            skipWhitespace()
            if case .ident = current.kind {
                throw StyleSheetError(
                    "descendant selectors are not supported; style the element directly",
                    at: location(current)
                )
            }
            index = save
        }
        return selector
    }

    private mutating func parseDeclaration() throws -> Declaration {
        let start = location(current)
        guard case .ident(let property) = current.kind else {
            throw StyleSheetError("expected a property name", at: start)
        }
        advance()
        try expect(":", "after '\(property)'")

        var value: [StyleToken] = []
        var important = false

        while true {
            skipWhitespace()
            if isDelim(";") || isDelim("}") { break }
            if case .eof = current.kind { break }

            if isDelim("!") {
                advance()
                guard case .ident("important") = current.kind else {
                    throw StyleSheetError("expected 'important' after '!'", at: location(current))
                }
                advance()
                important = true
                continue
            }
            value.append(try parseValueToken(property: property))
        }

        guard !value.isEmpty else {
            throw StyleSheetError("'\(property)' has no value", at: start)
        }
        return Declaration(property: property, value: value, important: important, location: start)
    }

    private mutating func parseValueToken(property: String) throws -> StyleToken {
        let token = current
        switch token.kind {
        case .hash(let digits):
            advance()
            guard let color = ThemeColor(hex: digits) else {
                throw StyleSheetError(
                    "'#\(digits)' is not a colour; use #rgb or #rrggbb", at: location(token)
                )
            }
            return .color(color)

        case .number(let number):
            advance()
            return .number(number)

        case .string(let string):
            advance()
            return .string(string)

        case .ident("var"):
            advance()
            guard isDelim("(") else { return .keyword("var") }
            advance()
            skipWhitespace()
            guard case .ident(let name) = current.kind, name.hasPrefix("--") else {
                throw StyleSheetError("var() needs a --custom-property", at: location(current))
            }
            advance()
            skipWhitespace()

            var fallback: [StyleToken]?
            if isDelim(",") {
                advance()
                var tokens: [StyleToken] = []
                while true {
                    skipWhitespace()
                    if isDelim(")") { break }
                    if case .eof = current.kind { break }
                    tokens.append(try parseValueToken(property: property))
                }
                fallback = tokens
            }
            try expect(")", "to close var()")
            return .variable(name: name, fallback: fallback)

        case .ident("light-dark"):
            advance()
            let shape = "in light-dark(), which takes two colours, light then dark"
            try expect("(", shape)
            let light = try parseLightDarkSide(property: property)
            try expect(",", shape)
            let dark = try parseLightDarkSide(property: property)
            try expect(")", shape)
            adapts = true
            return .lightDark(light: light, dark: dark)

        case .ident(let word):
            advance()
            return .keyword(word)

        default:
            throw StyleSheetError("unexpected value in '\(property)'", at: location(token))
        }
    }
}
