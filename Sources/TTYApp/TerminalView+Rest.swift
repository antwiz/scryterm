import Foundation
import TTYAttention

/// Text typed into a pane by a program, and whether what it starts has
/// started: until then the pane looks as it did before, which is at rest.
struct ExpectedWork {
    /// How long something typed has to start anything. An agent's title is
    /// read once a second, and it takes a moment to begin a turn.
    static let grace: TimeInterval = 3

    /// Commands waiting for their shell's prompt.
    var waitingForPrompt = 0
    private var typedAt: TimeInterval?

    mutating func typed(_ text: String, at now: TimeInterval) {
        // Without a Return nothing was asked for yet.
        if text.contains(where: \.isNewline) { typedAt = now }
    }

    mutating func started() { typedAt = nil }

    func isDue(at now: TimeInterval) -> Bool {
        waitingForPrompt > 0 || typedAt.map { now - $0 < Self.grace } ?? false
    }
}

extension TerminalView {
    /// What the pane came to rest as; nil while something in it is working.
    /// What `scry-ctl wait` waits for.
    public func restingMood(
        at now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> PaneAttention.Mood? {
        guard !expectedWork.isDue(at: now), attention.latestMood != .working else { return nil }
        if let agent = attention.agent {
            // An agent given its prompt on the command line is ready for a
            // moment before it begins.
            if agent.phase == .ready, now - agent.since < ExpectedWork.grace { return nil }
        } else if !expectsInputMarks, runningProgram != nil {
            // A shell that reports no commands still has one running.
            return nil
        }
        return attention.latestMood
    }

    /// A program typed `text` here with `scry-ctl send`.
    public func noteTyped(_ text: String) {
        expectedWork.typed(text, at: ProcessInfo.processInfo.systemUptime)
    }
}
