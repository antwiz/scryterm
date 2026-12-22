import Foundation

/// Command-line flags, as the last layer of the cascade.
///
/// Each flag that was given becomes an `!important` declaration, so it wins
/// over the theme however the theme wrote the rule it replaces. Flags that
/// were not given contribute nothing. This replaces overriding by sentinel --
/// "apply the flag if it differs from its default" -- which could not set a
/// value equal to the default: `--glow-decay 12` could not override a theme's
/// 9, and `--min-contrast 1` could not turn contrast adjustment off.
public struct ThemeOverrides: Sendable, Equatable {
    public var fontFamily: String?
    public var fontSize: Double?
    public var recencyGlow: Double?
    public var recencyDecay: Double?
    public var minimumContrast: Double?
    public var pixelMode: String?
    public var pixelScale: Int?
    public var spriteScale: Double?
    /// Tab labels: the title's family and size, and the size of the lines
    /// under it. The family reaches those lines too.
    public var tabFontFamily: String?
    public var tabFontSize: Double?
    public var tabDetailFontSize: Double?
    /// Implies `pixelMode = "bitmap"`.
    public var bitmapFont: String?

    public init() {}

    /// These overrides with `base` filling what they leave unset: the
    /// command line laid over the config file.
    public func layered(over base: ThemeOverrides) -> ThemeOverrides {
        var merged = ThemeOverrides()
        merged.fontFamily = fontFamily ?? base.fontFamily
        merged.fontSize = fontSize ?? base.fontSize
        merged.recencyGlow = recencyGlow ?? base.recencyGlow
        merged.recencyDecay = recencyDecay ?? base.recencyDecay
        merged.minimumContrast = minimumContrast ?? base.minimumContrast
        merged.pixelMode = pixelMode ?? base.pixelMode
        merged.pixelScale = pixelScale ?? base.pixelScale
        merged.spriteScale = spriteScale ?? base.spriteScale
        merged.tabFontFamily = tabFontFamily ?? base.tabFontFamily
        merged.tabFontSize = tabFontSize ?? base.tabFontSize
        merged.tabDetailFontSize = tabDetailFontSize ?? base.tabDetailFontSize
        merged.bitmapFont = bitmapFont ?? base.bitmapFont
        return merged
    }

    /// Built as declarations rather than generated CSS text, so a value can
    /// never break out of its string.
    public var stylesheet: StyleSheet {
        let file = "<command line>"
        var rules: [Rule] = []
        var declarations: [Declaration] = []

        func add(_ property: String, _ value: StyleToken) {
            declarations.append(
                Declaration(
                    property: property,
                    value: [value],
                    important: true,
                    location: SourceLocation(file: file, line: rules.count + 1, column: declarations.count + 1)
                ))
        }
        // Each element's declarations become one rule, on a line of its own
        // so diagnostics can tell them apart.
        func rule(_ element: String) {
            guard !declarations.isEmpty else { return }
            let selector = StyleSelector(element: element, classes: [], states: [], isRoot: false)
            rules.append(
                Rule(
                    selectors: [selector],
                    declarations: declarations,
                    location: SourceLocation(file: file, line: rules.count + 1, column: 1)
                ))
            declarations = []
        }

        if let fontFamily { add("font-family", .string(fontFamily)) }
        if let fontSize { add("font-size", .number(fontSize)) }
        if let recencyGlow { add("recency-glow", .number(recencyGlow)) }
        if let recencyDecay { add("recency-decay", .number(recencyDecay)) }
        if let minimumContrast { add("min-contrast", .number(minimumContrast)) }
        if let bitmapFont {
            add("pixel-mode", .keyword("bitmap"))
            add("bitmap-font", .string(bitmapFont))
        } else if let pixelMode {
            add("pixel-mode", .keyword(pixelMode))
        }
        if let pixelScale { add("pixel-scale", .number(Double(pixelScale))) }
        if let spriteScale { add("sprite-scale", .number(spriteScale)) }
        rule("terminal")

        if let tabFontFamily { add("font-family", .string(tabFontFamily)) }
        if let tabFontSize { add("font-size", .number(tabFontSize)) }
        rule("tab")
        // `tab-detail` matches every class of it, and `!important` beats a
        // theme's more specific `tab-detail.branch`.
        if let tabFontFamily { add("font-family", .string(tabFontFamily)) }
        if let tabDetailFontSize { add("font-size", .number(tabDetailFontSize)) }
        rule("tab-detail")

        return StyleSheet(name: nil, description: nil, imports: [], rules: rules, file: file)
    }
}

/// The one way a theme is loaded, so the app and the tools cannot drift.
public enum ThemeLoading {
    public struct Loaded: Sendable {
        public let theme: ResolvedTheme
        public let cascade: Cascade
        /// Problems worth showing. A theme with diagnostics still loads -- a
        /// typo is a warning, not a reason to refuse to start.
        public let diagnostics: [Diagnostic]
        /// Every file that contributed, for a watcher.
        public var files: [String] { cascade.files }
    }

    /// Loads a theme laid over another: the base's sheets first, then the
    /// theme's, then the overrides. Plain cascade order, so a theme that
    /// sets only colours keeps the base's font, padding and chrome -- what
    /// a theme chosen by a rule, over the window's, wants to be.
    public static func load(
        path: String, over base: String?, overrides: ThemeOverrides, appearance: ThemeAppearance = .dark
    ) throws -> Loaded {
        let under = try base.map { try Cascade.load(contentsOf: $0) }
        let over = try Cascade.load(contentsOf: path)
        let cascade = Cascade(
            (under?.sheets ?? []) + over.sheets + [overrides.stylesheet],
            files: (under?.files ?? []) + over.files,
            appearance: appearance
        )
        return Loaded(theme: ResolvedTheme(cascade), cascade: cascade, diagnostics: ThemeVocabulary.validate(cascade))
    }

    /// Loads a theme file, or none, with command-line overrides on top.
    public static func load(
        path: String?, overrides: ThemeOverrides, appearance: ThemeAppearance = .dark
    ) throws -> Loaded {
        let layer = overrides.stylesheet
        let cascade: Cascade =
            if let path {
                try Cascade.load(contentsOf: path, overrides: [layer], appearance: appearance)
            } else {
                Cascade([layer], appearance: appearance)
            }
        return Loaded(
            theme: ResolvedTheme(cascade),
            cascade: cascade,
            diagnostics: ThemeVocabulary.validate(cascade)
        )
    }
}
