import Carbon.HIToolbox
import Foundation

/// macOS's secure event input: while it is on, no other program can watch
/// the keyboard.
///
/// It is one switch for the whole login session, not a property of a view,
/// and it also stops text expanders and the like. So it is on only while the
/// pane the user is typing into is reading a password, and whichever pane
/// turned it on is the one that turns it off.
@MainActor
public final class SecureInput {
    public static let shared = SecureInput(
        enable: { EnableSecureEventInput() == noErr }, disable: { DisableSecureEventInput() })

    /// The `secure-keyboard-entry` setting.
    public var isAllowed = true {
        didSet { if !isAllowed { release() } }
    }
    public private(set) var isOn = false

    private weak var holder: TerminalView?
    private let enable: () -> Bool
    private let disable: () -> Void

    init(enable: @escaping () -> Bool, disable: @escaping () -> Void) {
        self.enable = enable
        self.disable = disable
    }

    /// `view` has the keyboard and is reading a password, or no longer is.
    func update(_ view: TerminalView, readingPassword: Bool) {
        guard readingPassword, isAllowed else {
            // Another pane's prompt is not this one's to end.
            if holder === view || holder == nil { release() }
            return
        }
        holder = view
        // The calls are counted: a second enable would outlive one disable.
        if !isOn { isOn = enable() }
    }

    private func release() {
        holder = nil
        guard isOn else { return }
        isOn = false
        disable()
    }
}

extension TerminalView {
    /// Looks at whether a password is being read here, when that may have
    /// changed: output came or stopped, focus moved, or the window's beat,
    /// for a program that turned echo off after its last output.
    func refreshSecureInput() {
        secureInput.update(self, readingPassword: isFocusedForReporting && session.process.isReadingPassword)
    }
}
