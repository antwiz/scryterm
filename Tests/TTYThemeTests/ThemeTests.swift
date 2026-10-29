import Foundation
import Testing
@testable import TTYTheme

private func resolve(_ source: String) throws -> ResolvedTheme {
    ResolvedTheme(Cascade([try StyleSheetParser.parse(source, file: "test.css")]))
}

private func shipped(_ name: String) throws -> ResolvedTheme? {
    let path = FileManager.default.currentDirectoryPath + "/themes/\(name).css"
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    return ResolvedTheme(try Cascade.load(contentsOf: path))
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

// MARK: - Resolution

@Test func anOverlongPaletteIsTrimmedToSixteen() throws {
    let twenty = Array(repeating: "#123456", count: 20).joined(separator: " ")
    // Over the vocabulary's limit, so it is also a diagnostic; resolution
    // still has to produce something drawable.
    #expect(try resolve("terminal { palette: \(twenty); }").ansi.count == 16)
}

@Test func resolutionCarriesEveryTerminalKnobAcross() throws {
    let theme = try resolve("""
        @theme "Full";
        terminal {
          background: #0a0812;
          font-family: "Menlo";
          font-size: 15;
          padding: 20;
          min-contrast: 2.5;
          recency-glow: 0.9;
          recency-decay: 9;
          pixel-mode: threshold;
          pixel-scale: 2;
        }
        cursor { background: #ff2e88; }
        cell.prompt { glow: 0.45; }
        """)
    #expect(theme.name == "Full")
    #expect(theme.background == ThemeColor(hex: "#0a0812"))
    #expect(theme.cursor == ThemeColor(hex: "#ff2e88"))
    #expect(theme.fontFamily == "Menlo")
    #expect(theme.fontSize == 15)
    #expect(theme.pixel.scale == 2)
    #expect(theme.padding == 20)
    #expect(theme.effectsEnabled)
    #expect(theme.minimumContrast == 2.5)
    #expect(theme.recencyStrength == 0.9)
    #expect(theme.recencyDecay == 9)
    #expect(theme.roles[.prompt]?.glow == 0.45)
}

@Test func opacityIsClampedToASensibleRange() throws {
    // Out of range is a diagnostic too, but a theme caught mid-edit still has
    // to resolve to something that does not make a pane vanish or glow.
    #expect(try resolve("pane { opacity: 5; }").unfocusedDim == 0)
    #expect(try resolve("pane { opacity: -2; }").unfocusedDim == 1)
}

@Test func paneAndTabChromeResolveTogether() throws {
    let theme = try resolve("""
        terminal { padding: 12; }
        divider { background: #333333; thickness: 2; }
        pane { opacity: 0.6; }
        pane:focused { opacity: 1; border-color: #ff0000; }
        tabbar { position: left; size: 160; }
        """)
    #expect(theme.padding == 12)
    #expect(theme.dividerColor == ThemeColor(hex: "#333333"))
    #expect(theme.dividerThickness == 2)
    #expect(abs(theme.unfocusedDim - 0.4) < 1e-9)
    #expect(theme.focusedDim == 0)
    #expect(theme.focusBorderColor == ThemeColor(hex: "#ff0000"))
    #expect(theme.tabs.position == .left)
    #expect(theme.tabs.size == 160)
}

// MARK: - Surface

@Test func aThemeWithoutASurfaceHasNone() throws {
    let surface = try resolve("").surface
    #expect(surface == SurfaceStyle())
    #expect(!surface.isActive, "an inactive surface costs the renderer nothing")
}

@Test func theSurfaceResolves() throws {
    let surface = try resolve("""
        terminal {
          texture: paper; texture-strength: 0.6;
          vignette: 0.4; vignette-color: #3b2412;
        }
        """).surface
    #expect(surface.texture == .paper)
    #expect(surface.strength == 0.6)
    #expect(surface.vignette == 0.4)
    #expect(surface.vignetteColor == ThemeColor(hex: "#3b2412"))
    #expect(surface.isActive)
}

@Test func aTextureAloneIsAtFullStrength() throws {
    // Naming a texture is asking for it; a strength is for fading it.
    #expect(try resolve("terminal { texture: paper; }").surface.strength == 1)
}

@Test func aVignetteWithoutATextureStillCounts() throws {
    #expect(try resolve("terminal { vignette: 0.3; }").surface.isActive)
}

@Test func anUnknownTextureIsReported() throws {
    let diagnostics = ThemeVocabulary.validate(
        Cascade([try StyleSheetParser.parse("terminal { texture: wood; }", file: "test.css")])
    )
    #expect(diagnostics.contains { $0.message.contains("wood") })
}

// MARK: - Tab bar

@Test func theTabBarDefaultsToSomethingReasonable() throws {
    let tabs = try resolve("").tabs
    #expect(tabs.position == .top)
    #expect(!tabs.showWithSingleTab, "a terminal that was never tabbed needs no chrome")
    #expect(tabs.indicator == .underline)
    #expect(!tabs.isVertical)
}

@Test func theTabBarResolvesEveryKnob() throws {
    let tabs = try resolve("""
        tabbar {
          position: bottom; size: 34; tab-size: 40; gap: 6;
          background: #07060e; border-color: #2a1f3d; show-single: true;
        }
        tab {
          color: #6c6487; background: #100c1a; padding: 12; font-size: 13;
          radius: 6; max-title-length: 18;
        }
        tab:active {
          background: #2a0d1f; color: #ffffff;
          indicator: glow; indicator-color: #ff2e88; indicator-thickness: 3;
        }
        """).tabs
    #expect(tabs.position == .bottom)
    #expect(tabs.size == 34)
    #expect(tabs.tabSize == 40)
    #expect(tabs.gap == 6)
    #expect(tabs.background == ThemeColor(hex: "#07060e"))
    #expect(tabs.borderColor == ThemeColor(hex: "#2a1f3d"))
    #expect(tabs.showWithSingleTab)
    #expect(tabs.inactiveForeground == ThemeColor(hex: "#6c6487"))
    #expect(tabs.inactiveBackground == ThemeColor(hex: "#100c1a"))
    #expect(tabs.padding == 12)
    #expect(tabs.fontSize == 13)
    #expect(tabs.cornerRadius == 6)
    #expect(tabs.maxTitleLength == 18)
    #expect(tabs.activeBackground == ThemeColor(hex: "#2a0d1f"))
    #expect(tabs.activeForeground == ThemeColor(hex: "#ffffff"))
    #expect(tabs.indicator == .glow)
    #expect(tabs.indicatorColor == ThemeColor(hex: "#ff2e88"))
    #expect(tabs.indicatorThickness == 3)
}

@Test func anUnknownTabKeywordIsReportedAndIgnored() throws {
    let source = "tabbar { position: floating; } tab:active { indicator: sparkles; }"
    let diagnostics = ThemeVocabulary.validate(
        Cascade([try StyleSheetParser.parse(source, file: "test.css")])
    )
    #expect(diagnostics.contains { $0.message.contains("floating") })
    #expect(diagnostics.contains { $0.message.contains("sparkles") })

    let tabs = try resolve(source).tabs
    #expect(tabs.position == .top)
    #expect(tabs.indicator == .underline)
}

// MARK: - Shipped themes

@Test(arguments: ["cyberpunk", "fantasy", "parchment"])
func shippedThemesExplainThemselves(_ name: String) throws {
    // These are the documentation as much as the code.
    let path = FileManager.default.currentDirectoryPath + "/themes/\(name).css"
    guard FileManager.default.fileExists(atPath: path) else { return }
    let cascade = try Cascade.load(contentsOf: path)
    #expect(cascade.name?.isEmpty == false)
    #expect(cascade.description?.isEmpty == false, "a shipped theme should explain itself")
    #expect(ResolvedTheme(cascade).roles[.prompt] != nil, "both examples style the prompt")
}

@Test func theTwoExamplesAreActuallyDifferent() throws {
    guard let cyber = try shipped("cyberpunk"), let fantasy = try shipped("fantasy")
    else { return }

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

@Test func theTwoExamplesStyleTheirTabBarsDifferently() throws {
    guard let cyber = try shipped("cyberpunk")?.tabs, let fantasy = try shipped("fantasy")?.tabs
    else { return }

    // The point of the tab bar carrying shape and placement rather than only
    // colour: two themes should be able to disagree about what one *is*.
    #expect(cyber.position != fantasy.position)
    #expect(cyber.indicator != fantasy.indicator)
    #expect(cyber.background != fantasy.background)
    #expect(fantasy.isVertical)
    #expect(!cyber.isVertical)
}

// MARK: - Attention

@Test func attentionStylesResolve() throws {
    let theme = try resolve("""
        pane:attention { border-color: #ff8800; }
        tab { background: #111111; color: #888888; }
        tab:attention { indicator-color: #ff8800; color: #ffffff; }
        tab:activity { indicator-color: #446688; }
        """)
    #expect(theme.attentionBorderColor == ThemeColor(hex: "#ff8800"))
    #expect(theme.tabs.attentionColor == ThemeColor(hex: "#ff8800"))
    #expect(theme.tabs.attentionForeground == ThemeColor(hex: "#ffffff"))
    #expect(theme.tabs.attentionBackground == ThemeColor(hex: "#111111"),
            "inherited from tab, so the tab itself does not change")
    #expect(theme.tabs.activityColor == ThemeColor(hex: "#446688"))
}

@Test func attentionIsTheAppsChoiceWhenAThemeSaysNothing() throws {
    let theme = try resolve("")
    #expect(theme.attentionBorderColor == nil)
    #expect(theme.tabs.attentionColor == nil)
}
