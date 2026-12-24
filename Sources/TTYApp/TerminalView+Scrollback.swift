import AppKit
import TTYVT

/// Moving through the scrollback by prompts, and coming back from it.
extension TerminalView {
    /// Puts the prompt above the top of the pane at its top, so a command's
    /// output is read from its start. The shell integration marks the
    /// prompts; without it there is nowhere to go and nothing moves.
    @objc public func scrollToPreviousPrompt(_ sender: Any?) { scroll(byPrompts: -1) }

    /// The next prompt down, and past the last one, the bottom.
    @objc public func scrollToNextPrompt(_ sender: Any?) { scroll(byPrompts: 1) }

    private func scroll(byPrompts count: Int) {
        session.withTerminal { $0.scrollViewport(.prompt(count)) }
        viewportMoved()
    }

    /// The user moved the viewport: there is something else to draw, though
    /// no output arrived to say so.
    func viewportMoved() {
        isScrolledBack = true
        // Scrolling is asking to see what is there, whatever the program is
        // in the middle of.
        frameState.ignoreHold()
        session.noteHistoryRead()
        needsRedraw = true
    }

    /// The user typed, so what they type should be on screen. Program output
    /// does not do this: reading back through a build that is still printing
    /// would be impossible.
    func returnToBottom() {
        guard isScrolledBack else { return }
        isScrolledBack = false
        session.withTerminal { $0.scrollViewport(.bottom) }
        frameState.ignoreHold()
        needsRedraw = true
    }
}
