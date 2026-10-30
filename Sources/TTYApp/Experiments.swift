import Foundation

/// Features that work but are not settled enough to be on for everyone.
///
/// Off unless asked for, by `--experimental tabs` or `TTYTERM_EXPERIMENTAL=tabs`,
/// both comma-separated lists. An experiment that is off leaves no trace in
/// the UI -- no menu, no shortcut, no chrome -- so turning one off is a real
/// test of the app without it.
public struct Experiments: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// More than one tab per window: the tab bar, its menu and shortcuts.
    /// Splits are not part of it; a window without tabs is one pane tree.
    public static let tabs = Experiments(rawValue: 1 << 0)

    /// Every experiment by the name it is asked for with.
    public static let names: [(name: String, experiment: Experiments)] = [
        ("tabs", .tabs),
    ]

    /// The experiments a comma-separated list names, and the names it used
    /// that are not experiments, so a typo is reported rather than ignored.
    public static func parse(_ list: String) -> (experiments: Experiments, unknown: [String]) {
        var experiments: Experiments = []
        var unknown: [String] = []
        for word in list.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) })
        where !word.isEmpty {
            if let match = names.first(where: { $0.name == word.lowercased() }) {
                experiments.insert(match.experiment)
            } else {
                unknown.append(word)
            }
        }
        return (experiments, unknown)
    }

    /// What the environment asks for.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (experiments: Experiments, unknown: [String]) {
        parse(environment["TTYTERM_EXPERIMENTAL"] ?? "")
    }
}
