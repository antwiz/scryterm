import Testing

@testable import TTYVT

private func encode(
    _ key: Key, text: String, modifiers: KeyModifiers = [], unshifted: Unicode.Scalar? = nil,
    on terminal: Terminal
) throws -> String {
    let encoder = try KeyEncoder()
    encoder.sync(with: terminal)
    let bytes = encoder.encode(key: key, modifiers: modifiers, text: text, unshifted: unshifted)
    return String(decoding: bytes ?? [], as: UTF8.self)
}

@Test func aKeyEncodesThroughTheBindingsAlone() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    #expect(try encode(.a, text: "a", on: terminal) == "a")
    #expect(try encode(.c, text: "", modifiers: .control, unshifted: "c", on: terminal) == "\u{03}")
    #expect(try encode(.arrowUp, text: "", on: terminal) == "\u{1b}[A")
}

/// The event borrows the text; a fixed buffer cut a long commit from an
/// input method short, mid-character.
@Test func aLongCommitIsSentWhole() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    let phrase = String(repeating: "かな漢字", count: 20)
    #expect(phrase.utf8.count > 128)
    #expect(try encode(.a, text: phrase, on: terminal) == phrase)
    // And the buffer is reused after growing: a short key still encodes.
    #expect(try encode(.a, text: "a", on: terminal) == "a")
}

@Test func theMouseEncodesOnlyWhileAProgramTracksIt() throws {
    let terminal = try Terminal(columns: 20, rows: 4)
    let encoder = try MouseEncoder()
    encoder.setSurfaceGeometry(screenWidth: 200, screenHeight: 80, cellWidth: 10, cellHeight: 20, padding: 0)
    func click() -> [UInt8]? {
        encoder.sync(with: terminal)
        return encoder.encode(action: .press, button: .left, position: (x: 25, y: 25), modifiers: [])
    }
    #expect(click() == nil)
    terminal.write("\u{1b}[?1000h\u{1b}[?1006h")
    #expect(click().map { String(decoding: $0, as: UTF8.self) } == "\u{1b}[<0;3;2M")
}

@Test func aBracketedPasteIsWrappedWhateverItsLength() throws {
    for count in [0, 1, 200] {
        let text = String(repeating: "x", count: count)
        let encoded = String(decoding: try Paste.encode(text, bracketed: true), as: UTF8.self)
        #expect(encoded == "\u{1b}[200~" + text + "\u{1b}[201~")
    }
}
