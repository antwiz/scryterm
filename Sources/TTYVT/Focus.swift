import GhosttyVt

/// A focus report for a program that asked for them (mode 1004).
public enum FocusEvent: Sendable {
    case gained
    case lost

    /// The bytes for the pty: CSI I or CSI O.
    public func encoded() throws -> [UInt8] {
        let event = self == .gained ? GHOSTTY_FOCUS_GAINED : GHOSTTY_FOCUS_LOST
        var bytes = [CChar](repeating: 0, count: 8)
        var written = 0
        try check(ghostty_focus_encode(event, &bytes, bytes.count, &written))
        return bytes.prefix(written).map { UInt8(bitPattern: $0) }
    }
}

extension Terminal {
    /// Whether the program asked to be told when the terminal gains or loses
    /// focus. 1004 is a literal for the reason `isBracketedPasteEnabled`'s
    /// 2004 is: the mode constants are macros, which do not reach Swift.
    public var isFocusReportingEnabled: Bool {
        isModeEnabled(ghostty_mode_new(1004, false))
    }
}
