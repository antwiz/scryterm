import AppKit
import Carbon.HIToolbox
import TTYVT
import Testing

@testable import TTYApp

/// Builds a synthetic key event the way AppKit would deliver one.
private func keyEvent(
    keyCode: Int,
    characters: String,
    unmodified: String? = nil,
    modifiers: NSEvent.ModifierFlags = []
) -> NSEvent {
    NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifiers,
        timestamp: 0,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: unmodified ?? characters,
        isARepeat: false,
        keyCode: UInt16(keyCode)
    )!
}

private func encode(
    _ event: NSEvent,
    terminal: Terminal,
    action: KeyEncoder.Action = .press
) throws -> [UInt8]? {
    let encoder = try KeyEncoder()
    encoder.sync(with: terminal)
    return encoder.encode(event, action: action)
}

private func text(_ bytes: [UInt8]?) -> String {
    String(decoding: bytes ?? [], as: UTF8.self)
}

@Test func ordinaryTypingProducesItsText() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    let bytes = try encode(keyEvent(keyCode: kVK_ANSI_A, characters: "a"), terminal: terminal)
    #expect(text(bytes) == "a")
}

@Test func shiftedTypingProducesTheShiftedText() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    let bytes = try encode(
        keyEvent(keyCode: kVK_ANSI_A, characters: "A", unmodified: "a", modifiers: .shift),
        terminal: terminal
    )
    #expect(text(bytes) == "A")
}

@Test func controlCombinationsBecomeControlCodes() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    // Ctrl-C is how a terminal interrupts, and it has to be byte 0x03 --
    // the kernel's line discipline turns that into SIGINT.
    let interrupt = try encode(
        keyEvent(keyCode: kVK_ANSI_C, characters: "\u{3}", unmodified: "c", modifiers: .control),
        terminal: terminal
    )
    #expect(interrupt == [0x03])

    let endOfFile = try encode(
        keyEvent(keyCode: kVK_ANSI_D, characters: "\u{4}", unmodified: "d", modifiers: .control),
        terminal: terminal
    )
    #expect(endOfFile == [0x04])
}

@Test func namedKeysProduceTheirBytes() throws {
    let terminal = try Terminal(columns: 20, rows: 5)

    // Carriage return, not newline: the tty's ONLCR turns it into both.
    #expect(try encode(keyEvent(keyCode: kVK_Return, characters: "\r"), terminal: terminal) == [0x0D])
    #expect(try encode(keyEvent(keyCode: kVK_Tab, characters: "\t"), terminal: terminal) == [0x09])
    #expect(try encode(keyEvent(keyCode: kVK_Escape, characters: "\u{1b}"), terminal: terminal) == [0x1B])
    // DEL, not BS: what a terminal's backspace has sent since the VT220.
    #expect(try encode(keyEvent(keyCode: kVK_Delete, characters: "\u{8}"), terminal: terminal) == [0x7F])
}

@Test func arrowKeysFollowApplicationCursorMode() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    let up = keyEvent(keyCode: kVK_UpArrow, characters: "\u{F700}")

    // Normal mode: CSI A.
    #expect(text(try encode(up, terminal: terminal)) == "\u{1b}[A")

    // DECCKM on. This is exactly why encoding goes through libghostty-vt
    // rather than a table here: the same key now means something different,
    // and only the terminal knows.
    terminal.write("\u{1b}[?1h")
    #expect(text(try encode(up, terminal: terminal)) == "\u{1b}OA")

    terminal.write("\u{1b}[?1l")
    #expect(text(try encode(up, terminal: terminal)) == "\u{1b}[A")
}

@Test func syncMustHappenAfterAModeChange() throws {
    // An encoder synced before the mode change keeps the old answer, which is
    // why the view syncs on every keystroke rather than once at startup.
    let terminal = try Terminal(columns: 20, rows: 5)
    let encoder = try KeyEncoder()
    encoder.sync(with: terminal)

    terminal.write("\u{1b}[?1h")
    let stale = encoder.encode(keyEvent(keyCode: kVK_UpArrow, characters: "\u{F700}"))
    #expect(text(stale) == "\u{1b}[A", "a stale encoder reports the old mode")

    encoder.sync(with: terminal)
    let fresh = encoder.encode(keyEvent(keyCode: kVK_UpArrow, characters: "\u{F700}"))
    #expect(text(fresh) == "\u{1b}OA")
}

@Test func functionAndNavigationKeysEncode() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    for (keyCode, character, expected) in [
        (kVK_F1, "\u{F704}", "\u{1b}OP"), (kVK_PageUp, "\u{F72C}", "\u{1b}[5~"),
        (kVK_Home, "\u{F729}", "\u{1b}[H"), (kVK_ForwardDelete, "\u{F728}", "\u{1b}[3~"),
    ] {
        let bytes = try encode(keyEvent(keyCode: keyCode, characters: character), terminal: terminal)
        let encoded = try #require(bytes)
        #expect(String(decoding: encoded, as: UTF8.self) == expected)
    }
}

@Test func keyReleaseIsSilentWithoutTheKittyProtocol() throws {
    // Release events only reach a program that asked for them. Sending
    // anything otherwise would inject garbage into every shell.
    let terminal = try Terminal(columns: 20, rows: 5)
    let bytes = try encode(
        keyEvent(keyCode: kVK_ANSI_A, characters: "a"), terminal: terminal, action: .release
    )
    #expect(bytes == nil || bytes!.isEmpty)
}

@Test func keyReleaseReachesAProgramThatAsksForIt() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    // Kitty keyboard protocol, with report-event-types set.
    terminal.write("\u{1b}[>3u")
    let bytes = try encode(
        keyEvent(keyCode: kVK_ANSI_A, characters: "a"), terminal: terminal, action: .release
    )
    #expect(bytes.map { String(decoding: $0, as: UTF8.self) } == "\u{1b}[97;1:3u", "a, released")
}

@Test func modifierFlagsTranslate() {
    #expect(KeyEncoder.modifiers(from: []) == [])
    #expect(KeyEncoder.modifiers(from: .shift) == .shift)
    #expect(KeyEncoder.modifiers(from: .control) == .control)
    #expect(KeyEncoder.modifiers(from: .option) == .alt)
    #expect(KeyEncoder.modifiers(from: .command) == .command)
    #expect(KeyEncoder.modifiers(from: [.shift, .control]) == [.shift, .control])
}

@Test func theKeyTableCoversWhatATerminalNeeds() {
    // Physical positions, not characters: kVK_ANSI_A is the key where A sits
    // on a US layout, whatever it types on the user's.
    #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(kVK_ANSI_A)) == .a)
    #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(kVK_UpArrow)) == .arrowUp)
    #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(kVK_Return)) == .enter)
    #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(kVK_ANSI_KeypadEnter)) == .numpadEnter)
    // A key we do not map returns nil rather than a wrong guess.
    #expect(KeyEncoder.key(forVirtualKeyCode: 999) == nil)
}

@Test func everyLetterAndDigitIsMapped() {
    let letters = [
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
        kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
        kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z,
    ]
    for code in letters {
        #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(code)) != nil, "unmapped letter \(code)")
    }
    let digits = [
        kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
        kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
    for code in digits {
        #expect(KeyEncoder.key(forVirtualKeyCode: UInt16(code)) != nil, "unmapped digit \(code)")
    }
    // Each to a key of its own: a table with a line copied and not changed
    // maps every code and types the wrong letter.
    let keys = (letters + digits).compactMap { KeyEncoder.key(forVirtualKeyCode: UInt16($0)) }
    #expect(Set(keys).count == letters.count + digits.count)
}

@Test func arrowKeysStillEncodeUnderTheKittyProtocol() throws {
    // AppKit names an arrow with a private-use character (U+F700 for up).
    // Handed to the encoder as text, it made every arrow encode to nothing
    // once a program turned the Kitty protocol on -- Claude Code does, and
    // its menus would not move.
    let up = keyEvent(keyCode: kVK_UpArrow, characters: "\u{F700}", modifiers: [.numericPad, .function])
    let down = keyEvent(keyCode: kVK_DownArrow, characters: "\u{F701}", modifiers: [.numericPad, .function])
    let terminal = try Terminal(columns: 20, rows: 5)
    terminal.write("\u{1b}[>1u")
    #expect(text(try encode(up, terminal: terminal)) == "\u{1b}[A")
    #expect(text(try encode(down, terminal: terminal)) == "\u{1b}[B")

    // With event types reported, a press says so and a release follows.
    terminal.write("\u{1b}[=3u")
    #expect(text(try encode(up, terminal: terminal)) == "\u{1b}[1;1:1A")
    #expect(text(try encode(up, terminal: terminal, action: .release)) == "\u{1b}[1;1:3A")
}

@Test func returnKeepsItsTextUnderTheKittyProtocol() throws {
    let terminal = try Terminal(columns: 20, rows: 5)
    terminal.write("\u{1b}[>1u")
    #expect(try encode(keyEvent(keyCode: kVK_Return, characters: "\r"), terminal: terminal) == [0x0D])
}
