import AppKit
import Foundation
import TTYTheme
import Testing

@testable import TTYApp

private func sheetFile(_ text: String) throws -> String {
    let path = FileManager.default.temporaryDirectory
        .appendingPathComponent("icons-\(UUID().uuidString).sprite").path
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return path
}

@Test func aParsedSheetKeepsItsKeysAndPalette() throws {
    let sheet = try SpriteSheet(
        parsing: """
            colors
              a #102030
              l #00ff00
            animation server 1
              aaa
              al
            """)
    #expect(sheet.colors["l"] == ThemeColor(hex: "#00ff00"))
    // Short rows are padded clear, as the pixels are.
    #expect(sheet.animations["server"]?.rows == [["aaa", "al."]])
}

@Test @MainActor func aRoleKeyTakesTheAppsColourAndTheRestKeepTheSheets() throws {
    let path = try sheetFile(
        """
        colors
          a #102030
          l #00ff00
        animation server 1
          aaa
          ala
        """)
    let icons = try #require(ThemeIcons(path))
    let colours = icons.colours(.server, roles: ["l": .red, "a": .blue])
    // `l` is a light, which the app colours; `a` is not a server's role.
    #expect(colours["l"] == .red)
    #expect(colours["a"]?.redComponent ?? 0 < 0.1)
    #expect(icons.rows(.server) == ["aaa", "ala"])
}

@Test @MainActor func aSteppedPartPicksItsFrameByFraction() throws {
    let path = try sheetFile(
        """
        colors
          h #ffffff
        animation clock 1
          h..

          .h.

          ..h

          ...
        """)
    let icons = try #require(ThemeIcons(path))
    #expect(icons.rows(.clock, fraction: 0) == ["h.."])
    #expect(icons.rows(.clock, fraction: 0.3) == [".h."])
    #expect(icons.rows(.clock, fraction: 0.99) == ["..."])
    // A fraction past one comes round again, as a hand does.
    #expect(icons.rows(.clock, fraction: 1.3) == [".h."])
}

@Test @MainActor func aMissingStateFallsBackToTheRunningContainer() throws {
    let path = try sheetFile(
        """
        colors
          a #c08040
        animation container 1
          aaaa
        """)
    let icons = try #require(ThemeIcons(path))
    #expect(icons.rows(.containerStopped) == ["aaaa"])
    #expect(!icons.drawsOwn(.containerStopped))
    // A part with no fallback is the built-in's to draw.
    #expect(icons.rows(.server) == nil)
}

@Test @MainActor func aPartTooLargeForItsRoomIsDrawnAsBuiltIn() throws {
    let path = try sheetFile(
        """
        colors
          x #ffffff
        animation commit 1
          xxxxxxx
        animation merge 1
          xxx
        """)
    let icons = try #require(ThemeIcons(path))
    #expect(icons.rows(.commit) == nil)
    #expect(icons.rows(.merge) == ["xxx"])
    #expect(iconSheetProblems(try SpriteSheet(contentsOf: path)).count == 1)
}

@Test func aMarkMayUseOnlyItsTones() throws {
    let sheet = try SpriteSheet(
        parsing: """
            colors
              x #ffffff
              q #000000
            animation row-done 1
              xqx
            animation sparkle 1
              x
            """)
    let problems = iconSheetProblems(sheet)
    #expect(problems.contains { $0.contains("row-done") })
    #expect(problems.contains { $0.contains("sparkle") })
}

@Test func everyShippedThemesIconsExistAndFit() throws {
    let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")
    let files = try FileManager.default.contentsOfDirectory(atPath: themes.path).filter { $0.hasSuffix(".css") }
    for file in files {
        // Both halves: a night may name sheets the day does not.
        for appearance in ThemeAppearance.allCases {
            let theme = ResolvedTheme(
                try Cascade.load(contentsOf: themes.appendingPathComponent(file).path, appearance: appearance))
            guard let source = theme.icons else { continue }
            let sheet = try SpriteSheet(contentsOf: source)
            #expect(iconSheetProblems(sheet).isEmpty, "\(file): \(iconSheetProblems(sheet))")
        }
    }
}
