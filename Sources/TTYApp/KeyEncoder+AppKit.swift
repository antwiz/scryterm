import AppKit
import Carbon.HIToolbox
import TTYVT

/// The platform half of key encoding: AppKit's virtual key codes, modifier
/// flags and characters translated into the encoder's vocabulary. What the
/// key then sends is libghostty-vt's decision (`KeyEncoder`), never a table
/// here.
extension KeyEncoder {
    /// Encodes one AppKit key event, or returns nil when the key produces
    /// nothing (a bare modifier, or a key this terminal ignores in its
    /// current mode).
    ///
    /// `text` is what the key inserts when an input method decided it -- a
    /// composed é, a kana the user confirmed -- rather than the event's own
    /// characters. `composing` marks a key spent on a composition still in
    /// progress, which the encoder sends nothing for.
    public func encode(
        _ nsEvent: NSEvent, action: Action = .press, text: String? = nil, composing: Bool = false
    ) -> [UInt8]? {
        guard let key = Self.key(forVirtualKeyCode: nsEvent.keyCode) else { return nil }
        // AppKit has already applied the keyboard layout and any dead-key
        // composition, so the event's text is the right source rather than
        // deriving text from the physical key.
        return encode(
            key: key,
            modifiers: Self.modifiers(from: nsEvent.modifierFlags),
            text: text ?? Self.text(of: nsEvent) ?? "",
            unshifted: nsEvent.charactersIgnoringModifiers?.unicodeScalars.first,
            composing: composing,
            action: action)
    }

    /// The text to give the encoder for a key, as the encoder expects of an
    /// embedder. The reference is `NSEvent.ghosttyCharacters`, in the macOS
    /// app in libghostty-vt's source tree
    /// (`macos/Sources/Ghostty/NSEvent+Extension.swift`), not the library:
    ///
    /// - A lone control character -- Return, Tab, Control-A -- becomes what
    ///   the key types without Control. The encoder makes control codes
    ///   itself, and Return still needs its `\r` to encode at all once a
    ///   program turns on the Kitty protocol.
    /// - A lone character in U+F700-U+F8FF is AppKit's name for a function
    ///   key -- an arrow, Home, F1 -- not text. Handed over as text, it
    ///   made every arrow encode to nothing under the Kitty protocol, which
    ///   Claude Code turns on: its menus would not move.
    static func text(of event: NSEvent) -> String? {
        guard let characters = event.characters else { return nil }
        if characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first {
            if scalar.value < 0x20 {
                return event.characters(byApplyingModifiers: event.modifierFlags.subtracting(.control))
            }
            if (0xF700...0xF8FF).contains(scalar.value) { return nil }
        }
        return characters
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var modifiers: KeyModifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.alt) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.capsLock) { modifiers.insert(.capsLock) }
        return modifiers
    }

    /// Maps a macOS virtual key code to the encoder's physical key.
    ///
    /// These are *physical* positions, not characters: `kVK_ANSI_A` is the key
    /// where A sits on a US layout, whatever it types on the user's. That is
    /// the right vocabulary for an encoder, because a program asking about
    /// Ctrl-C means the key, and the text it would insert travels separately.
    static func key(forVirtualKeyCode code: UInt16) -> Key? {
        table[Int(code)]
    }

    private static let table: [Int: Key] = [
        kVK_ANSI_A: .a, kVK_ANSI_B: .b,
        kVK_ANSI_C: .c, kVK_ANSI_D: .d,
        kVK_ANSI_E: .e, kVK_ANSI_F: .f,
        kVK_ANSI_G: .g, kVK_ANSI_H: .h,
        kVK_ANSI_I: .i, kVK_ANSI_J: .j,
        kVK_ANSI_K: .k, kVK_ANSI_L: .l,
        kVK_ANSI_M: .m, kVK_ANSI_N: .n,
        kVK_ANSI_O: .o, kVK_ANSI_P: .p,
        kVK_ANSI_Q: .q, kVK_ANSI_R: .r,
        kVK_ANSI_S: .s, kVK_ANSI_T: .t,
        kVK_ANSI_U: .u, kVK_ANSI_V: .v,
        kVK_ANSI_W: .w, kVK_ANSI_X: .x,
        kVK_ANSI_Y: .y, kVK_ANSI_Z: .z,

        kVK_ANSI_0: .digit0, kVK_ANSI_1: .digit1,
        kVK_ANSI_2: .digit2, kVK_ANSI_3: .digit3,
        kVK_ANSI_4: .digit4, kVK_ANSI_5: .digit5,
        kVK_ANSI_6: .digit6, kVK_ANSI_7: .digit7,
        kVK_ANSI_8: .digit8, kVK_ANSI_9: .digit9,

        kVK_ANSI_Minus: .minus,
        kVK_ANSI_Equal: .equal,
        kVK_ANSI_LeftBracket: .bracketLeft,
        kVK_ANSI_RightBracket: .bracketRight,
        kVK_ANSI_Backslash: .backslash,
        kVK_ANSI_Semicolon: .semicolon,
        kVK_ANSI_Quote: .quote,
        kVK_ANSI_Comma: .comma,
        kVK_ANSI_Period: .period,
        kVK_ANSI_Slash: .slash,
        kVK_ANSI_Grave: .backquote,

        kVK_Return: .enter,
        kVK_Tab: .tab,
        kVK_Space: .space,
        kVK_Delete: .backspace,
        kVK_ForwardDelete: .delete,
        kVK_Escape: .escape,

        kVK_LeftArrow: .arrowLeft,
        kVK_RightArrow: .arrowRight,
        kVK_UpArrow: .arrowUp,
        kVK_DownArrow: .arrowDown,
        kVK_Home: .home,
        kVK_End: .end,
        kVK_PageUp: .pageUp,
        kVK_PageDown: .pageDown,

        kVK_F1: .f1, kVK_F2: .f2,
        kVK_F3: .f3, kVK_F4: .f4,
        kVK_F5: .f5, kVK_F6: .f6,
        kVK_F7: .f7, kVK_F8: .f8,
        kVK_F9: .f9, kVK_F10: .f10,
        kVK_F11: .f11, kVK_F12: .f12,

        kVK_ANSI_Keypad0: .numpad0,
        kVK_ANSI_Keypad1: .numpad1,
        kVK_ANSI_Keypad2: .numpad2,
        kVK_ANSI_Keypad3: .numpad3,
        kVK_ANSI_Keypad4: .numpad4,
        kVK_ANSI_Keypad5: .numpad5,
        kVK_ANSI_Keypad6: .numpad6,
        kVK_ANSI_Keypad7: .numpad7,
        kVK_ANSI_Keypad8: .numpad8,
        kVK_ANSI_Keypad9: .numpad9,
        kVK_ANSI_KeypadDecimal: .numpadDecimal,
        kVK_ANSI_KeypadMultiply: .numpadMultiply,
        kVK_ANSI_KeypadPlus: .numpadAdd,
        kVK_ANSI_KeypadMinus: .numpadSubtract,
        kVK_ANSI_KeypadDivide: .numpadDivide,
        kVK_ANSI_KeypadEnter: .numpadEnter,
        kVK_ANSI_KeypadEquals: .numpadEqual,
    ]
}
