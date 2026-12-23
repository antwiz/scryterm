import Foundation
import Testing

@testable import TTYTheme

private func resolve(_ source: String) throws -> ResolvedTheme {
    ResolvedTheme(Cascade([try StyleSheetParser.parse(source, file: "test.css")]))
}

/// Found from this file, not the working directory: a run from elsewhere must
/// fail or pass on the themes, never quietly skip them.
let shippedThemes =
    URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("themes").path + "/"

private func shipped(_ name: String, _ appearance: ThemeAppearance = .dark) throws -> ResolvedTheme {
    let path = shippedThemes + "\(name).css"
    return ResolvedTheme(try Cascade.load(contentsOf: path, appearance: appearance))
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
    let theme = try resolve(
        """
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
    let theme = try resolve(
        """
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
    let surface = try resolve(
        """
        terminal {
          texture: paper; texture-strength: 0.6;
          vignette: 0.4; vignette-color: #3b2412;
        }
        """
    ).surface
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
    let tabs = try resolve(
        """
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
        """
    ).tabs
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

@Test(arguments: [
    "scry", "cyberpunk", "fantasy", "cozy", "cyberpunk-skull", "fantasy-mimic", "red-alert",
])
func shippedThemesExplainThemselves(_ name: String) throws {
    // These are the documentation as much as the code.
    let path = shippedThemes + "\(name).css"
    let cascade = try Cascade.load(contentsOf: path)
    #expect(cascade.name?.isEmpty == false)
    #expect(cascade.description?.isEmpty == false, "a shipped theme should explain itself")
    #expect(ResolvedTheme(cascade).roles[.prompt] != nil, "both examples style the prompt")
}

@Test func theTwoExamplesAreActuallyDifferent() throws {
    let cyber = try shipped("cyberpunk")
    let fantasy = try shipped("fantasy", .light)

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
    let cyber = try shipped("cyberpunk").tabs
    let fantasy = try shipped("fantasy").tabs

    // The point of the tab bar carrying shape and placement rather than only
    // colour: two themes should be able to disagree about what one *is*.
    #expect(cyber.position != fantasy.position)
    #expect(cyber.indicator != fantasy.indicator)
    #expect(cyber.background != fantasy.background)
    #expect(fantasy.isVertical)
    #expect(!cyber.isVertical)
}

@Test func everyThemeHasADayAndANight() throws {
    // A pair is a file and its `-day` or `-night` sibling, or one file that
    // holds both (`light-dark()`, `@media`). What makes one
    // half a real version of the theme rather than a recolouring is what
    // changes with the page, which nothing warns about at runtime: added
    // light clips to white on a pale page, so sparks and glow just vanish.
    let directory = shippedThemes
    let files = try FileManager.default.contentsOfDirectory(atPath: directory)
    var halves: [String: (light: Int, dark: Int)] = [:]
    for file in files where file.hasSuffix(".css") {
        let name = String(file.dropLast(4))
        let cascade = try Cascade.load(contentsOf: directory + file)
        try checkPage(of: ResolvedTheme(cascade), name)
        if let other = cascade.counterpart { try checkPage(of: ResolvedTheme(other), name) }
    }
    #expect(halves.count >= 3)
    for (family, counts) in halves {
        #expect(counts.light == 1 && counts.dark == 1, "\(family) has \(counts.light) day, \(counts.dark) night")
    }

    func checkPage(of theme: ResolvedTheme, _ name: String) throws {
        let page = relativeLuminance(theme.background)
        let isLight = page > 0.5
        #expect(isLight || page < 0.1, "\(name) is neither a day nor a night page")

        let family = ["-day", "-night"].reduce(name) { $0.hasSuffix($1) ? String($0.dropLast($1.count)) : $0 }
        var counts = halves[family] ?? (0, 0)
        if isLight { counts.light += 1 } else { counts.dark += 1 }
        halves[family] = counts

        #expect(contrast(theme.foreground, theme.background) >= 7, "\(name): text on the page")
        if let prompt = theme.roles[.prompt]?.tint {
            // Bold, and held at the theme's min-contrast when drawn; the
            // bar here is for large text, so a pigment can stay a pigment.
            #expect(contrast(prompt, theme.background) >= 3, "\(name): the prompt on the page")
        }
        guard isLight else { return }
        #expect(theme.recencyStrength == 0, "\(name): a glow on a pale page")
        for (trigger, style) in theme.particles {
            #expect(style.blend == .normal, "\(name): \(trigger) adds light to a pale page")
        }
    }
}

private func relativeLuminance(_ color: ThemeColor) -> Double {
    func linear(_ channel: UInt8) -> Double {
        let c = Double(channel) / 255
        return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
}

private func contrast(_ a: ThemeColor, _ b: ThemeColor) -> Double {
    let (x, y) = (relativeLuminance(a), relativeLuminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

// MARK: - Attention chrome

@Test func everyAttentionElementHasADefaultInTheTheme() throws {
    // Nothing about how attention looks is the app's to decide: a theme that
    // says nothing still resolves to a complete description.
    let theme = try resolve("")
    #expect(theme.attentionBorderColor == ThemeColor(hex: "#ff9500"))
    #expect(theme.attentionBorderWidth == 2)
    #expect(theme.focusBorderWidth == 1)

    let badges = theme.tabs.badges
    #expect(badges.attention.shape == .dot)
    #expect(badges.attention.color == ThemeColor(hex: "#ff9500"))
    #expect(badges.finished.shape == .ring)
    #expect(badges.activity.size < badges.attention.size)
    #expect(badges.attention.position == .trailing)

    let progress = theme.tabs.progress
    #expect(progress.normal.thickness == 2)
    #expect(progress.failed.color == ThemeColor(hex: "#ff3b30"))
    #expect(progress.paused.color == ThemeColor(hex: "#ffcc00"))
    #expect(progress.indeterminate.opacity == 0.35)
    #expect(theme.tabs.borderWidth == 1)
}

@Test func badgesResolvePerState() throws {
    let badges = try resolve(
        """
        badge { position: leading; glow: 1; }
        badge:attention { shape: diamond; size: 10; color: #ff00ff; }
        badge:finished { shape: ring; border-width: 3; color: #00ff00; }
        badge:activity { shape: none; }
        """
    ).tabs.badges
    #expect(
        badges.attention
            == BadgeStyle(
                shape: .diamond, size: 10, color: ThemeColor(hex: "#ff00ff"),
                borderWidth: 1.5, glow: 1, position: .leading
            ))
    #expect(badges.finished.borderWidth == 3)
    #expect(badges.finished.position == .leading, "a bare badge rule reaches every state")
    #expect(badges.activity.shape == .none)
}

@Test func progressResolvesPerState() throws {
    let progress = try resolve(
        """
        progress { color: #00ffff; background: #102030; thickness: 4; }
        progress:failed { color: #ff0000; }
        progress:indeterminate { opacity: 0.5; }
        """
    ).tabs.progress
    #expect(progress.normal.color == ThemeColor(hex: "#00ffff"))
    #expect(progress.normal.background == ThemeColor(hex: "#102030"))
    #expect(progress.failed.color == ThemeColor(hex: "#ff0000"))
    #expect(progress.failed.thickness == 4)
    #expect(
        progress.paused.color == ThemeColor(hex: "#00ffff"),
        "progress:paused matches progress, so it takes the bare rule's colour")
    #expect(progress.indeterminate.opacity == 0.5)
}

@Test func ringsAndTabTextResolve() throws {
    let theme = try resolve(
        """
        pane:focused { border-width: 3; }
        pane:attention { border-color: #ff8800; border-width: 4; }
        tabbar { border-width: 2; }
        tab { font-family: "Courier New"; background: #111111; color: #888888; }
        tab:active { font-weight: bold; }
        tab:attention { color: #ffffff; }
        tab:finished { color: #aaaaaa; }
        tab:activity { background: #222222; }
        """)
    #expect(theme.focusBorderWidth == 3)
    #expect(theme.attentionBorderColor == ThemeColor(hex: "#ff8800"))
    #expect(theme.attentionBorderWidth == 4)
    let tabs = theme.tabs
    #expect(tabs.borderWidth == 2)
    #expect(tabs.fontFamily == "Courier New")
    #expect(!tabs.bold)
    #expect(tabs.activeBold)
    #expect(tabs.attention.foreground == ThemeColor(hex: "#ffffff"))
    #expect(
        tabs.attention.background == ThemeColor(hex: "#111111"),
        "inherited from tab, so the tab itself does not change")
    #expect(tabs.finished.foreground == ThemeColor(hex: "#aaaaaa"))
    #expect(tabs.activity.background == ThemeColor(hex: "#222222"))
}

@Test func unknownBadgeShapesAreReported() throws {
    let diagnostics = ThemeVocabulary.validate(
        Cascade([try StyleSheetParser.parse("badge:attention { shape: star; }", file: "t.css")])
    )
    #expect(diagnostics.contains { $0.message.contains("star") })
}

@Test func aPropertyAStateIgnoresIsReported() throws {
    // The old way to colour a badge parses -- indicator-color is a tab
    // property -- and would silently do nothing.
    let diagnostics = ThemeVocabulary.validate(
        Cascade([
            try StyleSheetParser.parse(
                "tab:attention { indicator-color: #ff0000; color: #ffffff; }", file: "t.css"
            )
        ]))
    #expect(diagnostics.count == 1)
    #expect(diagnostics.first?.message.contains("badge:attention") == true)
    #expect(
        try ThemeVocabulary.validate(
            Cascade([
                StyleSheetParser.parse(
                    "tab:active { indicator-color: #ff0000; } pane:attention { border-width: 3; }",
                    file: "t.css"
                )
            ])
        ).isEmpty)
}

@Test func theIndicatorsInsetAndGlowResolve() throws {
    let defaults = try resolve("").tabs
    #expect(defaults.indicatorInset == 3)
    #expect(defaults.indicatorGlow == nil, "nil derives the halo from the thickness")
    #expect(defaults.indicatorGlowOpacity == 0.85)

    let tabs = try resolve(
        """
        tab:active {
          indicator: glow; indicator-inset: 6; indicator-glow: 18;
          indicator-glow-color: #00ffff; indicator-glow-opacity: 0.5;
        }
        """
    ).tabs
    #expect(tabs.indicatorInset == 6)
    #expect(tabs.indicatorGlow == 18)
    #expect(tabs.indicatorGlowColor == ThemeColor(hex: "#00ffff"))
    #expect(tabs.indicatorGlowOpacity == 0.5)
}

// MARK: - Particles

@Test func particlesAreOffUnlessAThemeAsks() throws {
    #expect(try resolve("").particles.isEmpty)
}

@Test func particleEmittersResolvePerTrigger() throws {
    let particles = try resolve(
        """
        particles { shape: dot; variation: 0.2; }
        particles.typing { count: 6; color: #ff2e88 #7df9ff; size: 0.2; lifetime: 0.4;
                           speed: 6; spread: 120; direction: 270; gravity: 20; }
        particles.bell { count: 24; lifetime: 1.2; gravity: -4; }
        """
    ).particles
    let typing = try #require(particles[.typing])
    #expect(typing.count == 6)
    #expect(typing.colors == [ThemeColor(hex: "#ff2e88")!, ThemeColor(hex: "#7df9ff")!])
    #expect(typing.size == 0.2 && typing.lifetime == 0.4 && typing.speed == 6)
    #expect(typing.spread == 120 && typing.direction == 270 && typing.gravity == 20)
    #expect(typing.shape == .dot, "a bare particles rule reaches every trigger")
    #expect(typing.variation == 0.2)
    #expect(particles[.bell]?.count == 24)
    #expect(particles[.bell]?.gravity == -4)
}

@Test func everyTriggerAndMotionResolves() throws {
    let particles = try resolve(
        """
        particles.success { count: 10; shape: star; origin: line; drag: 3; growth: 2;
                            flicker: 0.5; wobble: 0.3; blend: add; pixel: 0.1; }
        particles.enter   { count: 4; shape: spark; }
        particles.erase   { count: 4; }
        particles.failure { count: 2; shape: glow; }
        particles.alert   { count: 1; shape: ring; }
        """
    ).particles
    let success = try #require(particles[.success])
    #expect(success.shape == .star && success.origin == .line && success.blend == .add)
    #expect(success.drag == 3 && success.growth == 2)
    #expect(success.flicker == 0.5 && success.wobble == 0.3 && success.pixel == 0.1)
    #expect(particles[.enter]?.shape == .spark)
    #expect(particles[.erase]?.growth == -0.5, "unsaid, a particle shrinks to half as it fades")
    #expect(particles[.failure]?.shape == .glow)
    #expect(particles[.alert]?.shape == .ring)
    #expect(particles[.erase]?.blend == .normal && particles[.erase]?.origin == .cursor)
}

@Test func bannersAndPixelArtChromeResolve() throws {
    let tabs = try resolve(
        """
        tabbar { pixel: 2; }
        tab { lines: title directory status; }
        tab-detail { banner: sign; glow: 4; background: #000000; border-color: #ff2e88; }
        tab-detail:active { background: #111111; border-color: #7df9ff; }
        tab-detail.status { banner: ribbon; }
        """
    ).tabs
    #expect(tabs.pixel == 2)
    let directory = try #require(tabs.details[.directory])
    #expect(directory.banner == .sign && directory.glow == 4)
    #expect(directory.background == ThemeColor(hex: "#000000"))
    #expect(directory.activeBackground == ThemeColor(hex: "#111111"))
    #expect(directory.borderColor == ThemeColor(hex: "#ff2e88"))
    #expect(directory.activeBorderColor == ThemeColor(hex: "#7df9ff"))
    #expect(tabs.details[.status]?.banner == .ribbon)
    #expect(try resolve("").tabs.pixel == 0, "smooth unless a theme asks")
}

@Test func pillsAndLineIconsResolve() throws {
    let tabs = try resolve(
        """
        tab { lines: title directory branch; }
        tab-detail { banner: pill; icon: true; }
        tab-detail.branch { icon: false; }
        """
    ).tabs
    #expect(tabs.details[.directory]?.banner == .pill)
    #expect(tabs.details[.directory]?.icon == true)
    #expect(tabs.details[.branch]?.icon == false, "a class can take its icon away")
    #expect(
        try resolve("tab { lines: title directory; }").tabs.details[.directory] == nil,
        "no icon unless a theme asks")
}

@Test func anEmitterWithNoCountIsNotKept() throws {
    #expect(try resolve("particles.typing { color: #ffffff; }").particles.isEmpty)
}

// MARK: - Tab lines

@Test func aTabShowsOnlyItsTitleUnlessAThemeSaysMore() throws {
    let tabs = try resolve("").tabs
    #expect(tabs.lines == [.title])
}

@Test func tabLinesAndDetailsResolve() throws {
    let tabs = try resolve(
        """
        tab { lines: title directory branch status; line-spacing: 4; }
        tab-detail { color: #888888; font-size: 10; }
        tab-detail.status { color: #ff4444; font-weight: bold; }
        tab-detail.status:active { color: #ffffff; }
        """
    ).tabs
    #expect(tabs.lines == [.title, .directory, .branch, .status])
    #expect(tabs.lineSpacing == 4)
    let status = try #require(tabs.details[.status])
    #expect(status.color == ThemeColor(hex: "#ff4444"))
    #expect(status.activeColor == ThemeColor(hex: "#ffffff"))
    #expect(status.bold)
    #expect(status.fontSize == 10, "a bare tab-detail rule reaches every line")
    #expect(tabs.details[.directory]?.color == ThemeColor(hex: "#888888"))
    #expect(
        tabs.details[.directory]?.activeColor == ThemeColor(hex: "#888888"),
        "tab-detail:active matches tab-detail, so it inherits")
}

@Test func anUnknownTabLineIsReported() throws {
    let diagnostics = ThemeVocabulary.validate(
        Cascade([
            try StyleSheetParser.parse(
                "tab { lines: title weather; }", file: "t.css"
            )
        ]))
    #expect(diagnostics.contains { $0.message.contains("weather") })
}

@Test func aThemeLaidOverAnotherKeepsWhatItDoesNotSay() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let base = folder.appendingPathComponent("base.css").path
    let alert = folder.appendingPathComponent("alert.css").path
    try "@theme \"Base\";\nterminal { font-family: \"Palatino\"; padding: 30; background: #ffffff; color: #000000; }\n"
        .write(toFile: base, atomically: true, encoding: .utf8)
    try "@theme \"Alert\";\nterminal { background: #200000; color: #ffdddd; }\n"
        .write(toFile: alert, atomically: true, encoding: .utf8)

    let layered = try ThemeLoading.load(path: alert, over: base, overrides: ThemeOverrides()).theme
    #expect(layered.name == "Alert")
    #expect(layered.background == ThemeColor(red: 0x20, green: 0, blue: 0))
    #expect(layered.fontFamily == "Palatino", "the base's font")
    #expect(layered.padding == 30, "and its padding")
}

@Test func pixelMarksAreTheThemesChoice() throws {
    #expect(try resolve("tabbar { position: left; }").tabs.pixelMarks == false)
    #expect(try resolve("tabbar { marks: pixel; }").tabs.pixelMarks)
    #expect(try resolve("tabbar { marks: smooth; }").tabs.pixelMarks == false)
}

/// A number no layout can hold must not end the app on a hot reload.
@Test(arguments: ["99999999999999999999", "1" + String(repeating: "0", count: 400), "-99999999999999999999"])
func aNumberPastItsRangeIsHeldToIt(_ number: String) throws {
    for schema in ThemeVocabulary.elements {
        for (property, kind) in schema.properties {
            guard case .number = kind else { continue }
            let sheet = try StyleSheetParser.parse("\(schema.element) { \(property): \(number); }", file: "test.css")
            let cascade = Cascade([sheet])
            _ = ResolvedTheme(cascade)
            #expect(!ThemeVocabulary.validate(cascade).isEmpty, "\(schema.element).\(property) is still reported")
        }
    }
    #expect(try resolve("tab { padding: 99999999999999999999; }").tabs.padding == 100)
    #expect(try resolve("terminal { padding: 12; }").padding == 12)
}

@Test func aSpritesBurstFarOutsideItIsRefused() {
    let text = "colors\n  a #ffffff\nparticles p\n  color a\nanimation idle 6\n  a\n  emit p 9223372036854775807 0\n"
    #expect(throws: SpriteSheet.ParseError.self) { try SpriteSheet(parsing: text) }
}
