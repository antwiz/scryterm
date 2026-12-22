import Foundation

/// Stylesheets layered in order, resolving to a computed style per element.
///
/// Plain CSS precedence, nothing more: `!important` first, then specificity,
/// then source order, with sheets concatenated in the order given. That means
/// an override sheet has to be at least as specific as the rule it replaces --
/// the same rule every CSS author already knows -- and command-line flags,
/// which must always win, arrive as `!important`.
public struct Cascade: Sendable {
    public let sheets: [StyleSheet]
    /// Every file that contributed, in precedence order. A hot-reload watcher
    /// needs these, or editing an imported base theme does nothing until the
    /// importing file is touched.
    public let files: [String]
    /// From the last sheet that declared one, so an unnamed override keeps
    /// its theme's name.
    public let name: String?
    public let description: String?
    /// The half of the theme this is. Everything that depends on it is
    /// settled when the cascade is built, so a computed style is as cheap as
    /// one from a theme with a single page.
    public let appearance: ThemeAppearance
    /// Whether the theme differs between day and night at all.
    public var adapts: Bool { sheets.contains(where: \.adapts) }

    /// Custom properties from `:root`, unresolved.
    let variables: [String: [StyleToken]]

    /// Every rule in precedence order, each declaration's `var()`s already
    /// substituted. Variables are global, so a declaration resolves the same
    /// way for every element; doing it once here rather than per computed
    /// style is what keeps resolving a theme cheap as its vocabulary grows.
    private let rules: [ResolvedRule]

    /// For each element, the rules that can match it -- those naming it and
    /// those for `*` -- in precedence order. A computed style visits only
    /// these; scanning every rule for every element and state was most of
    /// what resolving a theme cost.
    private let rulesByElement: [String: [Int]]
    private let wildcardRules: [Int]

    struct ResolvedRule: Sendable {
        let source: Rule
        let declarations: [(declaration: Declaration, tokens: [StyleToken]?)]
        /// Source order of the rule's first declaration across the whole
        /// cascade, so precedence survives visiting only some rules.
        let order: Int
    }

    public init(_ sheets: [StyleSheet], files: [String] = [], appearance: ThemeAppearance = .dark) {
        self.sheets = sheets
        self.files = files
        self.appearance = appearance
        self.name = sheets.last { $0.name != nil }?.name
        self.description = sheets.last { $0.description != nil }?.description
        let variables = Self.collectVariables(sheets, appearance: appearance)
        self.variables = variables
        var order = 0
        var rules: [ResolvedRule] = []
        var byElement: [String: [Int]] = [:]
        var wildcard: [Int] = []
        for rule in sheets.flatMap(\.rules) where rule.appearance == nil || rule.appearance == appearance {
            let index = rules.count
            rules.append(
                ResolvedRule(
                    source: rule,
                    declarations: rule.declarations.map { declaration in
                        (
                            declaration,
                            declaration.property.hasPrefix("--")
                                ? nil : Self.resolve(declaration.value, variables: variables, appearance: appearance)
                        )
                    },
                    order: order
                ))
            order += rule.declarations.count
            let named = Set(rule.selectors.filter { !$0.isRoot }.compactMap(\.element))
            for name in named { byElement[name, default: []].append(index) }
            if rule.selectors.contains(where: { !$0.isRoot && $0.element == nil }) {
                wildcard.append(index)
            }
        }
        // Wildcard rules belong to every element's list, merged in order.
        for name in byElement.keys {
            byElement[name] = (byElement[name]! + wildcard).sorted().reduce(into: []) {
                if $0.last != $1 { $0.append($1) }
            }
        }
        self.rules = rules
        self.rulesByElement = byElement
        self.wildcardRules = wildcard
    }

    /// The same theme in the other appearance, or nil when it has one page.
    public var counterpart: Cascade? {
        adapts ? Cascade(sheets, files: files, appearance: appearance.other) : nil
    }

    /// Every rule in precedence order with its declarations' variables
    /// substituted, for validation, which judges the same resolved values.
    var resolvedRules: [ResolvedRule] { rules }

    // MARK: - Loading

    /// Loads a stylesheet and everything it imports.
    ///
    /// Imported sheets come before the sheet that imports them, so the
    /// importing sheet overrides what it builds on.
    public static func load(
        contentsOf path: String,
        overrides: [StyleSheet] = [],
        appearance: ThemeAppearance = .dark
    ) throws -> Cascade {
        var sheets: [StyleSheet] = []
        var files: [String] = []
        var visiting: Set<String> = []
        try collect(path, visiting: &visiting, sheets: &sheets, files: &files)
        return Cascade(sheets + overrides, files: files, appearance: appearance)
    }

    private static func collect(
        _ path: String,
        visiting: inout Set<String>,
        sheets: inout [StyleSheet],
        files: inout [String]
    ) throws {
        // NSString path handling rather than URL: `URL(fileURLWithPath:)`
        // stats the file to decide whether it is a directory, which was a
        // measurable part of loading a theme and tells us nothing we need.
        let absolute =
            path.hasPrefix("/")
            ? path
            : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(path)
        let canonical = (absolute as NSString).standardizingPath
        let location = SourceLocation(file: canonical, line: 1, column: 1)

        guard !visiting.contains(canonical) else {
            throw StyleSheetError("import cycle through '\(canonical)'", at: location)
        }
        guard let data = FileManager.default.contents(atPath: canonical) else {
            throw StyleSheetError("cannot read '\(path)'", at: location)
        }

        visiting.insert(canonical)
        defer { visiting.remove(canonical) }

        let sheet = try StyleSheetParser.parse(
            String(decoding: data, as: UTF8.self), file: canonical
        )
        let directory = (canonical as NSString).deletingLastPathComponent
        for name in sheet.imports {
            let resolved =
                name.hasPrefix("/")
                ? name
                : (directory as NSString).appendingPathComponent(name)
            try collect(resolved, visiting: &visiting, sheets: &sheets, files: &files)
        }

        sheets.append(sheet)
        files.append(canonical)
    }

    // MARK: - Computing

    /// Precedence of one candidate declaration.
    private struct Rank: Comparable {
        var important: Bool
        var specificity: Specificity
        var order: Int

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            if lhs.important != rhs.important { return !lhs.important }
            if lhs.specificity != rhs.specificity { return lhs.specificity < rhs.specificity }
            return lhs.order < rhs.order
        }
    }

    /// The computed style of one element.
    ///
    /// Cheap enough to call per element per theme change -- a few dozen
    /// elements against a few dozen rules -- and never called per cell per
    /// frame: cell roles are resolved once into a flat table the renderer
    /// reads.
    public func style(
        for element: String,
        classes: Set<String> = [],
        states: Set<String> = []
    ) -> ComputedStyle {
        var winners: [String: (rank: Rank, value: ComputedStyle.Value)] = [:]

        for index in rulesByElement[element] ?? wildcardRules {
            let rule = rules[index]
            var best: Specificity?
            for selector in rule.source.selectors
            where selector.matches(element: element, classes: classes, states: states) {
                let specificity = selector.specificity
                if best == nil || best! < specificity { best = specificity }
            }
            guard let best else { continue }

            var order = rule.order
            for (declaration, tokens) in rule.declarations {
                order += 1
                // Custom properties belong to :root, not to the element.
                guard !declaration.property.hasPrefix("--") else { continue }

                let rank = Rank(
                    important: declaration.important, specificity: best, order: order
                )
                if let existing = winners[declaration.property], !(existing.rank < rank) {
                    continue
                }
                winners[declaration.property] = (
                    rank, ComputedStyle.Value(tokens: tokens, location: declaration.location)
                )
            }
        }
        return ComputedStyle(element: element, values: winners.mapValues(\.value))
    }

    // MARK: - Variables

    private static func collectVariables(
        _ sheets: [StyleSheet], appearance: ThemeAppearance
    ) -> [String: [StyleToken]] {
        var winners: [String: (important: Bool, value: [StyleToken])] = [:]
        for sheet in sheets {
            for rule in sheet.rules
            where rule.selectors.contains(where: \.isRoot)
                && (rule.appearance == nil || rule.appearance == appearance)
            {
                for declaration in rule.declarations where declaration.property.hasPrefix("--") {
                    // Later wins, unless an earlier one was important and
                    // this one is not.
                    if let existing = winners[declaration.property],
                        existing.important, !declaration.important
                    {
                        continue
                    }
                    winners[declaration.property] = (declaration.important, declaration.value)
                }
            }
        }
        return winners.mapValues(\.value)
    }

    /// Substitutes every `var()` and `light-dark()`, or returns nil if one cannot be resolved --
    /// an undefined variable with no fallback, or a cycle. CSS treats such a
    /// declaration as unset rather than as an error, and so does this.
    func resolve(_ tokens: [StyleToken]) -> [StyleToken]? {
        Self.resolve(tokens, variables: variables, appearance: appearance)
    }

    private static func resolve(
        _ tokens: [StyleToken], variables: [String: [StyleToken]], appearance: ThemeAppearance
    ) -> [StyleToken]? {
        var expanding: Set<String> = []
        return resolve(tokens, variables: variables, appearance: appearance, expanding: &expanding)
    }

    private static func resolve(
        _ tokens: [StyleToken], variables: [String: [StyleToken]], appearance: ThemeAppearance,
        expanding: inout Set<String>
    ) -> [StyleToken]? {
        // The common case has nothing to substitute; skip the rebuild.
        guard
            tokens.contains(where: {
                switch $0 {
                case .variable, .lightDark: true
                default: false
                }
            })
        else { return tokens }

        var result: [StyleToken] = []
        for token in tokens {
            if case .lightDark(let light, let dark) = token {
                guard
                    let resolved = resolve(
                        [appearance == .light ? light : dark], variables: variables,
                        appearance: appearance, expanding: &expanding)
                else { return nil }
                result += resolved
                continue
            }
            guard case .variable(let name, let fallback) = token else {
                result.append(token)
                continue
            }

            if let value = variables[name], !expanding.contains(name) {
                expanding.insert(name)
                let resolved = resolve(
                    value, variables: variables, appearance: appearance, expanding: &expanding)
                expanding.remove(name)
                if let resolved {
                    result += resolved
                    continue
                }
            }

            guard let fallback,
                let resolved = resolve(
                    fallback, variables: variables, appearance: appearance, expanding: &expanding)
            else {
                return nil
            }
            result += resolved
        }
        return result
    }

    /// Whether a variable is defined, for diagnostics.
    func hasVariable(_ name: String) -> Bool { variables[name] != nil }
}

/// The resolved properties of one element.
public struct ComputedStyle: Sendable {
    struct Value: Sendable {
        /// Nil when a `var()` could not be resolved.
        let tokens: [StyleToken]?
        let location: SourceLocation
    }

    public let element: String
    let values: [String: Value]

    /// Every property set on this element.
    public var properties: [String] { Array(values.keys) }

    public func tokens(_ property: String) -> [StyleToken]? {
        values[property]?.tokens
    }

    /// Where the winning declaration was written.
    public func location(of property: String) -> SourceLocation? {
        values[property]?.location
    }

    public func color(_ property: String) -> ThemeColor? {
        guard let tokens = tokens(property), tokens.count == 1,
            case .color(let color) = tokens[0]
        else { return nil }
        return color
    }

    public func number(_ property: String) -> Double? {
        guard let tokens = tokens(property), tokens.count == 1,
            case .number(let number) = tokens[0]
        else { return nil }
        return number
    }

    /// A quoted string or a bare keyword.
    public func string(_ property: String) -> String? {
        guard let tokens = tokens(property), tokens.count == 1 else { return nil }
        switch tokens[0] {
        case .string(let text), .keyword(let text): return text
        default: return nil
        }
    }

    /// A bare keyword only; a quoted string is not one.
    public func keyword(_ property: String) -> String? {
        guard let tokens = tokens(property), tokens.count == 1,
            case .keyword(let word) = tokens[0]
        else { return nil }
        return word
    }

    /// Every keyword in a space-separated list, in order.
    public func keywords(_ property: String) -> [String]? {
        guard let tokens = tokens(property), !tokens.isEmpty else { return nil }
        var words: [String] = []
        for token in tokens {
            guard case .keyword(let word) = token else { return nil }
            words.append(word)
        }
        return words
    }

    /// `true`/`false`, `yes`/`no` or `on`/`off`.
    public func boolean(_ property: String) -> Bool? {
        switch keyword(property) {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: return nil
        }
    }

    /// Every item, if every item is a colour.
    public func colors(_ property: String) -> [ThemeColor]? {
        guard let tokens = tokens(property) else { return nil }
        var colors: [ThemeColor] = []
        colors.reserveCapacity(tokens.count)
        for token in tokens {
            guard case .color(let color) = token else { return nil }
            colors.append(color)
        }
        return colors
    }
}
