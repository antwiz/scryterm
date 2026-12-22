import Foundation
import Testing

@testable import TTYTheme

private let white = ThemeColor(hex: "#ffffff")!
private let black = ThemeColor(hex: "#000000")!

private func cascade(_ source: String, _ appearance: ThemeAppearance) throws -> Cascade {
    Cascade([try StyleSheetParser.parse(source, file: "test.css")], appearance: appearance)
}

// MARK: - light-dark()

@Test func lightDarkGivesTheColourForTheAppearance() throws {
    let source = "terminal { background: light-dark(#fff, #000); }"
    #expect(try cascade(source, .light).style(for: "terminal").color("background") == white)
    #expect(try cascade(source, .dark).style(for: "terminal").color("background") == black)
}

@Test func lightDarkWorksInVariablesAndTakesThem() throws {
    let source = """
        :root { --paper: #fff; --page: light-dark(var(--paper), #000); }
        terminal { background: var(--page); }
        tab { color: var(--missing, light-dark(#000, #fff)); }
        """
    #expect(try cascade(source, .light).style(for: "terminal").color("background") == white)
    #expect(try cascade(source, .dark).style(for: "terminal").color("background") == black)
    #expect(try cascade(source, .light).style(for: "tab").color("color") == black)
}

@Test func lightDarkIsOneColourOfAPalette() throws {
    let source = "terminal { palette: light-dark(#fff, #000) #000 light-dark(#000, #fff); }"
    #expect(try cascade(source, .light).style(for: "terminal").colors("palette") == [white, black, black])
    #expect(try cascade(source, .dark).style(for: "terminal").colors("palette") == [black, black, white])
}

@Test func lightDarkTakesExactlyTwoColours() {
    for value in [
        "light-dark(#fff)", "light-dark(#fff, #000, #fff)", "light-dark(1, 2)",
        "light-dark(\"a\", \"b\")", "light-dark(#fff #000)", "light-dark()",
    ] {
        #expect(throws: StyleSheetError.self, "\(value)") {
            try cascade("tab { color: \(value); }", .dark)
        }
    }
}

// MARK: - @media

@Test func aMediaBlockAppliesInItsAppearanceOnly() throws {
    let source = """
        terminal { recency-glow: 1; padding: 4; }
        @media (prefers-color-scheme: light) { terminal { recency-glow: 0; } }
        """
    let day = try cascade(source, .light).style(for: "terminal")
    #expect(day.number("recency-glow") == 0)
    #expect(day.number("padding") == 4)
    #expect(try cascade(source, .dark).style(for: "terminal").number("recency-glow") == 1)
}

@Test func aMediaBlockAddsNoSpecificity() throws {
    let source = """
        @media (prefers-color-scheme: dark) { tab { padding: 1; } tab:active { padding: 2; } }
        tab { padding: 3; }
        """
    let night = try cascade(source, .dark)
    #expect(night.style(for: "tab").number("padding") == 3, "the later rule wins, as in CSS")
    #expect(night.style(for: "tab", states: ["active"]).number("padding") == 2)
}

@Test func aMediaBlockHoldsVariablesAndSeveralRules() throws {
    let source = """
        :root { --page: #fff; }
        @media (prefers-color-scheme: dark) {
          :root { --page: #000; }
          tab { color: #fff; }
        }
        terminal { background: var(--page); }
        """
    #expect(try cascade(source, .light).style(for: "terminal").color("background") == white)
    let night = try cascade(source, .dark)
    #expect(night.style(for: "terminal").color("background") == black)
    #expect(night.style(for: "tab").color("color") == white)
}

@Test func anyOtherMediaQueryIsRefusedWithWhatWorks() {
    for query in [
        "(min-width: 100px)", "(prefers-color-scheme: sepia)", "screen", "(prefers-color-scheme)",
    ] {
        do {
            _ = try cascade("@media \(query) { tab { color: #fff; } }", .dark)
            Issue.record("\(query) should be refused")
        } catch {
            #expect("\(error)".contains("prefers-color-scheme"), "\(query): \(error)")
        }
    }
}

@Test func aMediaBlockHoldsOnlyRulesAndMustClose() {
    let open = "@media (prefers-color-scheme: dark) { "
    for body in ["@theme \"T\"; }", "@media (prefers-color-scheme: light) { } }", "tab { color: #fff; }"] {
        #expect(throws: StyleSheetError.self, "\(body)") { try cascade(open + body, .dark) }
    }
}

// MARK: - The other half

@Test func onlyAThemeWithBothHalvesAdapts() throws {
    #expect(try !cascade("terminal { background: #000; }", .dark).adapts)
    #expect(try cascade(":root { --a: light-dark(#fff, #000); }", .dark).adapts)
    #expect(try cascade("@media (prefers-color-scheme: dark) { tab { padding: 1; } }", .light).adapts)
    #expect(try cascade("tab { color: #fff; }", .dark).counterpart == nil)

    let other = try #require(try cascade("tab { color: light-dark(#fff, #000); }", .dark).counterpart)
    #expect(other.appearance == .light)
    #expect(other.style(for: "tab").color("color") == white)
}

@Test func aMistakeInTheHalfNotShownIsStillReported() throws {
    // Otherwise a typo in the day half waits for the morning to be noticed.
    let source = """
        @media (prefers-color-scheme: light) { terminal { backgound: #fff; } }
        tab { colr: #fff; }
        """
    let messages = ThemeVocabulary.validate(try cascade(source, .dark)).map(\.message)
    #expect(messages.filter { $0.contains("backgound") }.count == 1)
    #expect(messages.filter { $0.contains("colr") }.count == 1, "and what both halves share, once")
}

@Test func aVariableMayBelongToTheHalfThatUsesIt() throws {
    let source = """
        @media (prefers-color-scheme: dark) { :root { --neon: #f0f; } }
        tab { color: light-dark(#000, var(--neon)); }
        pane { border-color: light-dark(var(--ink), #000); }
        """
    let messages = ThemeVocabulary.validate(try cascade(source, .dark)).map(\.message)
    #expect(messages.count == 1, "\(messages)")
    #expect(messages.first?.contains("--ink") == true)
}

@Test func aPageIsLightOrDarkByItsBackground() throws {
    let source = "terminal { background: light-dark(#ead9b4, #2c1e15); }"
    #expect(ResolvedTheme(try cascade(source, .light)).page == .light)
    #expect(ResolvedTheme(try cascade(source, .dark)).page == .dark)
}

// MARK: - Loading

@Test func anImportedThemeAdaptsWithTheThemeThatImportsIt() throws {
    let directory = NSTemporaryDirectory() + "appearance-\(UUID().uuidString)/"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: directory) }
    try "terminal { background: light-dark(#fff, #000); font-size: 13; }"
        .write(toFile: directory + "base.css", atomically: true, encoding: .utf8)
    try "@import \"base.css\"; terminal { padding: 9; }"
        .write(toFile: directory + "mine.css", atomically: true, encoding: .utf8)
    try "terminal { padding: 2; }"
        .write(toFile: directory + "over.css", atomically: true, encoding: .utf8)

    var overrides = ThemeOverrides()
    overrides.fontSize = 20
    for (appearance, page) in [(ThemeAppearance.light, white), (.dark, black)] {
        let loaded = try ThemeLoading.load(
            path: directory + "mine.css", overrides: overrides, appearance: appearance)
        #expect(loaded.theme.background == page)
        #expect(loaded.theme.fontSize == 20, "flags win in either half")
        #expect(loaded.cascade.adapts)

        // A rule's theme is laid over the window's, whose halves it keeps.
        let layered = try ThemeLoading.load(
            path: directory + "over.css", over: directory + "mine.css",
            overrides: overrides, appearance: appearance)
        #expect(layered.theme.background == page)
        #expect(layered.cascade.adapts)
    }
}
