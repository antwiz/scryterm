import Foundation

extension TerminalView {
    /// Types a command into a new pane's shell once it has drawn its
    /// prompt. The pty would hold it from the start, but the tty echoes
    /// type-ahead before the line editor runs, and the command shows twice.
    /// Three seconds at most: a shell that prints nothing still gets it.
    public func send(afterPrompt command: String) {
        Task { @MainActor [weak self] in
            for _ in 0..<100 {
                guard let self else { return }
                if self.session.withTerminal({ (try? $0.text())?.isEmpty == false }) { break }
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? self?.session.send(command + "\r")
        }
    }
}
