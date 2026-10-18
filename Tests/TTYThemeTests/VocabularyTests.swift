import Foundation
import Testing
@testable import TTYTheme

private func sheet(_ source: String, file: String = "test.css") throws -> Cascade {
    Cascade([try StyleSheetParser.parse(source, file: file)])
}

private func themesDirectory() -> String? {
    let path = FileManager.default.currentDirectoryPath + "/themes/"
    return FileManager.default.fileExists(atPath: path + "cyberpunk.css") ? path : nil
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

// MARK: - Parity with the JSON format

@Test(arguments: ["cyberpunk", "fantasy"])
func aStylesheetResolvesExactlyLikeItsJSONTwin(_ name: String) throws {
    // The migration's safety net: the same theme in both formats must resolve
    // to the same values, so switching formats changes nothing on screen.
    guard let directory = themesDirectory() else { return }
    let json = try Theme.load(contentsOf: directory + "\(name).json").resolved()
    let css = try ResolvedTheme(Cascade.load(contentsOf: directory + "\(name).css"))

    #expect(css.name == json.name)
    #expect(css.background == json.background)
    #expect(css.foreground == json.foreground)
    #expect(css.cursor == json.cursor)
    #expect(css.cursorText == json.cursorText)
    #expect(css.selectionBackground == json.selectionBackground)
    #expect(css.selectionForeground == json.selectionForeground)
    #expect(css.ansi == json.ansi)
    #expect(css.fontFamily == json.fontFamily)
    #expect(css.fontSize == json.fontSize)
    #expect(css.pixel == json.pixel)
    #expect(css.padding == json.padding)
    #expect(css.dividerColor == json.dividerColor)
    #expect(css.dividerThickness == json.dividerThickness)
    #expect(css.focusBorderColor == json.focusBorderColor)
    #expect(close(css.unfocusedDim, json.unfocusedDim))
    #expect(close(css.minimumContrast, json.minimumContrast))
    #expect(close(css.recencyStrength, json.recencyStrength))
    #expect(close(css.recencyDecay, json.recencyDecay))
    #expect(css.roles == json.roles)

    // The tab bar, field by field, so a mismatch names itself.
    #expect(css.tabs.position == json.tabs.position)
    #expect(css.tabs.size == json.tabs.size)
    #expect(css.tabs.tabSize == json.tabs.tabSize)
    #expect(css.tabs.background == json.tabs.background)
    #expect(css.tabs.activeBackground == json.tabs.activeBackground)
    #expect(css.tabs.activeForeground == json.tabs.activeForeground)
    #expect(css.tabs.inactiveForeground == json.tabs.inactiveForeground)
    #expect(css.tabs.borderColor == json.tabs.borderColor)
    #expect(css.tabs.indicator == json.tabs.indicator)
    #expect(css.tabs.indicatorColor == json.tabs.indicatorColor)
    #expect(css.tabs.indicatorThickness == json.tabs.indicatorThickness)
    #expect(css.tabs.cornerRadius == json.tabs.cornerRadius)
    #expect(css.tabs.gap == json.tabs.gap)
    #expect(css.tabs.padding == json.tabs.padding)
    #expect(css.tabs.fontSize == json.tabs.fontSize)
    #expect(css.tabs.showWithSingleTab == json.tabs.showWithSingleTab)
    #expect(css.tabs.maxTitleLength == json.tabs.maxTitleLength)
}

@Test func effectsAreOnOnlyWhenSomethingWouldShow() throws {
    // `effectsEnabled` gates the recency tracker, which costs ~1.6ms a frame
    // on a large window. The JSON fantasy theme switched it on with a glow
    // of zero and paid that for nothing; derived, it cannot.
    guard let directory = themesDirectory() else { return }
    let fantasy = try ResolvedTheme(Cascade.load(contentsOf: directory + "fantasy.css"))
    let cyberpunk = try ResolvedTheme(Cascade.load(contentsOf: directory + "cyberpunk.css"))
    #expect(!fantasy.effectsEnabled)
    #expect(cyberpunk.effectsEnabled)
}

// MARK: - Defaults

@Test func anEmptySheetResolvesToTheDefaults() throws {
    let css = try ResolvedTheme(sheet(""))
    let json = Theme(name: "x").resolved()

    #expect(css.background == json.background)
    #expect(css.foreground == json.foreground)
    #expect(css.ansi == json.ansi)
    #expect(css.fontSize == json.fontSize)
    #expect(css.padding == json.padding)
    #expect(css.tabs == json.tabs)
    #expect(css.roles.isEmpty)
    #expect(!css.effectsEnabled)
    #expect(css.name == "Untitled")
}

@Test func aShortPaletteIsPaddedFromTheDefaults() throws {
    let theme = try ResolvedTheme(sheet("terminal { palette: #111111 #222222; }"))
    #expect(theme.ansi.count == 16)
    #expect(theme.ansi[0] == ThemeColor(hex: "#111111"))
    #expect(theme.ansi[2] == Theme.Palette.defaultAnsi[2])
}

// MARK: - Roles

@Test func roleStylesComeFromCellClasses() throws {
    let theme = try ResolvedTheme(sheet("""
        cell.prompt { color: #ff0000; font-weight: bold; glow: 0.5; emphasis: 200; }
        cell.hyperlink { text-decoration: underline; }
        """))
    let prompt = try #require(theme.roles[.prompt])
    #expect(prompt.tint == ThemeColor(hex: "#ff0000"))
    #expect(prompt.bold == true)
    #expect(prompt.glow == 0.5)
    #expect(prompt.emphasis == 200)
    #expect(theme.roles[.hyperlink]?.underline == true)
    #expect(theme.roles[.input] == nil, "an unstyled role is absent, not empty")
}

@Test func weightAndDecorationAreTriState() throws {
    // `normal` and `none` are explicit, and must be distinguishable from "the
    // theme said nothing" so a later sheet can turn bold off.
    let theme = try ResolvedTheme(sheet("""
        cell.prompt { font-weight: normal; text-decoration: none; }
        """))
    let prompt = try #require(theme.roles[.prompt])
    #expect(prompt.bold == false)
    #expect(prompt.underline == false)
}

@Test func aBareCellRuleStylesEveryRole() throws {
    let theme = try ResolvedTheme(sheet("cell { emphasis: 10; } cell.prompt { emphasis: 99; }"))
    #expect(theme.roles[.prompt]?.emphasis == 99, "the specific rule wins")
    #expect(theme.roles[.output]?.emphasis == 10, "the bare rule reaches the rest")
}

// MARK: - Panes and tabs through states

@Test func paneOpacityBecomesDimming() throws {
    let theme = try ResolvedTheme(sheet("pane { opacity: 0.6; } pane:focused { opacity: 0.9; }"))
    #expect(close(theme.unfocusedDim, 0.4))
    #expect(close(theme.focusedDim, 0.1))
}

@Test func aFocusedPaneInheritsUnlessOverridden() throws {
    // Plain cascade: `pane:focused` matches `pane` too. A theme that dims
    // panes without saying anything about the focused one dims it as well --
    // which is CSS, and why the shipped themes set both.
    let theme = try ResolvedTheme(sheet("pane { opacity: 0.6; }"))
    #expect(close(theme.focusedDim, 0.4))
}

@Test func activeTabsInheritFromTabs() throws {
    let theme = try ResolvedTheme(sheet("""
        tab { color: #888888; background: #111111; }
        tab:active { color: #ffffff; }
        """))
    #expect(theme.tabs.inactiveForeground == ThemeColor(hex: "#888888"))
    #expect(theme.tabs.inactiveBackground == ThemeColor(hex: "#111111"))
    #expect(theme.tabs.activeForeground == ThemeColor(hex: "#ffffff"))
    #expect(theme.tabs.activeBackground == ThemeColor(hex: "#111111"), "inherited from tab")
}

// MARK: - Paths

@Test func aBitmapFontResolvesRelativeToTheThemeThatNamedIt() throws {
    let theme = try ResolvedTheme(sheet(#"""
        terminal { pixel-mode: bitmap; bitmap-font: "fonts/cozette.bdf"; pixel-scale: 3; }
        """#, file: "/themes/retro/retro.css"))
    #expect(theme.pixel == .bitmap(path: "/themes/retro/fonts/cozette.bdf", scale: 3))
}

@Test func pixelModesResolve() throws {
    #expect(try ResolvedTheme(sheet("terminal { pixel-mode: threshold; }")).pixel
        == .threshold(value: 110, scale: 2))
    #expect(try ResolvedTheme(sheet("terminal { pixel-mode: threshold; pixel-threshold: 90; pixel-scale: 4; }")).pixel
        == .threshold(value: 90, scale: 4))
    #expect(try ResolvedTheme(sheet("terminal { }")).pixel == .off)
}

// MARK: - Validation

private func diagnostics(_ source: String) throws -> [Diagnostic] {
    ThemeVocabulary.validate(try sheet(source))
}

@Test func aMisspelledPropertyIsReportedWithASuggestion() throws {
    // The JSON format loaded four misspelled keys without a word. This is the
    // whole reason the vocabulary exists.
    let found = try diagnostics("terminal {\n  backgroud: #000;\n}")
    let diagnostic = try #require(found.first)
    #expect(diagnostic.location.line == 2)
    #expect(diagnostic.message.contains("backgroud"))
    #expect(diagnostic.message.contains("background"), "it should suggest the fix")
}

@Test func anUnknownElementIsReported() throws {
    let found = try diagnostics("tabbr { color: #fff; }")
    #expect(found.contains { $0.message.contains("tabbr") && $0.message.contains("tabbar") })
}

@Test func anUnknownStateOrClassIsReported() throws {
    #expect(try diagnostics("tab:hovered { color: #fff; }").contains { $0.message.contains("hovered") })
    #expect(try diagnostics("cell.promt { color: #fff; }").contains { $0.message.contains("promt") })
}

@Test func aPropertyOnTheWrongElementIsReported() throws {
    // `indicator` exists, but on tabs, not on dividers.
    let found = try diagnostics("divider { indicator: glow; }")
    #expect(found.contains { $0.message.contains("indicator") && $0.message.contains("divider") })
}

@Test func theWrongKindOfValueIsReported() throws {
    #expect(try !diagnostics("terminal { font-size: #fff; }").isEmpty)
    #expect(try !diagnostics("terminal { background: 12; }").isEmpty)
    #expect(try !diagnostics("tabbar { position: floating; }").isEmpty)
}

@Test func anOutOfRangeNumberIsReported() throws {
    #expect(try diagnostics("pane { opacity: 3; }").contains { $0.message.contains("opacity") })
    #expect(try diagnostics("terminal { min-contrast: 40; }").contains { $0.message.contains("min-contrast") })
}

@Test func anUndefinedVariableIsReported() throws {
    #expect(try diagnostics("tab { color: var(--nope); }").contains { $0.message.contains("--nope") })
    // With a fallback it is deliberate, and fine.
    #expect(try diagnostics("tab { color: var(--nope, #fff); }").isEmpty)
}

@Test func rootHoldsOnlyCustomProperties() throws {
    #expect(try !diagnostics(":root { background: #000; }").isEmpty)
    #expect(try diagnostics(":root { --x: #000; }").isEmpty)
}

@Test func anOverlongPaletteIsReported() throws {
    let seventeen = Array(repeating: "#000000", count: 17).joined(separator: " ")
    #expect(try !diagnostics("terminal { palette: \(seventeen); }").isEmpty)
}

@Test func aCleanSheetHasNoDiagnostics() throws {
    #expect(try diagnostics("""
        :root { --a: #ff2e88; }
        terminal { background: #000; font-size: 13; palette: #000 var(--a); }
        tab:active { indicator: glow; indicator-color: var(--a); }
        pane:focused { opacity: 1; }
        """).isEmpty)
}

@Test(arguments: ["cyberpunk", "fantasy"])
func theShippedThemesAreClean(_ name: String) throws {
    // The examples are the documentation; a warning in one is a bug in one.
    guard let directory = themesDirectory() else { return }
    let found = ThemeVocabulary.validate(try Cascade.load(contentsOf: directory + "\(name).css"))
    #expect(found.isEmpty, "\(found.map(\.description))")
}

// MARK: - No orphans

@Test func everyPropertyInTheVocabularyIsReadByTheResolver() throws {
    // The JSON format shipped four properties nothing read. Here, a property
    // the vocabulary accepts but the resolver ignores fails this test.
    var source = ""
    for schema in ThemeVocabulary.elements {
        let selector = schema.element
        var declarations: [String] = []
        for (property, kind) in schema.properties {
            declarations.append("\(property): \(kind.sampleValue);")
        }
        source += "\(selector) { \(declarations.joined(separator: " ")) }\n"
        for role in schema.classes {
            source += "\(selector).\(role) { \(declarations.joined(separator: " ")) }\n"
        }
        for state in schema.states {
            source += "\(selector):\(state) { \(declarations.joined(separator: " ")) }\n"
        }
    }

    let cascade = try sheet(source)
    var reads = Set<String>()
    _ = ResolvedTheme(cascade, recordingReads: &reads)

    for schema in ThemeVocabulary.elements {
        for property in schema.properties.keys {
            #expect(
                reads.contains("\(schema.element).\(property)"),
                "'\(property)' on '\(schema.element)' is accepted but never read"
            )
        }
    }
}
