/// What a coding agent's terminal title says about its turn.
///
/// Agents that report nothing else still retitle the terminal as they work,
/// and the title is the one channel every terminal receives: Claude Code
/// sends notifications and OSC 9;4 progress only to terminals it recognises
/// by name, and Codex notifies only when told the window lost focus. These
/// are the conventions verified against each agent's own source:
///
/// - Claude Code alternates `◐ ` and `◑ ` before its task title while a
///   turn runs, and holds `✳ ` when it has replied or is showing a dialog.
/// - Codex leads with a braille spinner while it works, shows
///   `[ ! ] Action Required` (blinking to `[ . ]`) when it is blocked on
///   the user, and drops back to the bare project name when it replies.
///
/// A braille spinner is common enough among terminal programs to read as
/// "working" whoever draws it.
public enum AgentTitle {
    public enum Signal: Equatable, Sendable {
        /// A turn is running.
        case working
        /// Blocked on the user.
        case waiting
        /// The agent's mark with no spinner: replied, or not started.
        case resting
    }

    /// The signal in `title`, and which agent it identifies when the
    /// convention is one agent's alone.
    public static func read(_ title: String) -> (signal: Signal, app: String?)? {
        guard let first = title.unicodeScalars.first else { return nil }
        switch first {
        case "\u{25D0}", "\u{25D1}": return (.working, "claude-code")
        case "\u{2733}": return (.resting, "claude-code")
        // U+2800 is the blank pattern, which no spinner frame uses.
        case "\u{2801}"..."\u{28FF}": return (.working, nil)
        default: break
        }
        if title.hasPrefix("[ ! ] Action Required") || title.hasPrefix("[ . ] Action Required") {
            return (.waiting, "codex")
        }
        return nil
    }

    /// What the agent says it is working on: the title without its mark,
    /// or nil when that is no task (a bare spinner, Codex's prompt for
    /// action, the agent's own name).
    public static func task(_ title: String) -> String? {
        guard read(title) != nil else { return nil }
        if title.hasPrefix("[ ! ]") || title.hasPrefix("[ . ]") { return nil }
        // The mark and any spinner frames before the first letter or digit.
        let rest = title.unicodeScalars.drop { !$0.properties.isAlphabetic && $0.properties.numericType == nil }
        var text = Untrusted.text(String(String.UnicodeScalarView(rest)), limit: 120)
        while text.last == " " { text.removeLast() }
        guard !text.isEmpty, !["Claude Code", "Claude", "Codex"].contains(text) else { return nil }
        return text
    }
}
