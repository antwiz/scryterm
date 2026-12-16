internal import GhosttyVt

/// A focus report for a program that asked for them (mode 1004).
public enum FocusEvent: Sendable {
    case gained
    case lost

    /// The bytes for the pty: CSI I or CSI O.
    public func encoded() throws -> [UInt8] {
        let event = self == .gained ? GHOSTTY_FOCUS_GAINED : GHOSTTY_FOCUS_LOST
        var bytes = [UInt8](repeating: 0, count: 8)
        var written = 0
        try check(ghostty_focus_encode(event, &bytes, bytes.count, &written))
        return Array(bytes.prefix(written))
    }
}
