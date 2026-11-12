import Foundation
import Testing

@testable import TTYTheme

private func cascade(_ theme: String, _ overrides: ThemeOverrides) throws -> Cascade {
    Cascade([try StyleSheetParser.parse(theme, file: "theme.css"), overrides.stylesheet])
}

@Test func noFlagsMeansAnEmptyLayer() {
    #expect(ThemeOverrides().stylesheet.rules.isEmpty)
}

@Test func flagsBeatTheThemeEvenWhereItIsMoreSpecific() throws {
    // Flags arrive as !important, so they win regardless of how the theme
    // wrote the rule they replace.
    var overrides = ThemeOverrides()
    overrides.fontSize = 18
    overrides.recencyGlow = 0
    let theme = try ResolvedTheme(
        cascade(
            """
            terminal { font-size: 13; recency-glow: 0.9; }
            """, overrides))
    #expect(theme.fontSize == 18)
    #expect(theme.recencyStrength == 0)
    #expect(!theme.effectsEnabled, "a flag can switch effects off")
}

@Test func aFlagCanSetAValueEqualToTheOldSentinel() throws {
    // The bug this layer replaces: overrides were applied only when a flag
    // differed from its default, so `--glow-decay 12` could not override a
    // theme's 9 and `--min-contrast 1` could not turn contrast off.
    var overrides = ThemeOverrides()
    overrides.recencyDecay = 12
    overrides.minimumContrast = 1
    let theme = try ResolvedTheme(
        cascade(
            """
            terminal { recency-decay: 9; min-contrast: 2; }
            """, overrides))
    #expect(theme.recencyDecay == 12)
    #expect(theme.minimumContrast == 1)
}

@Test func unsetFlagsLeaveTheThemeAlone() throws {
    var overrides = ThemeOverrides()
    overrides.fontSize = 18
    let theme = try ResolvedTheme(cascade("terminal { recency-glow: 0.9; padding: 20; }", overrides))
    #expect(theme.recencyStrength == 0.9)
    #expect(theme.padding == 20)
}

@Test func fontFamiliesWithQuotesSurvive() throws {
    // Built as declarations, not as generated CSS text, so a family name
    // cannot break out of its string.
    var overrides = ThemeOverrides()
    overrides.fontFamily = #"Odd "Quoted" Mono"#
    let theme = try ResolvedTheme(Cascade([overrides.stylesheet]))
    #expect(theme.fontFamily == #"Odd "Quoted" Mono"#)
}

@Test func pixelFlagsResolve() throws {
    var threshold = ThemeOverrides()
    threshold.pixelMode = "threshold"
    threshold.pixelScale = 3
    #expect(ResolvedTheme(Cascade([threshold.stylesheet])).pixel == .threshold(value: 110, scale: 3))

    var bitmap = ThemeOverrides()
    bitmap.bitmapFont = "/fonts/x.bdf"
    #expect(ResolvedTheme(Cascade([bitmap.stylesheet])).pixel == .bitmap(path: "/fonts/x.bdf", scale: 2))
}

@Test func overridesValidateClean() {
    var overrides = ThemeOverrides()
    overrides.fontFamily = "Menlo"
    overrides.fontSize = 14
    overrides.recencyGlow = 1
    overrides.recencyDecay = 9
    overrides.minimumContrast = 3
    overrides.pixelMode = "threshold"
    overrides.pixelScale = 2
    #expect(ThemeVocabulary.validate(Cascade([overrides.stylesheet])).isEmpty)
}

@Test func diagnosticsFromFlagsSayTheyCameFromTheCommandLine() {
    var overrides = ThemeOverrides()
    overrides.fontSize = 999
    let found = ThemeVocabulary.validate(Cascade([overrides.stylesheet]))
    #expect(found.first?.location.file == "<command line>")
}

// MARK: - Loading

@Test func loadingWithoutAThemeFileUsesDefaultsPlusFlags() throws {
    var overrides = ThemeOverrides()
    overrides.fontSize = 15
    let loaded = try ThemeLoading.load(path: nil, overrides: overrides)
    #expect(loaded.theme.fontSize == 15)
    #expect(loaded.diagnostics.isEmpty)
}

@Test func loadingReportsDiagnosticsWithoutFailing() throws {
    // A typo is a warning, not a refusal to start: the rest of the theme
    // still applies.
    let path = NSTemporaryDirectory() + "load-\(UUID().uuidString).css"
    try "terminal { backgroud: #000; padding: 20; }".write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }

    let loaded = try ThemeLoading.load(path: path, overrides: ThemeOverrides())
    #expect(loaded.theme.padding == 20)
    #expect(loaded.diagnostics.count == 1)
    #expect(loaded.files == [path])
}

@Test func tabFontFlagsReachTitlesAndEveryDetail() throws {
    var overrides = ThemeOverrides()
    overrides.tabFontFamily = "Palatino"
    overrides.tabFontSize = 16
    overrides.tabDetailFontSize = 13
    let theme = try ResolvedTheme(
        cascade(
            """
            tab { font-family: "Menlo"; font-size: 11; lines: title directory branch; }
            tab-detail { font-size: 10; }
            tab-detail.branch { font-family: "Courier"; font-size: 9; }
            """, overrides))
    #expect(theme.tabs.fontFamily == "Palatino")
    #expect(theme.tabs.fontSize == 16)
    for line in [TabLine.directory, .branch] {
        #expect(theme.tabs.details[line]?.fontFamily == "Palatino", "\(line)")
        #expect(theme.tabs.details[line]?.fontSize == 13, "\(line)")
    }
}

@Test func aTitleSizeAloneLeavesTheThemesDetailSizes() throws {
    var overrides = ThemeOverrides()
    overrides.tabFontSize = 16
    let theme = try ResolvedTheme(
        cascade(
            """
            tab { lines: title directory; }
            tab-detail { font-size: 10; }
            """, overrides))
    #expect(theme.tabs.fontSize == 16)
    #expect(theme.tabs.details[.directory]?.fontSize == 10)
}
