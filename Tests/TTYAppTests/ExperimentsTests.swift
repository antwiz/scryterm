import Testing
@testable import TTYApp

@Test func experimentsAreOffUnlessNamed() {
    #expect(Experiments.parse("").experiments.isEmpty)
    #expect(Experiments.fromEnvironment([:]).experiments.isEmpty)
}

@Test func aListNamesExperimentsAndReportsTypos() {
    let parsed = Experiments.parse(" Tabs, tbas ,")
    #expect(parsed.experiments == .tabs, "case and spacing do not matter")
    #expect(parsed.unknown == ["tbas"])
    #expect(Experiments.fromEnvironment(["TTYTERM_EXPERIMENTAL": "tabs"]).experiments == .tabs)
}
