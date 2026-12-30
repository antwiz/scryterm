import AppKit
import Carbon.HIToolbox

/// A key and its modifiers, as written in the config file: `ctrl+grave`,
/// ``cmd+shift+t``, ``alt+space``.
///
/// Keys are named by their position on an ANSI keyboard, because a global
/// hotkey is registered by key code: `grave` is the key left of 1 whatever
/// it types on this layout.
public struct HotKey: Equatable, Sendable {
    public let keyCode: UInt32
    /// Carbon modifier flags (`cmdKey`, `optionKey`, …).
    public let modifiers: UInt32

    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // "ctrl++" names the plus key... which has no ANSI key of its own;
        // the last part is the key, anything empty is a typo.
        guard let key = parts.last, !key.isEmpty, let code = Self.keys[key] else { return nil }
        var modifiers: UInt32 = 0
        for name in parts.dropLast() {
            guard let flag = Self.modifierNames[name] else { return nil }
            modifiers |= flag
        }
        // A bare key would be taken from every app: typing it anywhere
        // would open the terminal.
        guard modifiers != 0 || key.hasPrefix("f") && key.count > 1 else { return nil }
        self.keyCode = code
        self.modifiers = modifiers
    }

    /// The key an event presses, or nil when it is no use as a global one:
    /// Shift alone with a letter is typing, and a key with no name could not
    /// be written in the file.
    @MainActor init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        for (flag, carbon, _, _) in Self.modifierOrder where flags.contains(flag) { modifiers |= carbon }
        let code = UInt32(event.keyCode)
        guard let name = Self.names[code] else { return nil }
        let isFunctionKey = name.count > 1 && name.hasPrefix("f")
        guard modifiers & ~UInt32(shiftKey) != 0 || isFunctionKey else { return nil }
        self.keyCode = code
        self.modifiers = modifiers
    }

    /// The key as the config file writes it: `ctrl+grave`.
    var text: String {
        (Self.modifierOrder.filter { modifiers & $0.1 != 0 }.map(\.2) + [Self.names[keyCode] ?? ""])
            .joined(separator: "+")
    }

    /// The key as menus show it: ``⌃` ``.
    var symbols: String {
        let key =
            switch Int(keyCode) {
            case kVK_Space: "Space"
            case kVK_Return: "↩"
            case kVK_Tab: "⇥"
            case kVK_Escape: "⎋"
            default:
                // A key that types something has a one-character name too.
                Self.keys.first { $0.value == keyCode && $0.key.count == 1 }?.key.uppercased()
                    ?? Self.names[keyCode]?.uppercased() ?? ""
            }
        return Self.modifierOrder.filter { modifiers & $0.1 != 0 }.map(\.3).joined() + key
    }

    /// In the order macOS lists them, with each one's name in the file.
    private static let modifierOrder: [(NSEvent.ModifierFlags, UInt32, String, String)] = [
        (.control, UInt32(controlKey), "ctrl", "⌃"), (.option, UInt32(optionKey), "alt", "⌥"),
        (.shift, UInt32(shiftKey), "shift", "⇧"), (.command, UInt32(cmdKey), "cmd", "⌘"),
    ]

    /// One name for each key: a word where it has one, since `ctrl+-` reads
    /// as a slip.
    private static let names: [UInt32: String] = Dictionary(
        keys.map { ($0.value, $0.key) }
    ) { a, b in
        if (a.count == 1) != (b.count == 1) { return a.count == 1 ? b : a }
        return (a.count, a) < (b.count, b) ? a : b
    }

    private static let modifierNames: [String: UInt32] = [
        "cmd": UInt32(cmdKey), "command": UInt32(cmdKey), "super": UInt32(cmdKey),
        "ctrl": UInt32(controlKey), "control": UInt32(controlKey),
        "alt": UInt32(optionKey), "opt": UInt32(optionKey), "option": UInt32(optionKey),
        "shift": UInt32(shiftKey),
    ]

    private static let keys: [String: UInt32] = {
        var keys: [String: UInt32] = [
            "grave": UInt32(kVK_ANSI_Grave), "`": UInt32(kVK_ANSI_Grave), "backtick": UInt32(kVK_ANSI_Grave),
            "space": UInt32(kVK_Space), "return": UInt32(kVK_Return), "enter": UInt32(kVK_Return),
            "tab": UInt32(kVK_Tab), "escape": UInt32(kVK_Escape),
            "minus": UInt32(kVK_ANSI_Minus), "-": UInt32(kVK_ANSI_Minus),
            "equal": UInt32(kVK_ANSI_Equal), "=": UInt32(kVK_ANSI_Equal),
            "comma": UInt32(kVK_ANSI_Comma), ",": UInt32(kVK_ANSI_Comma),
            "period": UInt32(kVK_ANSI_Period), ".": UInt32(kVK_ANSI_Period),
            "slash": UInt32(kVK_ANSI_Slash), "/": UInt32(kVK_ANSI_Slash),
            "semicolon": UInt32(kVK_ANSI_Semicolon), ";": UInt32(kVK_ANSI_Semicolon),
            "quote": UInt32(kVK_ANSI_Quote), "'": UInt32(kVK_ANSI_Quote),
            "backslash": UInt32(kVK_ANSI_Backslash), "\\": UInt32(kVK_ANSI_Backslash),
            "bracketleft": UInt32(kVK_ANSI_LeftBracket), "[": UInt32(kVK_ANSI_LeftBracket),
            "bracketright": UInt32(kVK_ANSI_RightBracket), "]": UInt32(kVK_ANSI_RightBracket),
        ]
        let letters: [Int] = [
            kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F, kVK_ANSI_G,
            kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N,
            kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U,
            kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
        ]
        for (offset, code) in letters.enumerated() {
            keys[String(UnicodeScalar(UInt8(ascii: "a") + UInt8(offset)))] = UInt32(code)
        }
        let digits: [Int] = [
            kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
            kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        ]
        for (digit, code) in digits.enumerated() { keys[String(digit)] = UInt32(code) }
        let functions: [Int] = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
            kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        ]
        for (index, code) in functions.enumerated() { keys["f\(index + 1)"] = UInt32(code) }
        return keys
    }()
}

/// A key combination that reaches this app whichever app is frontmost.
///
/// Carbon's `RegisterEventHotKey`, which is still how this is done: it needs
/// no Accessibility permission, unlike a global event monitor, and the key is
/// taken from other apps rather than merely observed, so it does not also
/// type a backtick into whatever was frontmost. Unregistered when released.
@MainActor
public final class GlobalHotKey {
    private var reference: EventHotKeyRef?
    private let id: UInt32

    /// Actions by hotkey id. Carbon's callback is a C function and can carry
    /// no context but the id.
    private static var actions: [UInt32: @MainActor () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handler: EventHandlerRef?

    /// Nil when the combination is already taken, by this app or another.
    public init?(_ key: HotKey, action: @escaping @MainActor () -> Void) {
        Self.installHandler()
        id = Self.nextID
        Self.nextID += 1
        let hotKeyID = EventHotKeyID(signature: OSType(0x7474_7974), id: id)  // 'ttyt'
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key.keyCode, key.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &reference
        )
        guard status == noErr, let reference else { return nil }
        self.reference = reference
        Self.actions[id] = action
    }

    /// Releases the key for other apps.
    public func unregister() {
        guard let reference else { return }
        UnregisterEventHotKey(reference)
        self.reference = nil
        Self.actions[id] = nil
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID
                )
                guard status == noErr else { return status }
                let id = hotKeyID.id
                // Carbon delivers hotkeys on the main thread's event loop.
                MainActor.assumeIsolated { GlobalHotKey.actions[id]?() }
                return noErr
            }, 1, &pressed, nil, &handler)
    }
}
