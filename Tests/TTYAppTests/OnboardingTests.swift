import AppKit
import Foundation
import TTYAttention
import TTYConfig
import TTYPty
import TTYRender
import TTYSession
import TTYTheme
import Testing
import simd

@testable import TTYApp

private let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")

/// Settings on a file of their own that does not exist yet, as a new user's
/// does not, beside the shipped themes.
@MainActor
private func newSettings() -> SettingsModel {
    let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("onboarding-\(UUID().uuidString)/config")
    return SettingsModel(file: file, contents: .missing, catalog: ThemeCatalog(directories: [themes]))
}

private func theme(_ name: String, _ appearance: ThemeAppearance = .dark) throws -> ResolvedTheme {
    ResolvedTheme(
        try Cascade.load(contentsOf: themes.appendingPathComponent("\(name).css").path, appearance: appearance))
}

@MainActor
private func file(of settings: SettingsModel) -> String {
    (try? String(contentsOf: settings.file, encoding: .utf8)) ?? ""
}

@MainActor
private func newModel(
    _ settings: SettingsModel, step: OnboardingStep = .welcome, installed: Set<String> = []
) throws -> OnboardingModel {
    OnboardingModel(settings: settings, theme: try theme("scry"), step: step) {
        installed.contains($0) ? "/bin/\($0)" : nil
    }
}

// MARK: - The screens

@Test @MainActor func theScreensGoForwardAndBackAndOutOfTheLast() throws {
    let model = try newModel(newSettings())
    var finished = 0
    model.onFinish = { finished += 1 }

    model.back()
    #expect(model.step == .welcome, "there is nothing before the first")
    for step in OnboardingStep.allCases.dropFirst() {
        model.advance()
        #expect(model.step == step)
        #expect(model.forward)
    }
    model.back()
    #expect(model.step == .status)
    #expect(!model.forward)
    #expect(finished == 0)
    model.go(to: .shortcuts)
    model.advance()
    #expect(finished == 1)
}

// MARK: - The choices

@Test @MainActor func everyOfferedThemeShipsWithADayAndANight() throws {
    let model = try newModel(newSettings())
    #expect(model.themes.map(\.name) == OnboardingModel.offeredThemes)
    for theme in model.themes { #expect(theme.day != nil, "\(theme.name) has only one page") }
    #expect(model.selectedTheme == model.themes.first?.path, "the default is the one already chosen")
}

@Test @MainActor func aChoiceNeverReplacesAFileThatCannotBeRead() throws {
    let file = newSettings().file
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let latin1 = Data("# caf".utf8) + [0xE9, 0x0A]
    try latin1.write(to: file)
    let settings = SettingsModel(file: file, contents: .read(file), catalog: ThemeCatalog(directories: [themes]))
    let model = try newModel(settings, step: .theme)

    model.choose(try #require(model.themes.last))
    #expect(try Data(contentsOf: file) == latin1)
    #expect(model.selectedTheme == model.themes.first?.path, "the choice was not made")
    #expect(settings.fileProblem != nil, "which the screen explains")
}

@Test @MainActor func aChoiceIsInTheFileAtOnce() throws {
    let settings = newSettings()
    defer { try? FileManager.default.removeItem(at: settings.file.deletingLastPathComponent()) }
    let model = try newModel(settings)

    model.choose(try #require(model.themes.first { $0.name == "cozy" }))
    #expect(file(of: settings).contains("theme = cozy"))
    model.change { $0.appearance = .light }
    #expect(file(of: settings).contains("appearance = light"))
    model.quickTerminal = true
    #expect(file(of: settings).contains("ctrl+grave"))
    model.quickTerminal = false
    #expect(!file(of: settings).contains("ctrl+grave"))
}

@Test @MainActor func walkingThroughWithoutChoosingWritesNothing() throws {
    let settings = newSettings()
    let model = try newModel(settings)
    for _ in OnboardingStep.allCases { model.advance() }
    model.choose(try #require(model.themes.first))
    #expect(!FileManager.default.fileExists(atPath: settings.file.path))
}

@Test @MainActor func theThemesOwnSizeIsNotWrittenDown() throws {
    let settings = newSettings()
    defer { try? FileManager.default.removeItem(at: settings.file.deletingLastPathComponent()) }
    let model = try newModel(settings)
    let own = model.fontSize

    model.setFontSize(own + 2)
    #expect(settings.settings.fontSize == own + 2)
    model.setFontSize(own)
    #expect(settings.settings.fontSize == nil, "so a theme chosen later brings its own")
    model.setFontSize(400)
    #expect(model.fontSize == OnboardingModel.sizes.upperBound)
}

@Test @MainActor func onlyInstalledFontsAreOfferedAndAlwaysTheOneInUse() throws {
    let settings = newSettings()
    let model = try newModel(settings)
    let installed = ["Hack", "Iosevka", "Fira Code", "JetBrains Mono", "Papyrus", "Zapfino"]
    #expect(model.offeredFonts(installed: installed) == ["JetBrains Mono", "Fira Code", "Hack", "Iosevka"])
    settings.settings.fontFamily = "Papyrus"
    let offered = model.offeredFonts(installed: installed)
    #expect(offered.count == 4)
    #expect(offered.last == "Papyrus")
}

@Test @MainActor func theAgentsNamedAreTheOnesInstalled() throws {
    #expect(try newModel(newSettings()).agents.isEmpty)
    #expect(try newModel(newSettings(), installed: ["codex", "claude"]).agents == ["Claude Code", "Codex"])
}

@Test @MainActor func theThemesOwnMarksAreAChoiceAndShownAsTheTabsShowThem() throws {
    let settings = newSettings()
    defer { try? FileManager.default.removeItem(at: settings.file.deletingLastPathComponent()) }
    let model = try newModel(settings)
    var offered: [StatusSymbols] { SymbolTable.sets(for: model.symbols, themeIcons: model.themeIcons) }
    #expect(model.symbols == StatusSymbolChoice(.theme), "a whole set, until one is picked apart")
    #expect(offered == [.theme, .signs, .faces, .weather], "Scry's own are the plain shapes")

    let cozy = try theme("cozy")
    model.readMarks(of: cozy)
    #expect(offered == [.theme, .shapes, .signs, .faces, .weather])
    #expect(
        SymbolTable.frames(.waiting, in: .theme, themeIcons: model.themeIcons).first
            == ThemeIcons(cozy)?.rows(.markWaiting), "a heart, as in its tabs")

    model.symbols = StatusSymbolChoice(.faces)
    #expect(file(of: settings) == "status-symbols = faces\n")
    model.symbols.pick(.weather, for: .failed)
    #expect(file(of: settings) == "status-symbols = faces\nstatus-symbol-failed = weather\n")
    model.symbols = StatusSymbolChoice(.theme)
    #expect(!file(of: settings).contains("status-symbol"), "a set takes every status with it")
}

// MARK: - The colours

@Test @MainActor func everyOfferedThemeIsLegibleByDayAndByNight() throws {
    for name in OnboardingModel.offeredThemes {
        for appearance in [ThemeAppearance.dark, .light] {
            let look = OnboardingLook(try theme(name, appearance))
            #expect(look.isDark == (appearance == .dark), "\(name)")
            #expect(look.ink.contrast(with: look.page) >= 4.5, "\(name) \(appearance): words")
            #expect(look.onAccent.contrast(with: look.accent) >= 4.5, "\(name) \(appearance): the button's words")
            for mark in [look.accent, look.waiting, look.finished, look.failed] {
                #expect(mark.contrast(with: look.page) >= 2, "\(name) \(appearance): a mark")
            }
        }
    }
}

// MARK: - The field

private func page(_ colour: Float, strength: Float = 0) throws -> PixelField.Page {
    var page = PixelField.Page(OnboardingLook(try theme("scry")), strength: strength)
    page.colour = .init(repeating: colour)
    return page
}

@Test func aWaveTurnsThePageFromWhereItStartsAndThenStops() throws {
    var field = PixelField(columns: 60, rows: 30, cell: 8, page: try page(0))
    #expect(!field.isMoving(at: 0), "at rest nothing is drawn")
    field.send(from: .zero, to: try page(1), at: 10)

    #expect(field.colour(x: 59, y: 29, at: 10.05) == .zero, "the wave has not reached the far corner")
    #expect(field.colour(x: 0, y: 0, at: 10.2) != .zero)
    #expect(field.isMoving(at: 10.2))
    #expect(!field.isMoving(at: 12))
    let settled = field.colour(x: 59, y: 29, at: 12)
    #expect(simd_distance(settled, .one) < 0.02)
}

@Test func reducedMotionTurnsThePageAtOnce() throws {
    var field = PixelField(columns: 10, rows: 10, cell: 8, page: try page(0))
    field.settle(to: try page(1))
    #expect(!field.isMoving(at: 0))
    #expect(field.colour(x: 9, y: 9, at: 0) == .one)
}

// MARK: - The window

/// Onboarding as the app builds it, on real panes.
@MainActor
private func newWindow(_ settings: SettingsModel, step: OnboardingStep = .welcome) throws -> OnboardingWindowController
{
    let glyphs = try SharedGlyphs.lookUp(.init(family: "Menlo", size: 13), displayScale: 2)
    return try OnboardingWindowController(settings: settings, theme: try theme("scry"), step: step) { program in
        let session = try TerminalSession(
            program,
            size: PtySize(
                columns: 60, rows: 24, cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                cellHeightPx: glyphs.glyphs.metrics.cellHeight))
        return try TerminalView(session: session, glyphs: glyphs, options: TerminalRenderer.Options())
    }
}

@MainActor
private func waitUntil(_ limit: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
    let end = ContinuousClock.now + limit
    while !condition() {
        guard ContinuousClock.now < end else { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// Sends an event to a screen that may still be arriving, again until it
/// answers: a control not there yet drops the event, and one that is there
/// acts before `event` returns, so it never acts twice.
@MainActor
private func send(_ event: () throws -> Void, until answered: () -> Bool) async throws -> Bool {
    let end = ContinuousClock.now + .seconds(10)
    while true {
        try event()
        if answered() { return true }
        guard ContinuousClock.now < end else { return false }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@Test @MainActor func thePreviewsTabsShowTheFourStatesTheTableNames() async throws {
    let controller = try newWindow(newSettings(), step: .status)
    defer { controller.close() }
    let host = try #require(
        controller.window.contentView?.subviews.compactMap { $0 as? OnboardingPreview }.first
    ).host
    var moods: [PaneAttention.Mood] { host.allPanes.map(\.mood) }
    #expect(await waitUntil { moods == [.working, .waiting, .done, .failed] }, "\(moods)")
}

@Test @MainActor func returnAndEscapeReachTheControlsNotThePreview() async throws {
    _ = NSApplication.shared
    let controller = try newWindow(newSettings())
    defer { controller.close() }
    controller.present()
    // AppKit sends a key to the window last made key, whatever window the
    // event names, and a test running beside this one makes its own key.
    func press(_ characters: String, _ code: UInt16) throws {
        controller.window.makeKey()
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: controller.window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        NSApp.sendEvent(event)
    }
    #expect(try await send({ try press("\r", 36) }, until: { controller.model.step == .theme }))
    #expect(try await send({ try press("\u{1b}", 53) }, until: { controller.model.step == .welcome }))
}

/// A symbol is a button on top of its row's, so a click has two places to go.
@Test @MainActor func aClickOnASymbolPicksItAndAClickOnItsRowTakesTheSet() async throws {
    _ = NSApplication.shared
    let controller = try newWindow(newSettings())
    defer { controller.close() }
    controller.present()
    controller.model.go(to: .status)
    // Points from the window's top left, in the Faces row. The row rises
    // into place, and these are on it from when it first takes a click.
    func click(_ x: CGFloat, _ y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: controller.window.frame.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.sendEvent(event)
        }
    }
    var mixed = StatusSymbolChoice(.theme)
    mixed.pick(.faces, for: .waiting)
    #expect(try await send({ try click(279, 261) }, until: { controller.model.symbols == mixed }))
    #expect(
        try await send({ try click(90, 261) }, until: { controller.model.symbols == StatusSymbolChoice(.faces) }))
}

@Test @MainActor func theCloseButtonLeavesAsSkipDoes() async throws {
    let controller = try newWindow(newSettings())
    var opened = 0
    var closed = 0
    // Nothing to turn into: opened from the menu, over a terminal.
    controller.openTerminal = {
        opened += 1
        return nil
    }
    controller.onClose = { closed += 1 }
    _ = controller.windowShouldClose(controller.window)
    #expect(await waitUntil { closed == 1 })
    #expect(opened == 1)
}

@Test @MainActor func finishingOpensTheTerminalOnceAndEndsThePreview() async throws {
    let controller = try newWindow(newSettings(), step: .shortcuts)
    let host = try #require(
        controller.window.contentView?.subviews.compactMap { $0 as? OnboardingPreview }.first
    ).host
    let terminal = NSWindow(
        contentRect: NSRect(x: 120, y: 120, width: 500, height: 300), styleMask: [.titled], backing: .buffered,
        defer: false)
    terminal.isReleasedWhenClosed = false
    defer { terminal.close() }
    var opened = 0
    var closed = 0
    controller.openTerminal = {
        opened += 1
        return terminal
    }
    controller.onClose = { closed += 1 }

    controller.model.advance()
    controller.model.finish()
    #expect(await waitUntil { closed == 1 })
    #expect(opened == 1)
    #expect(terminal.alphaValue == 1)
    #expect(await waitUntil { host.allPanes.flatMap(\.terminalViews).allSatisfy { $0.session.exit != nil } })
}
