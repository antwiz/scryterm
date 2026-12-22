import Foundation

extension TerminalView {
    /// Types a command into a new pane's shell once the shell is at its
    /// prompt.
    ///
    /// Typed any sooner, it reaches whatever runs first: a startup file's
    /// question takes it as the answer, and even a plain type-ahead is
    /// echoed by the tty before the line editor runs, so it shows twice.
    /// With shell integration the shell says when its line editor reads
    /// input (OSC 133;B), and nothing else will do. Without it, the prompt
    /// is taken to be up once output has come and gone quiet. Either way it
    /// goes in after ``PromptWait/limit``: a shell that never says or never
    /// prints still gets it.
    ///
    /// - Parameters:
    ///   - submitting: whether to press Return after it. Without, it waits at
    ///     the prompt for the user to.
    ///   - unlessTyped: give up when the user has typed here since, so the two
    ///     do not run together on one line.
    public func send(afterPrompt command: String, submitting: Bool = true, unlessTyped: Bool = false) {
        let integrated = expectsInputMarks
        let clock = ContinuousClock()
        let start = clock.now
        let first = session.outputGeneration
        let typed = userInputCount
        Task { @MainActor [weak self] in
            var generation = first
            var changed = start
            while true {
                guard let self else { return }
                let now = clock.now
                if self.session.outputGeneration != generation {
                    generation = self.session.outputGeneration
                    changed = now
                }
                let ready = PromptWait.ready(
                    elapsed: (now - start).seconds,
                    atPrompt: self.inputMarks > 0 && self.attention.commandStarted == nil,
                    integrated: integrated, sawOutput: generation != first, quietFor: (now - changed).seconds)
                if ready { break }
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let self, !unlessTyped || self.userInputCount == typed else { return }
            try? self.session.send(submitting ? command + "\r" : command)
        }
    }

    /// Whether the shell was started with Scry's integration, which says
    /// when its line editor reads input. Only zsh has a way in, through the
    /// `ZDOTDIR` the integration sets in the pane's own environment.
    var expectsInputMarks: Bool {
        let configuration = session.process.configuration
        return URL(fileURLWithPath: configuration.executable).lastPathComponent == "zsh"
            && configuration.environment["ZDOTDIR"] != nil
    }
}

/// When a command typed for the user may go into a new shell.
enum PromptWait {
    /// Output this long quiet, after some arrived, reads as a drawn prompt
    /// when the shell says nothing itself.
    static let quiet: TimeInterval = 0.4
    /// The longest a command waits.
    static let limit: TimeInterval = 10

    /// Whether to type now: the shell is at its prompt, or, with no
    /// integration to say so, its output has come and settled.
    static func ready(
        elapsed: TimeInterval, atPrompt: Bool, integrated: Bool, sawOutput: Bool, quietFor: TimeInterval
    ) -> Bool {
        if atPrompt || elapsed >= limit { return true }
        // A shell that will say when it reads input is waited for: a slow
        // startup file is quiet too, and the command would reach it.
        if integrated { return false }
        return sawOutput && quietFor >= quiet
    }
}

extension Duration {
    fileprivate var seconds: TimeInterval {
        let (whole, fraction) = components
        return TimeInterval(whole) + TimeInterval(fraction) / 1e18
    }
}
