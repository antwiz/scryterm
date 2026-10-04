import Foundation
import Testing
@testable import TTYTheme

private func decode(_ json: String) throws -> Theme {
    try JSONDecoder().decode(Theme.self, from: Data(json.utf8))
}

// MARK: - Colour

@Test func hexColoursParseInTheFormsPeopleType() {
    #expect(ThemeColor(hex: "#ff2e88") == ThemeColor(red: 0xFF, green: 0x2E, blue: 0x88))
    #expect(ThemeColor(hex: "ff2e88") == ThemeColor(red: 0xFF, green: 0x2E, blue: 0x88))
    #expect(ThemeColor(hex: "#FF2E88") == ThemeColor(red: 0xFF, green: 0x2E, blue: 0x88))
    // The CSS shorthand: #abc means #aabbcc.
    #expect(ThemeColor(hex: "#f28") == ThemeColor(red: 0xFF, green: 0x22, blue: 0x88))
    #expect(ThemeColor(hex: "  #0a0812  ") == ThemeColor(red: 0x0A, green: 0x08, blue: 0x12))
}

@Test func malformedColoursAreRejected() {
    #expect(ThemeColor(hex: "") == nil)
    #expect(ThemeColor(hex: "#gg0000") == nil)
    #expect(ThemeColor(hex: "#ff00") == nil)
    #expect(ThemeColor(hex: "rebeccapurple") == nil)
}

@Test func coloursRoundTripThroughJSON() throws {
    let original = ThemeColor(hex: "#3ef39a")!
    let data = try JSONEncoder().encode(original)
    #expect(String(decoding: data, as: UTF8.self) == "\"#3ef39a\"")
    #expect(try JSONDecoder().decode(ThemeColor.self, from: data) == original)
}

@Test func aBadColourSaysWhatItExpected() {
    #expect(throws: (any Error).self) {
        try decode(#"{"name":"x","palette":{"background":"not a colour"}}"#)
    }
}

// MARK: - Minimal documents

@Test func aThemeNeedsOnlyAName() throws {
    // Hand-authored documents should not require spelling out every field, so
    // everything but the name has a default.
    let theme = try decode(#"{"name":"Bare"}"#)
    #expect(theme.name == "Bare")
    #expect(theme.palette.ansi.count == 16)
    #expect(theme.typography.size == 13)
    #expect(theme.chrome.padding == 8)
    #expect(!theme.effects.enabled)
    #expect(theme.effects.roles.isEmpty)
}

@Test func partialSectionsKeepTheirOtherDefaults() throws {
    let theme = try decode(#"""
        {"name":"Partial","palette":{"background":"#101010"},"chrome":{}}
        """#)
    #expect(theme.palette.background == ThemeColor(hex: "#101010"))
    // Untouched, so still the default rather than black.
    #expect(theme.palette.foreground == Theme.Palette().foreground)
    #expect(theme.chrome.padding == 8)
}

@Test func aThemeWithoutANameIsRejected() {
    #expect(throws: (any Error).self) { try decode(#"{"palette":{}}"#) }
}

// MARK: - Roles

@Test func rolesDecodeAsAnObjectNotAnArray() throws {
    // Codable writes a dictionary as a JSON object only for String and Int
    // keys; anything else becomes a flat array. A theme has to read as an
    // object, so roles are coded through [String: RoleStyle].
    let theme = try decode(#"""
        {
          "name": "Roles",
          "effects": {
            "roles": {
              "prompt": { "tint": "#ff2e88", "emphasis": 220, "bold": true },
              "hyperlink": { "underline": true }
            }
          }
        }
        """#)
    #expect(theme.effects.roles.count == 2)
    let prompt = try #require(theme.effects.roles[.prompt])
    #expect(prompt.tint == ThemeColor(hex: "#ff2e88"))
    #expect(prompt.emphasis == 220)
    #expect(prompt.bold == true)
    // Unset stays unset rather than defaulting to a value the theme did not
    // choose -- the renderer must be able to tell "no opinion" from "off".
    #expect(prompt.underline == nil)
    #expect(theme.effects.roles[.hyperlink]?.underline == true)
}

@Test func anUnknownRoleNamesTheOnesThatExist() throws {
    do {
        _ = try decode(#"{"name":"x","effects":{"roles":{"sidebar":{}}}}"#)
        Issue.record("an unknown role should not decode")
    } catch {
        let message = String(describing: error)
        #expect(message.contains("prompt"), "the error should list the known roles")
    }
}

@Test func roleStylesDefaultToNoEffect() throws {
    let theme = try decode(#"{"name":"x","effects":{"roles":{"input":{}}}}"#)
    let input = try #require(theme.effects.roles[.input])
    #expect(input.tint == nil)
    #expect(input.emphasis == 0)
    #expect(input.glow == 0)
}

// MARK: - Typography

@Test func pixelModesDecode() throws {
    let off = try decode(#"{"name":"x","typography":{"pixel":{"mode":"off"}}}"#)
    #expect(off.typography.pixel == .off)
    #expect(off.typography.pixel.scale == 1)

    let threshold = try decode(#"""
        {"name":"x","typography":{"pixel":{"mode":"threshold","threshold":90,"scale":3}}}
        """#)
    #expect(threshold.typography.pixel == .threshold(value: 90, scale: 3))
    #expect(threshold.typography.pixel.scale == 3)

    let bitmap = try decode(#"""
        {"name":"x","typography":{"pixel":{"mode":"bitmap","path":"/f.bdf"}}}
        """#)
    #expect(bitmap.typography.pixel == .bitmap(path: "/f.bdf", scale: 2))
}

@Test func anUnknownPixelModeIsRejected() {
    #expect(throws: (any Error).self) {
        try decode(#"{"name":"x","typography":{"pixel":{"mode":"ascii-art"}}}"#)
    }
}

// MARK: - Resolution

@Test func resolutionPadsAShortPalette() {
    // A theme that only cares about the first eight colours should not have
    // to spell out the bright ones.
    var theme = Theme(name: "Short")
    theme.palette.ansi = Array(Theme.Palette.defaultAnsi.prefix(8))
    let resolved = theme.resolved()
    #expect(resolved.ansi.count == 16)
    #expect(resolved.ansi[0] == Theme.Palette.defaultAnsi[0])
}

@Test func resolutionTrimsAnOverlongPalette() {
    var theme = Theme(name: "Long")
    theme.palette.ansi = Theme.Palette.defaultAnsi + Theme.Palette.defaultAnsi
    #expect(theme.resolved().ansi.count == 16)
}

@Test func resolutionCarriesEveryKnobAcross() throws {
    let theme = try decode(#"""
        {
          "name": "Full",
          "palette": { "background": "#0a0812", "cursor": "#ff2e88" },
          "typography": { "family": "Menlo", "size": 15,
                          "pixel": { "mode": "threshold", "scale": 2 } },
          "chrome": { "padding": 20 },
          "effects": {
            "enabled": true, "minimumContrast": 2.5,
            "recency": { "strength": 0.9, "decay": 9 },
            "roles": { "prompt": { "glow": 0.45 } }
          }
        }
        """#)
    let resolved = theme.resolved()
    #expect(resolved.name == "Full")
    #expect(resolved.background == ThemeColor(hex: "#0a0812"))
    #expect(resolved.cursor == ThemeColor(hex: "#ff2e88"))
    #expect(resolved.fontFamily == "Menlo")
    #expect(resolved.fontSize == 15)
    #expect(resolved.pixel.scale == 2)
    #expect(resolved.padding == 20)
    #expect(resolved.effectsEnabled)
    #expect(resolved.minimumContrast == 2.5)
    #expect(resolved.recencyStrength == 0.9)
    #expect(resolved.recencyDecay == 9)
    #expect(resolved.roles[.prompt]?.glow == 0.45)
}

// MARK: - Shipped themes

@Test(arguments: ["cyberpunk", "fantasy"])
func shippedThemesLoad(_ name: String) throws {
    // These are the documentation as much as the code: if one stops parsing,
    // the format changed under them.
    let path = FileManager.default.currentDirectoryPath + "/themes/\(name).json"
    guard FileManager.default.fileExists(atPath: path) else { return }

    let theme = try Theme.load(contentsOf: path)
    #expect(!theme.name.isEmpty)
    #expect(theme.description?.isEmpty == false, "a shipped theme should explain itself")
    #expect(theme.palette.ansi.count == 16)
    #expect(theme.effects.roles[.prompt] != nil, "both examples style the prompt")

    // And they round-trip, so the encoder and decoder agree.
    let reencoded = try JSONDecoder().decode(Theme.self, from: theme.encoded())
    #expect(reencoded == theme)
}

@Test func theTwoExamplesAreActuallyDifferent() throws {
    let directory = FileManager.default.currentDirectoryPath + "/themes/"
    guard FileManager.default.fileExists(atPath: directory + "cyberpunk.json") else { return }

    let cyber = try Theme.load(contentsOf: directory + "cyberpunk.json").resolved()
    let fantasy = try Theme.load(contentsOf: directory + "fantasy.json").resolved()

    // The point of shipping two: they should disagree about nearly everything
    // a theme controls, or the format is not carrying enough.
    #expect(cyber.background != fantasy.background)
    #expect(cyber.foreground != fantasy.foreground)
    #expect(cyber.cursor != fantasy.cursor)
    #expect(cyber.padding != fantasy.padding)
    #expect(cyber.fontSize != fantasy.fontSize)
    #expect(cyber.ansi != fantasy.ansi)
    #expect(cyber.roles[.prompt]?.tint != fantasy.roles[.prompt]?.tint)
    // Cyberpunk glows; the scriptorium is lit by one candle and does not.
    #expect(cyber.recencyStrength > 0)
    #expect(fantasy.recencyStrength == 0)
}

@Test func loadingReportsMissingAndMalformedFiles() {
    #expect(throws: (any Error).self) { try Theme.load(contentsOf: "/nope/theme.json") }

    let path = NSTemporaryDirectory() + "bad-\(UUID().uuidString).json"
    try? "{ not json".write(toFile: path, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(throws: (any Error).self) { try Theme.load(contentsOf: path) }
}

// MARK: - Tab bar

@Test func theTabBarDefaultsToSomethingReasonable() throws {
    let theme = try decode(#"{"name":"x"}"#)
    let tabs = theme.chrome.tabs
    #expect(tabs.position == .top)
    #expect(!tabs.showWithSingleTab, "a terminal that was never tabbed needs no chrome")
    #expect(tabs.indicator == .underline)
    #expect(!tabs.isVertical)
}

@Test func theTabBarDecodesEveryKnob() throws {
    let theme = try decode(#"""
        {
          "name": "Tabbed",
          "chrome": {
            "tabs": {
              "position": "bottom",
              "size": 34,
              "tabSize": 40,
              "background": "#07060e",
              "activeBackground": "#2a0d1f",
              "activeForeground": "#ffffff",
              "inactiveForeground": "#6c6487",
              "borderColor": "#2a1f3d",
              "indicator": "glow",
              "indicatorColor": "#ff2e88",
              "indicatorThickness": 3,
              "cornerRadius": 6,
              "gap": 6,
              "padding": 12,
              "fontSize": 13,
              "showWithSingleTab": true,
              "maxTitleLength": 18
            }
          }
        }
        """#)
    let tabs = theme.chrome.tabs
    #expect(tabs.position == .bottom)
    #expect(tabs.size == 34)
    #expect(tabs.tabSize == 40)
    #expect(tabs.indicator == .glow)
    #expect(tabs.indicatorColor == ThemeColor(hex: "#ff2e88"))
    #expect(tabs.cornerRadius == 6)
    #expect(tabs.showWithSingleTab)
    #expect(tabs.maxTitleLength == 18)
}

@Test func aVerticalBarIsRecognised() throws {
    let theme = try decode(#"{"name":"x","chrome":{"tabs":{"position":"left"}}}"#)
    #expect(theme.chrome.tabs.isVertical)
}

@Test func anUnknownTabPositionIsRejected() {
    #expect(throws: (any Error).self) {
        try decode(#"{"name":"x","chrome":{"tabs":{"position":"floating"}}}"#)
    }
    #expect(throws: (any Error).self) {
        try decode(#"{"name":"x","chrome":{"tabs":{"indicator":"sparkles"}}}"#)
    }
}

@Test func paneAndTabChromeResolveTogether() throws {
    let theme = try decode(#"""
        {
          "name": "Chrome",
          "chrome": {
            "padding": 12, "dividerColor": "#333333", "dividerThickness": 2,
            "focusBorderColor": "#ff0000", "unfocusedDim": 0.4,
            "tabs": { "position": "left", "size": 160 }
          }
        }
        """#)
    let resolved = theme.resolved()
    #expect(resolved.padding == 12)
    #expect(resolved.dividerThickness == 2)
    #expect(resolved.unfocusedDim == 0.4)
    #expect(resolved.tabs.position == .left)
    #expect(resolved.tabs.size == 160)
}

@Test func unfocusedDimIsClampedToASensibleRange() throws {
    var theme = Theme(name: "x")
    theme.chrome.unfocusedDim = 5
    #expect(theme.resolved().unfocusedDim == 1)
    theme.chrome.unfocusedDim = -2
    #expect(theme.resolved().unfocusedDim == 0)
}

@Test func theTwoExamplesStyleTheirTabBarsDifferently() throws {
    let directory = FileManager.default.currentDirectoryPath + "/themes/"
    guard FileManager.default.fileExists(atPath: directory + "cyberpunk.json") else { return }

    let cyber = try Theme.load(contentsOf: directory + "cyberpunk.json").chrome.tabs
    let fantasy = try Theme.load(contentsOf: directory + "fantasy.json").chrome.tabs

    // The point of the tab bar carrying shape and placement rather than only
    // colour: two themes should be able to disagree about what one *is*.
    #expect(cyber.position != fantasy.position)
    #expect(cyber.indicator != fantasy.indicator)
    #expect(cyber.background != fantasy.background)
    #expect(fantasy.isVertical)
    #expect(!cyber.isVertical)
}
