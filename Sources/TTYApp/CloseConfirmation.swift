import AppKit

/// Asking before closing something that has a program running in it.
///
/// What is running comes from each pane's foreground process group
/// (``TerminalView/runningProgram``), so a shell at its prompt closes without
/// a word and one running vim asks first. Closing because the program itself
/// exited never asks: there is nothing left to lose.
public enum CloseConfirmation {
    public enum Target: Equatable, Sendable {
        case pane, tab, window, app
    }

    /// The question to ask, worked out without any UI so it can be tested.
    public struct Prompt: Equatable, Sendable {
        public let title: String
        public let detail: String
        public let confirm: String

        /// Nil when nothing would be interrupted.
        public init?(closing target: Target, programs: [String]) {
            guard let first = programs.first else { return nil }
            title =
                switch target {
                case .pane: "Close this pane?"
                case .tab: "Close this tab?"
                case .window: "Close this window?"
                case .app: "Quit Spritty?"
                }
            let what =
                programs.count == 1
                ? "\(first) is still running"
                : "\(first) and \(programs.count - 1) other\(programs.count == 2 ? "" : "s") are still running"
            let place = target == .app ? "" : " in it"
            detail = "\(what)\(place). Closing will stop \(programs.count == 1 ? "it" : "them")."
            confirm = target == .app ? "Quit" : "Close"
        }
    }

    /// Asks in a sheet on `window` and calls `close` only if the answer is
    /// yes; calls it straight away when there is nothing to ask.
    @MainActor
    public static func ask(
        closing target: Target,
        programs: [String],
        in window: NSWindow?,
        then close: @escaping @MainActor () -> Void
    ) {
        guard let prompt = Prompt(closing: target, programs: programs) else {
            close()
            return
        }
        let alert = alert(for: prompt)
        guard let window else {
            if alert.runModal() == .alertFirstButtonReturn { close() }
            return
        }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { MainActor.assumeIsolated { close() } }
        }
    }

    /// Asks and waits, for quitting: the app has to answer AppKit at once.
    @MainActor
    public static func askNow(closing target: Target, programs: [String]) -> Bool {
        guard let prompt = Prompt(closing: target, programs: programs) else { return true }
        return alert(for: prompt).runModal() == .alertFirstButtonReturn
    }

    @MainActor
    private static func alert(for prompt: Prompt) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = prompt.title
        alert.informativeText = prompt.detail
        alert.addButton(withTitle: prompt.confirm).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}
