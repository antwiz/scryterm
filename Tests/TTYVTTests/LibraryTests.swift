import Foundation
import Testing

@testable import TTYVT

/// The artifact is prebuilt and gitignored, so nothing else notices one left
/// over from another pin: it links, and may even mostly work.
@Test func theLinkedLibraryIsThePinnedRelease() throws {
    let versions = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("scripts/versions.sh")
    let text = try String(contentsOf: versions, encoding: .utf8)
    let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("GHOSTTY_VT_VERSION=") })
    let pinned = line.split(separator: "\"")[1]
    #expect(libghosttyVersion == pinned, "run scripts/bootstrap.sh")
}

/// Each name against the SGR that sets it, since the header's masks do not
/// reach Swift and the bits are written out by hand.
@Test func styleFlagsMatchTheLibrary() throws {
    let cases: [(sgr: String, name: String, read: (CellStyle) -> Bool)] = [
        ("1", "bold", \.isBold), ("3", "italic", \.isItalic), ("2", "faint", \.isFaint),
        ("5", "blink", \.isBlinking), ("7", "inverse", \.isInverse), ("8", "invisible", \.isInvisible),
        ("9", "strikethrough", \.isStruckThrough), ("53", "overline", \.isOverlined),
        ("4", "underline", { $0.underline == .single }), ("4:3", "curly underline", { $0.underline == .curly }),
    ]
    for (index, entry) in cases.enumerated() {
        let terminal = try Terminal(columns: 4, rows: 1)
        let state = try RenderState()
        terminal.write("\u{1b}[\(entry.sgr)mX")
        try state.update(from: terminal)
        var style: CellStyle?
        try state.forEachRow { row in
            try row.forEachCell { cell in if cell.column == 0 { style = try cell.style() } }
        }
        let set = try #require(style)
        for (other, candidate) in cases.enumerated() where other < 8 || other == index {
            #expect(candidate.read(set) == (other == index), "\(candidate.name) under SGR \(entry.sgr)")
        }
    }
}

@Test func anRgbUnderlineColourIsTellableFromAPaletteOne() throws {
    func underline(_ sgr: String) throws -> CellStyle.Color? {
        let terminal = try Terminal(columns: 4, rows: 1)
        let state = try RenderState()
        terminal.write("\u{1b}[4;\(sgr)mX")
        try state.update(from: terminal)
        var colour: CellStyle.Color?
        try state.forEachRow { row in
            try row.forEachCell { cell in
                if cell.column == 0 { colour = try cell.style().underlineColor }
            }
        }
        return colour
    }
    #expect(try underline("58:2::10:20:30") == .rgb(RGB(r: 10, g: 20, b: 30)))
    #expect(try underline("58:5:3") == .palette(3))
    #expect(try underline("1") == nil)
}

/// A new formatter restores the palette and the cursor's style and link by
/// default; a pane's history is for a terminal those mean nothing to.
@Test func historyRestoresNoPaletteOrCursorState() throws {
    let terminal = try Terminal(columns: 20, rows: 2)
    terminal.write("\u{1b}]4;1;rgb:12/34/56\u{7}plain\u{1b}[1m\u{1b}]8;;https://example.com\u{7}")
    let history = String(decoding: try terminal.primaryScreenHistory(), as: UTF8.self)
    #expect(history.contains("plain"))
    #expect(!history.contains("]4;"))
    #expect(!history.contains("example.com"))
}
