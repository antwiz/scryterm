import AppKit
import Testing

@testable import TTYApp

private func titles(_ ranked: [(PaletteCommand, PaletteMatcher.Match)]) -> [String] {
    ranked.map(\.0.title)
}

private func commands(_ titles: String...) -> [PaletteCommand] {
    titles.map { PaletteCommand(title: $0) {} }
}

@Test func lettersMustAppearInOrder() {
    #expect(PaletteMatcher.match("spr", in: "Split Right") != nil)
    #expect(PaletteMatcher.match("rps", in: "Split Right") == nil)
    #expect(PaletteMatcher.match("SPLIT r", in: "Split Right") != nil, "case and spaces do not matter")
}

@Test func lettersThatStartWordsOutrankTheSameLettersInside() {
    let ranked = PaletteMatcher.rank(commands("Smaller", "Select All", "Split Right"), by: "sr")
    #expect(titles(ranked).first == "Split Right")
    let match = PaletteMatcher.match("sr", in: "Split Right")
    #expect(match?.positions == [0, 6], "the R of Right, not the r of nothing")
}

@Test func aRunOfLettersOutranksScatteredOnes() {
    let ranked = PaletteMatcher.rank(commands("Close Tab", "Close Pane"), by: "pan")
    #expect(titles(ranked).first == "Close Pane")
}

@Test func anEmptyQueryListsEverythingInItsOrder() {
    let ranked = PaletteMatcher.rank(commands("New Tab", "Copy", "Bigger"), by: "")
    #expect(titles(ranked) == ["New Tab", "Copy", "Bigger"])
}

@MainActor
@Test func thePaletteRunsWhatIsSelected() {
    var ran: [String] = []
    let list = ["New Tab", "New Window", "Close Tab"].map { title in
        PaletteCommand(title: title) { ran.append(title) }
    }
    let palette = CommandPaletteView(commands: list)
    palette.onRun = { $0.run() }
    palette.type("new")
    #expect(palette.shown.count == 2)
    palette.moveSelection(by: 1)
    palette.runSelected()
    #expect(ran == ["New Window"])
    palette.moveSelection(by: 5)
    palette.runSelected()
    #expect(ran == ["New Window", "New Window"], "the selection stops at the end of the list")
}

@MainActor
@Test func nothingMatchingRunsNothing() {
    var ran = false
    let palette = CommandPaletteView(commands: [PaletteCommand(title: "Copy") { ran = true }])
    palette.onRun = { $0.run() }
    palette.type("zzz")
    palette.runSelected()
    #expect(!ran)
}
