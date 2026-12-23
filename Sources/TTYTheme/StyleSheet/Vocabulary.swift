import Foundation

/// What kind of value a property takes.
public enum ValueKind: Sendable {
    case color
    case number(ClosedRange<Double>)
    /// A quoted string or a bare word: font families, file paths.
    case text
    case keyword([String])
    /// One or more of `allowed`, in an order that matters.
    case keywordList([String])
    case boolean
    case colorList(max: Int)

    /// Describes what is wrong with a value, or returns nil if it fits.
    func problem(with tokens: [StyleToken]) -> String? {
        switch self {
        case .color:
            guard tokens.count == 1, case .color = tokens[0] else {
                return "expects a colour such as #ff2e88"
            }
        case .number(let range):
            guard tokens.count == 1, case .number(let value) = tokens[0] else {
                return "expects a number"
            }
            guard range.contains(value) else {
                return
                    "expects a number from \(Self.format(range.lowerBound)) to \(Self.format(range.upperBound)), not \(Self.format(value))"
            }
        case .text:
            guard tokens.count == 1 else { return "expects a single value" }
            switch tokens[0] {
            case .string, .keyword: break
            default: return "expects text, such as \"Menlo\""
            }
        case .keyword(let allowed):
            let choices = allowed.joined(separator: ", ")
            guard tokens.count == 1, case .keyword(let word) = tokens[0] else {
                return "expects one of: \(choices)"
            }
            // Quoted back, because the property name alone leaves the reader
            // hunting for which value in a long rule was wrong.
            guard allowed.contains(word) else {
                return "expects one of: \(choices), not '\(word)'"
            }
        case .keywordList(let allowed):
            let choices = allowed.joined(separator: ", ")
            guard !tokens.isEmpty else { return "expects one or more of: \(choices)" }
            for token in tokens {
                guard case .keyword(let word) = token else {
                    return "expects one or more of: \(choices)"
                }
                if !allowed.contains(word) {
                    return "expects one or more of: \(choices), not '\(word)'"
                }
            }
        case .boolean:
            let allowed = ["true", "false", "yes", "no", "on", "off"]
            guard tokens.count == 1, case .keyword(let word) = tokens[0], allowed.contains(word) else {
                return "expects true or false"
            }
        case .colorList(let max):
            guard !tokens.isEmpty, tokens.allSatisfy({ if case .color = $0 { true } else { false } }) else {
                return "expects a list of colours"
            }
            guard tokens.count <= max else {
                return "takes at most \(max) colours, not \(tokens.count)"
            }
        }
        return nil
    }

    /// A value of this kind, for tests that need to set every property.
    var sampleValue: String {
        switch self {
        case .color: return "#123456"
        case .number(let range): return Self.format((range.lowerBound + range.upperBound) / 2)
        case .text: return "\"sample\""
        case .keyword(let allowed): return allowed.last ?? "x"
        case .keywordList(let allowed): return allowed.prefix(2).joined(separator: " ")
        case .boolean: return "true"
        case .colorList: return "#111111 #222222"
        }
    }

    private static func format(_ value: Double) -> String {
        // Any number a theme can hold is formatted here, to say it is wrong.
        Int(exactly: value).map { String($0) } ?? String(value)
    }
}

/// One element a theme can style: what it reads, and which classes and states
/// it can be selected by.
public struct ElementSchema: Sendable {
    public let element: String
    public let properties: [String: ValueKind]
    public let classes: Set<String>
    public let states: Set<String>
    /// For a state that only some properties mean anything in, which ones.
    /// A rule setting any other in that state parses and does nothing, which
    /// is the failure this table exists to report.
    public var stateProperties: [String: Set<String>] = [:]
}

/// A problem with a theme, pointing at where it was written.
public struct Diagnostic: Sendable, CustomStringConvertible {
    public let message: String
    public let location: SourceLocation

    public var description: String { "\(location): \(message)" }
}

/// Everything a theme can say.
///
/// One table drives both validation and resolution, and a test asserts the
/// resolver reads every property listed here. The JSON format this replaced
/// had no such table and shipped four properties that parsed and did nothing,
/// and loaded misspelled keys without a word, because Codable ignores what it
/// does not recognise.
public enum ThemeVocabulary {
    public static let elements: [ElementSchema] = [
        ElementSchema(
            element: "terminal",
            properties: [
                "font-family": .text,
                "font-size": .number(4...200),
                "background": .color,
                "color": .color,
                "padding": .number(0...200),
                "min-contrast": .number(1...21),
                "recency-glow": .number(0...4),
                "recency-decay": .number(0.1...100),
                "palette": .colorList(max: 16),
                "palette-generate": .boolean,
                "pixel-mode": .keyword(["off", "threshold", "bitmap"]),
                "pixel-scale": .number(1...8),
                "sprite-scale": .number(0.25...8),
                "pixel-threshold": .number(0...255),
                "bitmap-font": .text,
                "texture": .keyword(["none", "paper"]),
                "texture-strength": .number(0...1),
                "vignette": .number(0...1),
                "vignette-color": .color,
            ],
            classes: [],
            states: []
        ),
        ElementSchema(
            element: "cursor",
            properties: ["background": .color, "color": .color],
            classes: [], states: []
        ),
        ElementSchema(
            element: "selection",
            properties: ["background": .color, "color": .color],
            classes: [], states: []
        ),
        // Find's matches; `:selected` is the one Find Next moved to.
        ElementSchema(
            element: "search",
            properties: ["background": .color, "color": .color],
            classes: [], states: ["selected"]
        ),
        ElementSchema(
            element: "cell",
            properties: [
                "color": .color,
                "background": .color,
                "font-weight": .keyword(["normal", "bold"]),
                "text-decoration": .keyword(["none", "underline"]),
                "glow": .number(0...4),
                "emphasis": .number(0...255),
            ],
            classes: ["prompt", "input", "output", "hyperlink"],
            states: []
        ),
        ElementSchema(
            element: "pane",
            properties: [
                "opacity": .number(0...1), "border-color": .color, "border-width": .number(0...20),
            ],
            classes: [],
            // `attention`: a pane that needs the user and is not the one
            // they are looking at.
            states: ["focused", "attention"],
            stateProperties: ["attention": ["border-color", "border-width"]]
        ),
        ElementSchema(
            element: "divider",
            properties: ["background": .color, "thickness": .number(0...20)],
            classes: [], states: []
        ),
        ElementSchema(
            element: "tabbar",
            properties: [
                "position": .keyword(["top", "bottom", "left", "hidden"]),
                "size": .number(0...600),
                "tab-size": .number(8...200),
                "gap": .number(0...100),
                "padding": .number(0...60),
                "background": .color,
                "border-color": .color,
                "border-width": .number(0...20),
                "show-single": .boolean,
                "pixel": .number(0...8),
                "pixel-text": .boolean,
                // How a tab's state marks and agent squares are drawn: smooth
                // shapes, or pixel art on a lattice of their own while the
                // rest of the bar stays smooth.
                "marks": .keyword(["smooth", "pixel"]),
            ],
            classes: [], states: []
        ),
        ElementSchema(
            element: "tab",
            properties: [
                "background": .color,
                "color": .color,
                "padding": .number(0...100),
                "font-size": .number(4...100),
                "radius": .number(0...100),
                "max-title-length": .number(2...500),
                "indicator": .keyword(["none", "underline", "pill", "glow"]),
                "indicator-color": .color,
                "indicator-thickness": .number(0...20),
                "indicator-inset": .number(0...40),
                "indicator-glow": .number(0...64),
                "indicator-glow-color": .color,
                "indicator-glow-opacity": .number(0...1),
                "font-family": .text,
                "font-weight": .keyword(["normal", "bold"]),
                // What a tab shows, top to bottom. More than a title makes the
                // bar grow to fit.
                "lines": .keywordList(["title", "directory", "branch", "command", "status", "panes"]),
                "line-spacing": .number(0...20),
            ],
            classes: [],
            // `attention`, `finished` and `activity` describe what is
            // happening in a tab's panes; the active tab still draws as active.
            states: ["active", "attention", "finished", "activity"],
            stateProperties: [
                "attention": ["background", "color"],
                "finished": ["background", "color"],
                "activity": ["background", "color"],
            ]
        ),
        // A line under a tab's title, one class per kind of line.
        ElementSchema(
            element: "tab-detail",
            properties: [
                "color": .color,
                "font-size": .number(4...100),
                "font-family": .text,
                "font-weight": .keyword(["normal", "bold"]),
                "banner": .keyword(TabDetailStyle.Banner.allCases.map(\.rawValue)),
                "background": .color,
                "border-color": .color,
                "glow": .number(0...24),
                "icon": .boolean,
            ],
            classes: ["directory", "branch", "command", "status", "panes"],
            states: ["active"]
        ),
        // The mark on a tab saying what its panes are up to.
        ElementSchema(
            element: "badge",
            properties: [
                "color": .color,
                "shape": .keyword(["dot", "ring", "square", "diamond", "none"]),
                "size": .number(0...32),
                "border-width": .number(0...8),
                "glow": .number(0...4),
                "position": .keyword(["leading", "trailing"]),
            ],
            classes: [],
            states: ["attention", "finished", "activity"]
        ),
        // Bursts of particles, by what sets them off. Units are cell heights.
        ElementSchema(
            element: "particles",
            properties: [
                "count": .number(0...64),
                "color": .colorList(max: 8),
                "size": .number(0.01...2),
                "lifetime": .number(0.05...5),
                "speed": .number(0...100),
                "spread": .number(0...360),
                "direction": .number(0...360),
                "gravity": .number(-200...200),
                "variation": .number(0...1),
                "shape": .keyword(ParticleStyle.Shape.allCases.map(\.rawValue)),
                "origin": .keyword(ParticleStyle.Origin.allCases.map(\.rawValue)),
                "drag": .number(0...20),
                "growth": .number(-1...10),
                "flicker": .number(0...1),
                "wobble": .number(0...4),
                "blend": .keyword(ParticleStyle.Blend.allCases.map(\.rawValue)),
                "pixel": .number(0...1),
            ],
            classes: Set(ParticleTrigger.allCases.map(\.rawValue)),
            states: []
        ),
        // Pixel-art sprites, by where they live, acting out what they watch.
        ElementSchema(
            element: "sprite",
            properties: [
                "source": .text,
                "position": .keyword(SpriteStyle.Position.allCases.map(\.rawValue)),
                "scale": .number(0.25...8),
                "inset": .number(0...100),
                "particles": .boolean,
                "track": .keyword(SpriteStyle.Track.allCases.map(\.rawValue)),
                "speed": .number(0...400),
                "opacity": .number(0...1),
                "animation": .text,
                "loop": .boolean,
                "rest": .number(0...600),
            ],
            classes: Set(SpriteAnchor.allCases.map(\.rawValue)),
            states: Set(SpriteMood.allCases.map(\.rawValue))
        ),
        // Pixel-art decoration for the chrome, by the part it decorates.
        ElementSchema(
            element: "ornament",
            properties: [
                "source": .text,
                "scale": .number(0.25...8),
                "opacity": .number(0...1),
                "inset": .number(0...100),
            ],
            classes: Set(OrnamentAnchor.allCases.map(\.rawValue)),
            states: []
        ),
        // A sheet of parts redrawing the side panel's pictures, the commit
        // graph's marks and the tab bar's pixel marks (`IconPart`).
        ElementSchema(element: "icons", properties: ["source": .text], classes: [], states: []),
        // The thought cloud a clicked sprite speaks in.
        ElementSchema(
            element: "bubble",
            properties: [
                "background": .color,
                "color": .color,
                "border-color": .color,
                "font-family": .text,
                "font-size": .number(6...48),
                "pixel": .number(0...8),
                "duration": .number(1...30),
                "max-width": .number(80...600),
            ],
            classes: [], states: []
        ),
        // The bar along a tab's edge filled to how far its work is.
        ElementSchema(
            element: "progress",
            properties: [
                "color": .color,
                "background": .color,
                "thickness": .number(0...20),
                "opacity": .number(0...1),
            ],
            classes: [],
            states: ["failed", "paused", "indeterminate"]
        ),
    ]

    private static let byName: [String: ElementSchema] =
        Dictionary(uniqueKeysWithValues: elements.map { ($0.element, $0) })

    public static func schema(for element: String) -> ElementSchema? { byName[element] }

    /// A number as near to what was written as its property allows.
    static func clamp(_ value: Double, element: String, property: String) -> Double {
        guard case .number(let range)? = byName[element]?.properties[property] else { return value }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: - Validation

    /// Every problem in every sheet of a cascade, in source order.
    /// A property that exists on the element but means nothing in a state
    /// the rule names -- `tab:attention { indicator-color }`, which was how
    /// badges were coloured before they became their own element.
    private static func validateState(
        _ declaration: Declaration, schema: ElementSchema, selector: StyleSelector,
        into found: inout [Diagnostic]
    ) {
        for state in selector.states.sorted() {
            guard let allowed = schema.stateProperties[state],
                schema.properties[declaration.property] != nil,
                !allowed.contains(declaration.property)
            else { continue }
            var message =
                "'\(declaration.property)' has no effect on "
                + "'\(schema.element):\(state)', which uses only "
                + allowed.sorted().joined(separator: ", ")
            if schema.element == "tab", declaration.property.hasPrefix("indicator"),
                schema.states.contains(state)
            {
                message += "; badges are styled with badge:\(state)"
            }
            found.append(Diagnostic(message: message, location: declaration.location))
        }
    }

    public static func validate(_ cascade: Cascade) -> [Diagnostic] {
        var found: [Diagnostic] = []
        for rule in cascade.resolvedRules {
            validate(rule, in: cascade, into: &found)
        }
        // The half not on screen is checked too, or a typo in it waits for
        // the evening. What both halves share is reported once.
        if let other = cascade.counterpart {
            var others: [Diagnostic] = []
            for rule in other.resolvedRules { validate(rule, in: other, into: &others) }
            let known = Set(found.map(\.description))
            found += others.filter { !known.contains($0.description) }
        }
        return found
    }

    private static func validate(
        _ resolved: Cascade.ResolvedRule, in cascade: Cascade, into found: inout [Diagnostic]
    ) {
        let rule = resolved.source
        for selector in rule.selectors {
            if selector.isRoot {
                for declaration in rule.declarations where !declaration.property.hasPrefix("--") {
                    found.append(
                        Diagnostic(
                            message: ":root holds only custom properties such as --accent; "
                                + "'\(declaration.property)' belongs on an element",
                            location: declaration.location
                        ))
                }
                continue
            }

            // The schemas this selector could reach: one for a named element,
            // all of them for `*`.
            let schemas: [ElementSchema]
            if let name = selector.element {
                guard let schema = schema(for: name) else {
                    found.append(
                        Diagnostic(
                            message: "unknown element '\(name)'"
                                + suggestion(for: name, among: elements.map(\.element)),
                            location: rule.location
                        ))
                    continue
                }
                schemas = [schema]
            } else {
                schemas = elements
            }

            for name in selector.classes.sorted()
            where !schemas.contains(where: { $0.classes.contains(name) }) {
                let known = schemas.flatMap(\.classes)
                found.append(
                    Diagnostic(
                        message: "unknown class '.\(name)'\(onElement(selector))"
                            + suggestion(for: name, among: known, prefix: "."),
                        location: rule.location
                    ))
            }
            for name in selector.states.sorted()
            where !schemas.contains(where: { $0.states.contains(name) }) {
                let known = schemas.flatMap(\.states)
                found.append(
                    Diagnostic(
                        message: "unknown state ':\(name)'\(onElement(selector))"
                            + suggestion(for: name, among: known, prefix: ":"),
                        location: rule.location
                    ))
            }

            for (declaration, tokens) in resolved.declarations
            where !declaration.property.hasPrefix("--") {
                validate(
                    declaration, resolved: tokens, against: schemas, selector: selector,
                    in: cascade, into: &found
                )
                if !selector.states.isEmpty, let schema = schemas.first, schemas.count == 1 {
                    validateState(declaration, schema: schema, selector: selector, into: &found)
                }
            }
        }
    }

    private static func validate(
        _ declaration: Declaration,
        resolved: [StyleToken]?,
        against schemas: [ElementSchema],
        selector: StyleSelector,
        in cascade: Cascade,
        into found: inout [Diagnostic]
    ) {
        let property = declaration.property
        guard let kind = schemas.lazy.compactMap({ $0.properties[property] }).first else {
            let elsewhere = elements.filter { $0.properties[property] != nil }.map(\.element)
            let message: String
            if !elsewhere.isEmpty, let name = selector.element {
                message =
                    "'\(property)' is not a property of '\(name)'; it belongs to "
                    + elsewhere.joined(separator: ", ")
            } else {
                let known = schemas.flatMap(\.properties.keys)
                message =
                    "unknown property '\(property)'\(onElement(selector))"
                    + suggestion(for: property, among: known)
            }
            found.append(Diagnostic(message: message, location: declaration.location))
            return
        }

        // Only judge the value once its variables resolve; an undefined
        // variable has already been reported.
        for name in undefinedVariables(in: declaration.value, cascade: cascade) {
            found.append(
                Diagnostic(
                    message: "'\(property)' uses \(name), which is never defined in :root",
                    location: declaration.location
                ))
        }
        guard let resolved, let problem = kind.problem(with: resolved) else { return }
        found.append(
            Diagnostic(
                message: "'\(property)' \(problem)",
                location: declaration.location
            ))
    }

    private static func undefinedVariables(in tokens: [StyleToken], cascade: Cascade) -> [String] {
        var names: [String] = []
        for token in tokens {
            if case .lightDark(let light, let dark) = token {
                // Only the side in use: the other may name a variable that
                // is defined for its own half alone.
                names += undefinedVariables(in: [cascade.appearance == .light ? light : dark], cascade: cascade)
                continue
            }
            guard case .variable(let name, let fallback) = token else { continue }
            if fallback == nil, !cascade.hasVariable(name) { names.append(name) }
            if let fallback { names += undefinedVariables(in: fallback, cascade: cascade) }
        }
        return names
    }

    private static func onElement(_ selector: StyleSelector) -> String {
        selector.element.map { " on '\($0)'" } ?? ""
    }

    /// "; did you mean 'background'?" for a near miss, or nothing.
    private static func suggestion(
        for word: String,
        among candidates: [String],
        prefix: String = ""
    ) -> String {
        let limit = max(2, word.count / 3)
        var best: (name: String, distance: Int)?
        // Sorted so ties resolve the same way every run.
        for candidate in Set(candidates).sorted() {
            let distance = editDistance(word, candidate)
            guard distance <= limit else { continue }
            if best == nil || distance < best!.distance {
                best = (candidate, distance)
            }
        }
        guard let best else { return "" }
        return "; did you mean '\(prefix)\(best.name)'?"
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let a = Array(a)
        let b = Array(b)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
