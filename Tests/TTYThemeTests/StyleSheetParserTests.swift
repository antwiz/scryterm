import Foundation
import Testing

@testable import TTYTheme

private func parse(_ source: String) throws -> StyleSheet {
    try StyleSheetParser.parse(source, file: "test.css")
}

// MARK: - Structure

@Test func anEmptySheetHasNoRules() throws {
    let sheet = try parse("")
    #expect(sheet.rules.isEmpty)
    #expect(sheet.name == nil)
}

@Test func aRuleHasASelectorAndDeclarations() throws {
    let sheet = try parse("terminal { background: #0a0812; font-size: 13; }")
    #expect(sheet.rules.count == 1)
    let rule = sheet.rules[0]
    #expect(rule.selectors.map(\.element) == ["terminal"])
    #expect(rule.declarations.map(\.property) == ["background", "font-size"])
}

@Test func theLastDeclarationNeedsNoSemicolon() throws {
    let sheet = try parse("tab { color: #fff }")
    #expect(sheet.rules[0].declarations.map(\.property) == ["color"])
}

@Test func commentsAreIgnoredAnywhere() throws {
    let sheet = try parse(
        """
        /* a theme */
        terminal /* inline */ {
          /* before */ background: #000; /* after */
        }
        """)
    #expect(sheet.rules.count == 1)
    #expect(sheet.rules[0].declarations.count == 1)
}

@Test func selectorListsShareDeclarations() throws {
    let sheet = try parse("tab, tab:active { padding: 12; }")
    #expect(sheet.rules[0].selectors.count == 2)
}

// MARK: - Selectors

@Test func classesAndStatesAreParsed() throws {
    let selector = try parse("cell.prompt.input:focused:active {}").rules[0].selectors[0]
    #expect(selector.element == "cell")
    #expect(selector.classes == ["prompt", "input"])
    #expect(selector.states == ["focused", "active"])
}

@Test func rootAndUniversalSelectors() throws {
    let rules = try parse(":root { --a: #fff; } * { color: #000; }").rules
    #expect(rules[0].selectors[0].isRoot)
    #expect(rules[1].selectors[0].element == nil, "* matches any element")
    #expect(!rules[1].selectors[0].isRoot)
}

@Test func specificityCountsClassesAndStatesAboveElements() throws {
    func specificity(_ text: String) throws -> Specificity {
        try parse("\(text) {}").rules[0].selectors[0].specificity
    }
    #expect(try specificity("tab") < specificity("tab:active"))
    #expect(try specificity("tab:active") < specificity("tab.pinned:active"))
    #expect(try specificity("*") < specificity("tab"))
    // A class and a state weigh the same, as in CSS.
    #expect(try specificity("cell.prompt") == specificity("tab:active"))
}

// MARK: - Values

@Test func valuesAreTyped() throws {
    let declarations = try parse(
        """
        x {
          c: #ff2e88;
          short: #f28;
          n: 13;
          f: 0.45;
          neg: -2;
          px: 14px;
          s: "Menlo";
          single: 'Berkeley Mono';
          k: bold;
        }
        """
    ).rules[0].declarations
    let values = Dictionary(uniqueKeysWithValues: declarations.map { ($0.property, $0.value) })

    #expect(values["c"] == [.color(ThemeColor(hex: "#ff2e88")!)])
    #expect(values["short"] == [.color(ThemeColor(hex: "#ff2288")!)])
    #expect(values["n"] == [.number(13)])
    #expect(values["f"] == [.number(0.45)])
    #expect(values["neg"] == [.number(-2)])
    // A unit suffix is tolerated, since people will type it.
    #expect(values["px"] == [.number(14)])
    #expect(values["s"] == [.string("Menlo")])
    #expect(values["single"] == [.string("Berkeley Mono")])
    #expect(values["k"] == [.keyword("bold")])
}

@Test func multiValueDeclarationsKeepTheirOrder() throws {
    let value = try parse("terminal { palette: #000 #f00 #0f0; }").rules[0].declarations[0].value
    #expect(value.count == 3)
    #expect(value[1] == .color(ThemeColor(hex: "#f00")!))
}

@Test func declarationsMayContinueAcrossLines() throws {
    let value = try parse(
        """
        terminal {
          palette: #000 #111
                   #222 #333;
        }
        """
    ).rules[0].declarations[0].value
    #expect(value.count == 4)
}

@Test func variableReferencesAreParsed() throws {
    let value = try parse("x { c: var(--accent); }").rules[0].declarations[0].value
    #expect(value == [.variable(name: "--accent", fallback: nil)])

    let withFallback = try parse("x { c: var(--accent, #fff); }").rules[0].declarations[0].value
    #expect(withFallback == [.variable(name: "--accent", fallback: [.color(ThemeColor(hex: "#fff")!)])])
}

@Test func customPropertiesAreDeclarations() throws {
    let declaration = try parse(":root { --neon: #ff2e88; }").rules[0].declarations[0]
    #expect(declaration.property == "--neon")
}

@Test func importantIsRecognisedAndStripped() throws {
    let declaration = try parse("x { c: #fff !important; }").rules[0].declarations[0]
    #expect(declaration.important)
    #expect(declaration.value == [.color(ThemeColor(hex: "#fff")!)])
}

// MARK: - At-rules

@Test func themeNameComesFromAtTheme() throws {
    #expect(try parse(#"@theme "Neon Sublevel";"#).name == "Neon Sublevel")
}

@Test func importsAreCollectedInOrder() throws {
    let sheet = try parse(#"@import "base.css"; @import 'colors.css';"#)
    #expect(sheet.imports == ["base.css", "colors.css"])
}

// MARK: - Locations and errors

@Test func declarationsKnowWhereTheyAre() throws {
    let sheet = try parse(
        """
        /* line 1 */
        terminal {
          background: #000;
          font-size: 13;
        }
        """)
    let declarations = sheet.rules[0].declarations
    #expect(declarations[0].location.line == 3)
    #expect(declarations[1].location.line == 4)
    #expect(declarations[0].location.file == "test.css")
}

@Test func anUnclosedBlockIsAnErrorWithALine() {
    do {
        _ = try parse("terminal {\n  background: #000;\n")
        Issue.record("an unclosed block should not parse")
    } catch let error as StyleSheetError {
        #expect(error.location.line >= 2)
        #expect(error.description.contains("test.css"))
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Test func aBadColourIsAnErrorThatNamesIt() {
    do {
        _ = try parse("terminal {\n  background: #zzzzzz;\n}")
        Issue.record("a bad colour should not parse")
    } catch let error as StyleSheetError {
        #expect(error.location.line == 2)
        #expect(error.message.contains("#zzzzzz"))
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Test func anUnterminatedCommentIsAnError() {
    #expect(throws: StyleSheetError.self) { try parse("/* never closed") }
}

@Test func aDeclarationWithoutAColonIsAnError() {
    #expect(throws: StyleSheetError.self) { try parse("terminal { background #000; }") }
}

@Test func anEmptySelectorIsAnError() {
    #expect(throws: StyleSheetError.self) { try parse("{ color: #fff; }") }
}
