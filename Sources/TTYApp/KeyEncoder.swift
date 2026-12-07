import AppKit
import Carbon.HIToolbox
import GhosttyVt
import TTYVT

/// Turns AppKit key events into the bytes a terminal program expects.
///
/// This delegates to libghostty-vt's encoder rather than mapping keys to
/// escape sequences here. What a key produces is not a fixed table: it depends
/// on the terminal's current modes -- application cursor keys change what an
/// arrow sends, the Kitty keyboard protocol changes the encoding of everything
/// including key release, and `modifyOtherKeys` changes it again. The encoder
/// reads those modes straight off the terminal, so the answer stays correct as
/// programs change them.
///
/// What belongs here is the platform half: AppKit's virtual key codes and
/// modifier flags translated into the encoder's physical-key vocabulary.
public final class KeyEncoder {
    private let encoder: GhosttyKeyEncoder
    private let event: GhosttyKeyEvent

    /// Backing store for the event's UTF-8 text.
    ///
    /// `ghostty_key_event_set_utf8` borrows the pointer rather than copying
    /// it, and the header is explicit that the caller keeps the bytes alive
    /// "for the lifetime needed by the event". A buffer scoped to the setter
    /// call dangles by the time `encode` reads it, which shows up as typed
    /// characters arriving as garbage while every non-text key works.
    private let textBuffer = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 64)

    public init() throws {
        var encoder: GhosttyKeyEncoder?
        guard ghostty_key_encoder_new(nil, &encoder) == GHOSTTY_SUCCESS,
            let encoder
        else { throw KeyEncoderError.allocationFailed }
        self.encoder = encoder

        var event: GhosttyKeyEvent?
        let result = ghostty_key_event_new(nil, &event)
        guard result == GHOSTTY_SUCCESS, let event else {
            ghostty_key_encoder_free(encoder)
            throw KeyEncoderError.allocationFailed
        }
        self.event = event
    }

    deinit {
        ghostty_key_event_free(event)
        ghostty_key_encoder_free(encoder)
        textBuffer.deallocate()
    }

    public enum KeyEncoderError: Error {
        case allocationFailed
    }

    /// Syncs the encoder with the terminal's current modes.
    ///
    /// Must be called with the terminal lock held, and before each encode:
    /// a program can turn application cursor mode on between one keystroke
    /// and the next.
    public func sync(with terminal: Terminal) {
        _ = ghostty_key_encoder_set_from_terminal(encoder, terminal.handle)
    }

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

        _ = ghostty_key_event_set_action(event, action.cValue)
        _ = ghostty_key_event_set_key(event, key)
        _ = ghostty_key_event_set_mods(event, Self.mods(from: nsEvent.modifierFlags))
        _ = ghostty_key_event_set_composing(event, composing)

        // The text the key would insert, which is what the encoder emits for
        // ordinary typing. AppKit has already applied the keyboard layout and
        // any dead-key composition, so this is the right source rather than
        // deriving text from the physical key.
        let text = text ?? Self.text(of: nsEvent) ?? ""
        if !text.isEmpty {
            let utf8 = Array(text.utf8)
            let count = min(utf8.count, textBuffer.count)
            for index in 0..<count {
                textBuffer[index] = utf8[index]
            }
            _ = ghostty_key_event_set_utf8(event, GhosttyString(ptr: textBuffer.baseAddress, len: count))
        } else {
            _ = ghostty_key_event_set_utf8(event, GhosttyString(ptr: nil, len: 0))
        }

        // The codepoint the key produces with no modifiers applied. The Kitty
        // protocol reports it so a program can tell Ctrl-Shift-A from Ctrl-A
        // on layouts where shift changes the character.
        if let unshifted = nsEvent.charactersIgnoringModifiers?.unicodeScalars.first {
            _ = ghostty_key_event_set_unshifted_codepoint(event, unshifted.value)
        } else {
            _ = ghostty_key_event_set_unshifted_codepoint(event, 0)
        }

        var buffer = [UInt8](repeating: 0, count: 128)
        var length = 0
        let result = buffer.withUnsafeMutableBufferPointer { pointer in
            ghostty_key_encoder_encode(
                encoder, event, pointer.baseAddress, pointer.count, &length
            )
        }
        guard result == GHOSTTY_SUCCESS, length > 0 else { return nil }
        return Array(buffer[0..<length])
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

    public enum Action: Sendable {
        case press
        case release
        case repeatKey

        var cValue: GhosttyKeyAction {
            switch self {
            case .press: return GHOSTTY_KEY_ACTION_PRESS
            case .release: return GHOSTTY_KEY_ACTION_RELEASE
            case .repeatKey: return GHOSTTY_KEY_ACTION_REPEAT
            }
        }
    }

    // MARK: - Platform translation

    static func mods(from flags: NSEvent.ModifierFlags) -> GhosttyMods {
        var mods: GhosttyMods = 0
        if flags.contains(.shift) { mods |= GhosttyMods(GHOSTTY_MODS_SHIFT) }
        if flags.contains(.control) { mods |= GhosttyMods(GHOSTTY_MODS_CTRL) }
        if flags.contains(.option) { mods |= GhosttyMods(GHOSTTY_MODS_ALT) }
        if flags.contains(.command) { mods |= GhosttyMods(GHOSTTY_MODS_SUPER) }
        if flags.contains(.capsLock) { mods |= GhosttyMods(GHOSTTY_MODS_CAPS_LOCK) }
        return mods
    }

    /// Maps a macOS virtual key code to the encoder's physical key.
    ///
    /// These are *physical* positions, not characters: `kVK_ANSI_A` is the key
    /// where A sits on a US layout, whatever it types on the user's. That is
    /// the right vocabulary for an encoder, because a program asking about
    /// Ctrl-C means the key, and the text it would insert travels separately.
    static func key(forVirtualKeyCode code: UInt16) -> GhosttyKey? {
        table[Int(code)]
    }

    private static let table: [Int: GhosttyKey] = [
        kVK_ANSI_A: GHOSTTY_KEY_A, kVK_ANSI_B: GHOSTTY_KEY_B,
        kVK_ANSI_C: GHOSTTY_KEY_C, kVK_ANSI_D: GHOSTTY_KEY_D,
        kVK_ANSI_E: GHOSTTY_KEY_E, kVK_ANSI_F: GHOSTTY_KEY_F,
        kVK_ANSI_G: GHOSTTY_KEY_G, kVK_ANSI_H: GHOSTTY_KEY_H,
        kVK_ANSI_I: GHOSTTY_KEY_I, kVK_ANSI_J: GHOSTTY_KEY_J,
        kVK_ANSI_K: GHOSTTY_KEY_K, kVK_ANSI_L: GHOSTTY_KEY_L,
        kVK_ANSI_M: GHOSTTY_KEY_M, kVK_ANSI_N: GHOSTTY_KEY_N,
        kVK_ANSI_O: GHOSTTY_KEY_O, kVK_ANSI_P: GHOSTTY_KEY_P,
        kVK_ANSI_Q: GHOSTTY_KEY_Q, kVK_ANSI_R: GHOSTTY_KEY_R,
        kVK_ANSI_S: GHOSTTY_KEY_S, kVK_ANSI_T: GHOSTTY_KEY_T,
        kVK_ANSI_U: GHOSTTY_KEY_U, kVK_ANSI_V: GHOSTTY_KEY_V,
        kVK_ANSI_W: GHOSTTY_KEY_W, kVK_ANSI_X: GHOSTTY_KEY_X,
        kVK_ANSI_Y: GHOSTTY_KEY_Y, kVK_ANSI_Z: GHOSTTY_KEY_Z,

        kVK_ANSI_0: GHOSTTY_KEY_DIGIT_0, kVK_ANSI_1: GHOSTTY_KEY_DIGIT_1,
        kVK_ANSI_2: GHOSTTY_KEY_DIGIT_2, kVK_ANSI_3: GHOSTTY_KEY_DIGIT_3,
        kVK_ANSI_4: GHOSTTY_KEY_DIGIT_4, kVK_ANSI_5: GHOSTTY_KEY_DIGIT_5,
        kVK_ANSI_6: GHOSTTY_KEY_DIGIT_6, kVK_ANSI_7: GHOSTTY_KEY_DIGIT_7,
        kVK_ANSI_8: GHOSTTY_KEY_DIGIT_8, kVK_ANSI_9: GHOSTTY_KEY_DIGIT_9,

        kVK_ANSI_Minus: GHOSTTY_KEY_MINUS,
        kVK_ANSI_Equal: GHOSTTY_KEY_EQUAL,
        kVK_ANSI_LeftBracket: GHOSTTY_KEY_BRACKET_LEFT,
        kVK_ANSI_RightBracket: GHOSTTY_KEY_BRACKET_RIGHT,
        kVK_ANSI_Backslash: GHOSTTY_KEY_BACKSLASH,
        kVK_ANSI_Semicolon: GHOSTTY_KEY_SEMICOLON,
        kVK_ANSI_Quote: GHOSTTY_KEY_QUOTE,
        kVK_ANSI_Comma: GHOSTTY_KEY_COMMA,
        kVK_ANSI_Period: GHOSTTY_KEY_PERIOD,
        kVK_ANSI_Slash: GHOSTTY_KEY_SLASH,
        kVK_ANSI_Grave: GHOSTTY_KEY_BACKQUOTE,

        kVK_Return: GHOSTTY_KEY_ENTER,
        kVK_Tab: GHOSTTY_KEY_TAB,
        kVK_Space: GHOSTTY_KEY_SPACE,
        kVK_Delete: GHOSTTY_KEY_BACKSPACE,
        kVK_ForwardDelete: GHOSTTY_KEY_DELETE,
        kVK_Escape: GHOSTTY_KEY_ESCAPE,

        kVK_LeftArrow: GHOSTTY_KEY_ARROW_LEFT,
        kVK_RightArrow: GHOSTTY_KEY_ARROW_RIGHT,
        kVK_UpArrow: GHOSTTY_KEY_ARROW_UP,
        kVK_DownArrow: GHOSTTY_KEY_ARROW_DOWN,
        kVK_Home: GHOSTTY_KEY_HOME,
        kVK_End: GHOSTTY_KEY_END,
        kVK_PageUp: GHOSTTY_KEY_PAGE_UP,
        kVK_PageDown: GHOSTTY_KEY_PAGE_DOWN,

        kVK_F1: GHOSTTY_KEY_F1, kVK_F2: GHOSTTY_KEY_F2,
        kVK_F3: GHOSTTY_KEY_F3, kVK_F4: GHOSTTY_KEY_F4,
        kVK_F5: GHOSTTY_KEY_F5, kVK_F6: GHOSTTY_KEY_F6,
        kVK_F7: GHOSTTY_KEY_F7, kVK_F8: GHOSTTY_KEY_F8,
        kVK_F9: GHOSTTY_KEY_F9, kVK_F10: GHOSTTY_KEY_F10,
        kVK_F11: GHOSTTY_KEY_F11, kVK_F12: GHOSTTY_KEY_F12,

        kVK_ANSI_Keypad0: GHOSTTY_KEY_NUMPAD_0,
        kVK_ANSI_Keypad1: GHOSTTY_KEY_NUMPAD_1,
        kVK_ANSI_Keypad2: GHOSTTY_KEY_NUMPAD_2,
        kVK_ANSI_Keypad3: GHOSTTY_KEY_NUMPAD_3,
        kVK_ANSI_Keypad4: GHOSTTY_KEY_NUMPAD_4,
        kVK_ANSI_Keypad5: GHOSTTY_KEY_NUMPAD_5,
        kVK_ANSI_Keypad6: GHOSTTY_KEY_NUMPAD_6,
        kVK_ANSI_Keypad7: GHOSTTY_KEY_NUMPAD_7,
        kVK_ANSI_Keypad8: GHOSTTY_KEY_NUMPAD_8,
        kVK_ANSI_Keypad9: GHOSTTY_KEY_NUMPAD_9,
        kVK_ANSI_KeypadDecimal: GHOSTTY_KEY_NUMPAD_DECIMAL,
        kVK_ANSI_KeypadMultiply: GHOSTTY_KEY_NUMPAD_MULTIPLY,
        kVK_ANSI_KeypadPlus: GHOSTTY_KEY_NUMPAD_ADD,
        kVK_ANSI_KeypadMinus: GHOSTTY_KEY_NUMPAD_SUBTRACT,
        kVK_ANSI_KeypadDivide: GHOSTTY_KEY_NUMPAD_DIVIDE,
        kVK_ANSI_KeypadEnter: GHOSTTY_KEY_NUMPAD_ENTER,
        kVK_ANSI_KeypadEquals: GHOSTTY_KEY_NUMPAD_EQUAL,
    ]
}
