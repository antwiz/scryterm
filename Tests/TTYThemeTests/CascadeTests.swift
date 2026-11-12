import Foundation
import Testing

@testable import TTYTheme

private func cascade(_ sources: String...) throws -> Cascade {
    try Cascade(
        sources.enumerated().map { index, source in
            try StyleSheetParser.parse(source, file: "sheet\(index).css")
        })
}

private let white = ThemeColor(hex: "#ffffff")!
private let black = ThemeColor(hex: "#000000")!
private let red = ThemeColor(hex: "#ff0000")!

// MARK: - Matching

@Test func aTypeSelectorStylesItsElement() throws {
    let style = try cascade("tab { color: #fff; }").style(for: "tab")
    #expect(style.color("color") == white)
}

@Test func otherElementsAreUnaffected() throws {
    let style = try cascade("tab { color: #fff; }").style(for: "tabbar")
    #expect(style.color("color") == nil)
}

@Test func aStateOnlyMatchesInThatState() throws {
    let sheet = try cascade("tab:active { color: #fff; }")
    #expect(sheet.style(for: "tab").color("color") == nil)
    #expect(sheet.style(for: "tab", states: ["active"]).color("color") == white)
}

@Test func aClassOnlyMatchesElementsWithIt() throws {
    let sheet = try cascade("cell.prompt { color: #fff; }")
    #expect(sheet.style(for: "cell").color("color") == nil)
    #expect(sheet.style(for: "cell", classes: ["prompt"]).color("color") == white)
    // An element with more classes than the selector names still matches.
    #expect(sheet.style(for: "cell", classes: ["prompt", "input"]).color("color") == white)
}

@Test func theUniversalSelectorMatchesEverything() throws {
    let sheet = try cascade("* { color: #fff; }")
    #expect(sheet.style(for: "tab").color("color") == white)
    #expect(sheet.style(for: "divider").color("color") == white)
}

@Test func rootStylesNoElement() throws {
    // :root holds variables; it is not a stand-in for every element.
    let sheet = try cascade(":root { color: #fff; }")
    #expect(sheet.style(for: "terminal").color("color") == nil)
}

// MARK: - Precedence

@Test func moreSpecificWins() throws {
    let sheet = try cascade(
        """
        tab:active { color: #fff; }
        tab { color: #000; }
        """)
    // Later in the file, but less specific.
    #expect(sheet.style(for: "tab", states: ["active"]).color("color") == white)
    #expect(sheet.style(for: "tab").color("color") == black)
}

@Test func equalSpecificityFallsToSourceOrder() throws {
    let sheet = try cascade(
        """
        tab { color: #fff; }
        tab { color: #000; }
        """)
    #expect(sheet.style(for: "tab").color("color") == black)
}

@Test func aLaterSheetWinsTies() throws {
    // This is what makes an override file work: the same selector in a sheet
    // layered later replaces the theme's value.
    let sheet = try cascade("tab { color: #fff; }", "tab { color: #000; }")
    #expect(sheet.style(for: "tab").color("color") == black)
}

@Test func aLaterSheetDoesNotBeatAMoreSpecificRule() throws {
    // Plain CSS: specificity is compared before source order, even across
    // sheets. An override has to be at least as specific to win.
    let sheet = try cascade("tab:active { color: #fff; }", "tab { color: #000; }")
    #expect(sheet.style(for: "tab", states: ["active"]).color("color") == white)
}

@Test func importantBeatsSpecificity() throws {
    // How command-line flags win: they arrive as an important layer.
    let sheet = try cascade("tab:active { color: #fff; }", "tab { color: #000 !important; }")
    #expect(sheet.style(for: "tab", states: ["active"]).color("color") == black)
}

@Test func propertiesCascadeIndependently() throws {
    let sheet = try cascade(
        """
        tab { color: #fff; padding: 12; }
        tab:active { color: #000; }
        """)
    let active = sheet.style(for: "tab", states: ["active"])
    #expect(active.color("color") == black)
    #expect(active.number("padding") == 12, "padding is not overridden, so it carries")
}

@Test func aSelectorListUsesItsBestMatch() throws {
    let sheet = try cascade(
        """
        tab, tab:active { color: #fff; }
        tab:active { color: #000; }
        """)
    // The first rule matches an active tab through `tab:active`, which ties
    // with the second rule's specificity -- so source order decides.
    #expect(sheet.style(for: "tab", states: ["active"]).color("color") == black)
}

// MARK: - Variables

@Test func variablesSubstitute() throws {
    let sheet = try cascade(
        """
        :root { --accent: #ff0000; }
        tab { color: var(--accent); }
        """)
    #expect(sheet.style(for: "tab").color("color") == red)
}

@Test func variablesSubstituteInsideLists() throws {
    let sheet = try cascade(
        """
        :root { --hot: #ff0000; }
        terminal { palette: #000 var(--hot) #fff; }
        """)
    #expect(sheet.style(for: "terminal").colors("palette") == [black, red, white])
}

@Test func variablesMayReferToVariables() throws {
    let sheet = try cascade(
        """
        :root { --base: #ff0000; --accent: var(--base); }
        tab { color: var(--accent); }
        """)
    #expect(sheet.style(for: "tab").color("color") == red)
}

@Test func aLaterSheetCanRedefineAVariable() throws {
    // Changing one variable recolours everything that uses it -- the reason
    // to have them at all.
    let sheet = try cascade(
        ":root { --accent: #ffffff; } tab { color: var(--accent); }",
        ":root { --accent: #ff0000; }"
    )
    #expect(sheet.style(for: "tab").color("color") == red)
}

@Test func anUndefinedVariableUsesItsFallback() throws {
    let sheet = try cascade("tab { color: var(--missing, #fff); }")
    #expect(sheet.style(for: "tab").color("color") == white)
}

@Test func anUndefinedVariableWithoutFallbackLeavesThePropertyUnset() throws {
    let sheet = try cascade("tab { color: var(--missing); }")
    #expect(sheet.style(for: "tab").color("color") == nil)
}

@Test func aVariableCycleLeavesThePropertyUnsetRatherThanHanging() throws {
    let sheet = try cascade(
        """
        :root { --a: var(--b); --b: var(--a); }
        tab { color: var(--a); }
        """)
    #expect(sheet.style(for: "tab").color("color") == nil)
}

// MARK: - Typed access

@Test func accessorsReturnNilForTheWrongType() throws {
    let style = try cascade("tab { color: 12; padding: #fff; }").style(for: "tab")
    #expect(style.color("color") == nil)
    #expect(style.number("padding") == nil)
}

@Test func stringsAndKeywordsReadAsText() throws {
    let style = try cascade(#"tab { font-family: "Menlo"; position: bottom; }"#)
        .style(for: "tab")
    #expect(style.string("font-family") == "Menlo")
    #expect(style.keyword("position") == "bottom")
    #expect(style.string("position") == "bottom", "a keyword also reads as text")
    #expect(style.keyword("font-family") == nil, "a quoted string is not a keyword")
}

@Test func theWinningDeclarationKnowsWhereItCameFrom() throws {
    let style = try cascade("tab { color: #fff; }", "\n\ntab { color: #000; }")
        .style(for: "tab")
    let location = try #require(style.location(of: "color"))
    #expect(location.file == "sheet1.css")
    #expect(location.line == 3)
}

// MARK: - Theme name

@Test func theLastNamedSheetNamesTheTheme() throws {
    let sheet = try cascade(#"@theme "Base";"#, #"@theme "Override";"#)
    #expect(sheet.name == "Override")
}

@Test func anUnnamedOverrideKeepsTheThemesName() throws {
    let sheet = try cascade(#"@theme "Base";"#, "tab { color: #fff; }")
    #expect(sheet.name == "Base")
}

// MARK: - Imports

private func write(_ files: [String: String]) throws -> String {
    let directory = NSTemporaryDirectory() + "cascade-\(UUID().uuidString)/"
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    for (name, contents) in files {
        try contents.write(toFile: directory + name, atomically: true, encoding: .utf8)
    }
    return directory
}

@Test func importsComeBeforeTheImportingSheet() throws {
    let directory = try write([
        "base.css": #"@theme "Base"; tab { color: #fff; padding: 4; }"#,
        "mine.css": #"@import "base.css"; tab { color: #000; }"#,
    ])
    defer { try? FileManager.default.removeItem(atPath: directory) }

    let sheet = try Cascade.load(contentsOf: directory + "mine.css")
    let tab = sheet.style(for: "tab")
    #expect(tab.color("color") == black, "the importing sheet overrides")
    #expect(tab.number("padding") == 4, "and inherits what it does not override")
    #expect(sheet.name == "Base")
}

@Test func importsResolveRelativeToTheImportingFile() throws {
    let directory = try write(["inner.css": "tab { color: #fff; }"])
    defer { try? FileManager.default.removeItem(atPath: directory) }
    try FileManager.default.createDirectory(
        atPath: directory + "nested", withIntermediateDirectories: true
    )
    try #"@import "../inner.css";"#.write(
        toFile: directory + "nested/outer.css", atomically: true, encoding: .utf8
    )

    let sheet = try Cascade.load(contentsOf: directory + "nested/outer.css")
    #expect(sheet.style(for: "tab").color("color") == white)
}

@Test func anImportCycleIsAnErrorNotAHang() throws {
    let directory = try write([
        "a.css": #"@import "b.css";"#,
        "b.css": #"@import "a.css";"#,
    ])
    defer { try? FileManager.default.removeItem(atPath: directory) }

    #expect(throws: (any Error).self) { try Cascade.load(contentsOf: directory + "a.css") }
}

@Test func aMissingImportIsAnErrorThatNamesIt() throws {
    let directory = try write(["a.css": #"@import "nope.css";"#])
    defer { try? FileManager.default.removeItem(atPath: directory) }

    do {
        _ = try Cascade.load(contentsOf: directory + "a.css")
        Issue.record("a missing import should fail")
    } catch {
        #expect(String(describing: error).contains("nope.css"))
    }
}

@Test func everyFileInTheCascadeIsListed() throws {
    // The hot-reload watcher has to watch imports too, or editing a base
    // theme does nothing until the importing file is touched.
    let directory = try write([
        "base.css": "tab { color: #fff; }",
        "mine.css": #"@import "base.css";"#,
    ])
    defer { try? FileManager.default.removeItem(atPath: directory) }

    let sheet = try Cascade.load(contentsOf: directory + "mine.css")
    let names = sheet.files.map { ($0 as NSString).lastPathComponent }
    #expect(names == ["base.css", "mine.css"])
}
