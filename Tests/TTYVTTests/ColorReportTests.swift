import GhosttyVt
import TTYVT
import Testing

// What a program running in the terminal learns about its colours, asked the
// way programs ask: escape sequences, answered through the write handler.

private let paper = GhosttyColorRgb(r: 0xea, g: 0xd9, b: 0xb4)
private let ink = GhosttyColorRgb(r: 0x3a, g: 0x28, b: 0x18)
private let night = GhosttyColorRgb(r: 0x0a, g: 0x08, b: 0x12)

/// A terminal with `background`/`foreground`, and what it replied to `query`.
private func reply(
    to query: String, background: GhosttyColorRgb = paper, foreground: GhosttyColorRgb = ink,
    generate: Bool = true
) throws -> String {
    let terminal = try Terminal(columns: 40, rows: 6)
    var replies: [UInt8] = []
    terminal.setWritePTYHandler { replies += $0 }
    terminal.setDefaultColors(
        background: background, foreground: foreground, cursor: nil, palette: [], generate: generate
    )
    terminal.write(query)
    return String(decoding: replies, as: UTF8.self)
}

@Test func theBackgroundQueryAnswersWithTheThemes() throws {
    #expect(try reply(to: "\u{1b}]11;?\u{07}").contains("rgb:eaea/d9d9/b4b4"))
}

@Test func theCubeIsDerivedFromTheTheme() throws {
    // xterm's 16 is pure black; a cube built from paper and ink is not.
    let generated = try reply(to: "\u{1b}]4;16;?\u{07}")
    let standard = try reply(to: "\u{1b}]4;16;?\u{07}", generate: false)
    #expect(standard.contains("rgb:0000/0000/0000"))
    #expect(!generated.contains("rgb:0000/0000/0000"))
}

@Test func aLightThemeSaysItIsLight() throws {
    #expect(try reply(to: "\u{1b}[?996n").contains("\u{1b}[?997;2n"))
    #expect(
        try reply(to: "\u{1b}[?996n", background: night, foreground: paper)
            .contains("\u{1b}[?997;1n"))
}

@Test func aProgramThatAskedIsToldWhenTheSchemeChanges() throws {
    let terminal = try Terminal(columns: 40, rows: 6)
    var replies: [UInt8] = []
    terminal.setWritePTYHandler { replies += $0 }
    terminal.setDefaultColors(background: night, foreground: paper, cursor: nil, palette: [])
    terminal.write("\u{1b}[?2031h")
    replies.removeAll()
    terminal.setDefaultColors(background: paper, foreground: ink, cursor: nil, palette: [])
    #expect(String(decoding: replies, as: UTF8.self) == "\u{1b}[?997;2n")
    replies.removeAll()
    terminal.setDefaultColors(background: paper, foreground: ink, cursor: nil, palette: [])
    #expect(replies.isEmpty, "no change, no report")
}
