internal import GhosttyVt

extension Terminal {
    /// The DEC private modes the wrapper reads or sets. The header's mode
    /// constants are macros over an inline constructor, and macros do not
    /// reach Swift, so the numbers are written out once, here.
    enum DECMode: UInt16 {
        /// Focus reports: CSI I and CSI O as the terminal gains and loses it.
        case focusReporting = 1004
        /// Bracketed paste: pasted text wrapped in markers.
        case bracketedPaste = 2004
        /// Synchronized output: the program holds the screen while it redraws.
        case synchronizedOutput = 2026
        /// Colour scheme reports: told when the terminal turns light or dark.
        case colorSchemeReports = 2031

        var mode: GhosttyMode { ghostty_mode_new(rawValue, false) }
    }

    /// Whether a mode is currently set.
    func isModeEnabled(_ mode: GhosttyMode) -> Bool {
        var value = GhosttyTerminalModeConfig()
        value.mode = mode
        guard hasValue(ghostty_terminal_get(handle, GHOSTTY_TERMINAL_DATA_MODE, &value)) else { return false }
        return value.value
    }

    func isEnabled(_ mode: DECMode) -> Bool { isModeEnabled(mode.mode) }

    /// Sets a mode as a program would, without the program.
    func set(_ mode: DECMode, _ enabled: Bool) {
        var value = GhosttyTerminalModeConfig()
        value.mode = mode.mode
        value.value = enabled
        expect(ghostty_terminal_set(handle, GHOSTTY_TERMINAL_OPT_MODE, &value))
    }

    /// Whether the program wraps pastes in bracketed-paste markers, so it
    /// can tell pasted text from typed text.
    public var isBracketedPasteEnabled: Bool { isEnabled(.bracketedPaste) }

    /// Whether the program asked to be told when the terminal gains or loses
    /// focus.
    public var isFocusReportingEnabled: Bool { isEnabled(.focusReporting) }

    /// Whether a program is holding the screen now.
    public var isRenderHeld: Bool { isEnabled(.synchronizedOutput) }
}
