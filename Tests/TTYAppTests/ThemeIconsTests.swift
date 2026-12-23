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

@Test func everySymbolSetFitsATabAndTellsTheStatesApart() {
    for set in StatusSymbols.allCases where set != .theme {
        for part in StatusSymbols.parts {
            let frames = set.frames(part) ?? []
            #expect(!frames.isEmpty, "\(set) has no \(part.rawValue)")
            #expect(24 % frames.count == 0, "\(set) \(part.rawValue) jumps when the spinner starts again")
            for rows in frames {
                #expect(rows.count <= part.maxSize.height && Set(rows.map(\.count)).count == 1)
                #expect(rows.allSatisfy { $0.count <= part.maxSize.width })
                #expect(rows.joined().allSatisfy { $0 == "." || IconPart.toneKeys[$0] != nil })
            }
        }
        // By shape alone, without the colour.
        let marks = [IconPart.markWorking, .markWaiting, .markDone, .markFailed].compactMap { set.frames($0)?.first }
        #expect(Set(marks).count == 4, "\(set)")
        let rows = [IconPart.rowWorking, .rowWaiting, .rowDone, .rowFailed].compactMap { set.frames($0)?.first }
        #expect(Set(rows).count == 4, "\(set)")
        #expect(StatusSymbols.parts.count == 10 && set.frames(.markJob) == nil, "a job's clock is not a state")
    }
}

@Test @MainActor func aChosenSetGoesOverTheThemesMarksAndNothingElse() throws {
    let path = try sheetFile(
        """
        colors
          x #ffffff
        animation mark-waiting 1
          xxxxx
        animation mark-job 1
          x
        """)
    let icons = try #require(ThemeIcons(path, symbols: .init(.signs)))
    #expect(icons.rows(.markWaiting) == StatusSymbols.signs.frames(.markWaiting)?.first)
    #expect(icons.rows(.markJob) == ["x"], "the theme's other drawings stay")
    #expect(ThemeIcons(nil) == nil)
    #expect(ThemeIcons(nil, symbols: .init(.faces))?.rows(.markDone) != nil, "a theme with no sheet takes a set too")

    var mixed = StatusSymbolChoice(.signs)
    mixed.pick(.theme, for: .waiting)
    #expect(ThemeIcons(path, symbols: mixed)?.rows(.markWaiting) == ["xxxxx"], "one status can stay the theme's")

    var theme = ResolvedTheme.defaults
    theme.use(StatusSymbolChoice())
    #expect(theme.tabs.pixelMarks == ResolvedTheme.defaults.tabs.pixelMarks)
    theme.use(.init(.weather))
    #expect(theme.tabs.pixelMarks, "a smooth bar draws a set as pixels")
}

@Test @MainActor func theShapesSetIsWhatTheBarDrawsWithNoSheet() {
    #expect(StatusSymbols.shapes.frames(.markFailed) == [TabBarView.pixelCross])
    #expect(
        StatusSymbols.shapes.frames(.markDone) == [TabBarView.pixelGlyph(for: BadgeStyle(shape: .ring, size: 7))])
    #expect(StatusSymbols.shapes.frames(.markWaiting) == [TabBarView.pixelGlyph(for: BadgeStyle(shape: .dot, size: 7))])
}

@Test func aSymbolPickedForOneStatusLeavesTheOthersOnTheSet() {
    var choice = StatusSymbolChoice(.signs)
    choice.pick(.faces, for: .waiting)
    #expect(!choice.isWhole)
    #expect(choice.frames(.markWaiting) == StatusSymbols.faces.frames(.markWaiting))
    #expect(choice.frames(.rowWaiting) == StatusSymbols.faces.frames(.rowWaiting), "its row's mark goes with it")
    #expect(choice.frames(.markFailed) == StatusSymbols.signs.frames(.markFailed))
    choice.pick(.signs, for: .waiting)
    #expect(choice == StatusSymbolChoice(.signs))

    for status in StatusSymbols.Status.allCases { choice.pick(.weather, for: status) }
    #expect(choice == StatusSymbolChoice(.weather), "four picked from one set are that set")
}
