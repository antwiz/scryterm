import Foundation

/// Where something was written, so a diagnostic can point at it.
public struct SourceLocation: Hashable, Sendable, CustomStringConvertible {
    public var file: String
    public var line: Int
    public var column: Int

    public init(file: String, line: Int, column: Int) {
        self.file = file
        self.line = line
        self.column = column
    }

    public var description: String { "\(file):\(line):\(column)" }
}

/// A parse failure, located.
public struct StyleSheetError: Error, Sendable, CustomStringConvertible {
    public var message: String
    public var location: SourceLocation

    public init(_ message: String, at location: SourceLocation) {
        self.message = message
        self.location = location
    }

    public var description: String { "\(location): \(message)" }
}

/// Which half of a theme to show: what macOS calls its appearance and CSS
/// calls `prefers-color-scheme`.
public enum ThemeAppearance: String, Sendable, CaseIterable {
    case light
    case dark

    public var other: ThemeAppearance { self == .light ? .dark : .light }
}

/// One item of a declaration's value. Values are space-separated lists, so a
/// palette is sixteen of these and a font size is one.
public indirect enum StyleToken: Hashable, Sendable {
    case color(ThemeColor)
    /// Units are accepted and dropped: every length here is points.
    case number(Double)
    case string(String)
    /// A bare identifier: `bold`, `bottom`, `glow`.
    case keyword(String)
    /// `var(--name)` or `var(--name, fallback…)`, resolved at cascade time.
    case variable(name: String, fallback: [StyleToken]?)
    /// `light-dark(#fff, #000)`: one colour by day, another by night. Settled
    /// at cascade time, so nothing past the cascade knows of it.
    case lightDark(light: StyleToken, dark: StyleToken)
}

public struct Declaration: Sendable {
    public var property: String
    public var value: [StyleToken]
    public var important: Bool
    public var location: SourceLocation
}

/// How strongly a selector claims an element. Classes and states weigh the
/// same, and either outweighs any number of element names, as in CSS.
public struct Specificity: Comparable, Hashable, Sendable {
    public var classesAndStates: Int
    public var elements: Int

    public static func < (lhs: Specificity, rhs: Specificity) -> Bool {
        (lhs.classesAndStates, lhs.elements) < (rhs.classesAndStates, rhs.elements)
    }
}

/// A compound selector, named to stay clear of Objective-C's `Selector`,
/// which every AppKit file also sees: an element, its classes, its states.
///
/// No combinators -- no descendant, child or sibling selectors. The elements
/// form a shallow, fixed structure the terminal owns, so "a tab inside a tab
/// bar" is just `tab`, and leaving combinators out removes the half of CSS
/// that makes cascades hard to predict.
public struct StyleSelector: Hashable, Sendable {
    /// Nil for `*` or a selector that is only states, both of which match
    /// any element.
    public var element: String?
    public var classes: Set<String>
    public var states: Set<String>
    /// `:root`, which holds custom properties rather than styling an element.
    public var isRoot: Bool

    public var specificity: Specificity {
        Specificity(
            classesAndStates: classes.count + states.count,
            elements: element == nil ? 0 : 1
        )
    }

    /// Whether this selector applies to an element in the given state.
    public func matches(element name: String, classes: Set<String>, states: Set<String>) -> Bool {
        guard !isRoot else { return false }
        if let element, element != name { return false }
        return self.classes.isSubset(of: classes) && self.states.isSubset(of: states)
    }
}

public struct Rule: Sendable {
    public var selectors: [StyleSelector]
    public var declarations: [Declaration]
    public var location: SourceLocation
    /// From the `@media (prefers-color-scheme: …)` round it; nil applies in
    /// both. It decides whether the rule is there at all and never how
    /// strongly, as in CSS.
    public var appearance: ThemeAppearance?
}

/// A parsed stylesheet, before imports are resolved or any cascade applied.
public struct StyleSheet: Sendable {
    /// From `@theme "…"`.
    public var name: String?
    /// From `@description "…"`, for a theme gallery.
    public var description: String?
    /// From `@import "…"`, in order, unresolved.
    public var imports: [String]
    public var rules: [Rule]
    public var file: String
    /// Whether anything here depends on the appearance.
    public var adapts = false
}
