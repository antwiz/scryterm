internal import GhosttyVt

/// Modifier keys held during a key or mouse event.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let shift = KeyModifiers(rawValue: UInt16(GHOSTTY_MODS_SHIFT))
    public static let control = KeyModifiers(rawValue: UInt16(GHOSTTY_MODS_CTRL))
    public static let alt = KeyModifiers(rawValue: UInt16(GHOSTTY_MODS_ALT))
    /// The super key: Command on a Mac.
    public static let command = KeyModifiers(rawValue: UInt16(GHOSTTY_MODS_SUPER))
    public static let capsLock = KeyModifiers(rawValue: UInt16(GHOSTTY_MODS_CAPS_LOCK))
}

/// Turns key events into the bytes a terminal program expects.
///
/// What a key produces is not a fixed table: it depends on the terminal's
/// current modes -- application cursor keys change what an arrow sends, the
/// Kitty keyboard protocol changes the encoding of everything including key
/// release, and `modifyOtherKeys` changes it again. The encoder reads those
/// modes straight off the terminal (`sync(with:)`), so the answer stays
/// correct as programs change them.
///
/// The platform half -- which physical key an event names, which modifiers
/// it holds, what text it typed -- is the app's; this takes the result.
public final class KeyEncoder {
    private let encoder: GhosttyKeyEncoder
    private let event: GhosttyKeyEvent

    /// Backing store for the event's text.
    ///
    /// `ghostty_key_event_set_utf8` borrows the pointer rather than copying
    /// it: the bytes must stay valid until the event is freed or its text is
    /// set again. A buffer scoped to the setter call dangles by the time
    /// `encode` reads it, which shows up as typed characters arriving as
    /// garbage while every non-text key works. It grows for a long commit
    /// from an input method rather than cut one short.
    private var text = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: 64)

    public init() throws {
        var encoder: GhosttyKeyEncoder?
        try check(ghostty_key_encoder_new(nil, &encoder))
        guard let encoder else { throw VTError.outOfMemory }
        var event: GhosttyKeyEvent?
        let result = ghostty_key_event_new(nil, &event)
        guard result == GHOSTTY_SUCCESS, let event else {
            ghostty_key_encoder_free(encoder)
            throw VTError(result == GHOSTTY_SUCCESS ? GHOSTTY_OUT_OF_MEMORY : result)
        }
        self.encoder = encoder
        self.event = event
    }

    deinit {
        // The event first: it borrows `text`.
        ghostty_key_event_free(event)
        ghostty_key_encoder_free(encoder)
        text.deallocate()
    }

    public enum Action: Sendable {
        case press
        case release
        case repeatKey

        var c: GhosttyKeyAction {
            switch self {
            case .press: GHOSTTY_KEY_ACTION_PRESS
            case .release: GHOSTTY_KEY_ACTION_RELEASE
            case .repeatKey: GHOSTTY_KEY_ACTION_REPEAT
            }
        }
    }

    /// Syncs the encoder with the terminal's current modes.
    ///
    /// Must be called with the terminal lock held, and before each encode:
    /// a program can turn application cursor mode on between one keystroke
    /// and the next.
    public func sync(with terminal: Terminal) {
        expect(ghostty_key_encoder_set_from_terminal(encoder, terminal.handle))
    }

    /// Encodes one key, or returns nil when it produces nothing (a bare
    /// modifier, or a key the terminal ignores in its current mode).
    ///
    /// - Parameters:
    ///   - text: what the key inserts, as the platform's keyboard layout and
    ///     input method decided it; empty for a key that types nothing.
    ///   - unshifted: what the key types with no modifiers. The Kitty
    ///     protocol reports it, so a program can tell Ctrl-Shift-A from
    ///     Ctrl-A on layouts where Shift changes the character.
    ///   - composing: the key was spent on a composition still in
    ///     progress, which sends nothing.
    public func encode(
        key: Key, modifiers: KeyModifiers, text: String, unshifted: Unicode.Scalar?,
        composing: Bool = false, action: Action = .press
    ) -> [UInt8]? {
        expect(ghostty_key_event_set_action(event, action.c))
        expect(ghostty_key_event_set_key(event, key.c))
        expect(ghostty_key_event_set_mods(event, modifiers.rawValue))
        expect(ghostty_key_event_set_composing(event, composing))
        expect(ghostty_key_event_set_utf8(event, borrow(text)))
        expect(ghostty_key_event_set_unshifted_codepoint(event, unshifted?.value ?? 0))
        let bytes = encodeGrowing(capacity: 128) { out, written in
            ghostty_key_encoder_encode(encoder, event, out.baseAddress, out.count, &written)
        }
        return bytes?.isEmpty == false ? bytes : nil
    }

    /// Copies `string` into `text`, growing it if need be, and returns the
    /// view the event borrows.
    private func borrow(_ string: String) -> GhosttyString {
        let utf8 = string.utf8
        guard !utf8.isEmpty else { return GhosttyString(ptr: nil, len: 0) }
        if utf8.count > text.count {
            text.deallocate()
            text = .allocate(capacity: utf8.count)
        }
        let (_, written) = text.initialize(from: utf8)
        return GhosttyString(ptr: text.baseAddress, len: written)
    }
}
