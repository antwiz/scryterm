import Foundation
import TTYConfig
import TTYTheme
import Testing

@testable import TTYApp

@MainActor
private func temporaryConfig(_ text: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("config")
    try text.write(to: file, atomically: true, encoding: .utf8)
    return file
}

@MainActor
@Test func aChangeIsSavedIntoTheFileKeepingItsComments() throws {
    let file = try temporaryConfig("# mine\ntheme = fantasy\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(
        file: file, contents: .read(file),
        catalog: ThemeCatalog(directories: []))
    var saved: [Settings] = []
    model.onSave = { settings, _ in saved.append(settings) }

    model.settings.fontSize = 15
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "# mine\ntheme = fantasy\nfont-size = 15\n")
    #expect(saved.last?.fontSize == 15, "the app is told what was saved")
}

@MainActor
@Test func closingTheWindowWithNothingChangedLeavesTheFileAsItWas() throws {
    let text = "# mine\nfont-size = nope\ntheme=fantasy\ntheme-rule = planet mars -> x"
    let file = try temporaryConfig(text)
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .text(text), catalog: ThemeCatalog(directories: []))
    var saves = 0
    model.onSave = { _, _ in saves += 1 }

    let controller = SettingsWindowController(model: model)
    try #require(controller.window).close()
    #expect(saves == 1, "closing saves")
    #expect(try Data(contentsOf: file) == Data(text.utf8))
    #expect(model.diagnostics.map(\.line) == [2, 4], "and still says what it could not read")
}

@MainActor
@Test func anOutsideEditReloadsWithoutBeingWrittenBack() throws {
    let file = try temporaryConfig("theme = fantasy\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .text("theme = fantasy\n"), catalog: ThemeCatalog(directories: []))
    var saves = 0
    model.onSave = { _, _ in saves += 1 }

    model.reload(from: .text("theme = cyberpunk\nfont-size = nope\n"))
    #expect(model.settings.theme == "cyberpunk")
    #expect(model.diagnostics.map(\.line) == [2])
    #expect(saves == 0)
    #expect(
        try String(contentsOf: file, encoding: .utf8) == "theme = fantasy\n",
        "the file is the editor's; reading it does not rewrite it")
}

@MainActor
@Test func choosingAnAppearanceTakesItOutOfTheThemesName() throws {
    let file = try temporaryConfig("theme = both-night\n")
    let folder = file.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: folder) }
    let theme = folder.appendingPathComponent("both.css")
    try "terminal { background: light-dark(#ffffff, #000000); }".write(to: theme, atomically: true, encoding: .utf8)
    let model = SettingsModel(
        file: file, contents: .text("theme = both-night\n"), catalog: ThemeCatalog(directories: [folder]))

    #expect(model.appearance == .dark, "what the name says is what is on screen")
    #expect(model.selectedTheme == theme.path)

    model.appearance = .light
    model.saveNow()
    #expect(model.appearance == .light)
    #expect(try String(contentsOf: file, encoding: .utf8) == "theme = both\nappearance = light\n")

    model.appearance = .system
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "theme = both\nappearance = system\n")
}

@MainActor
@Test func aFileThatNeverChoseAnAppearanceIsShownAsDark() throws {
    let file = try temporaryConfig("# mine\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .text("# mine\n"), catalog: ThemeCatalog(directories: []))
    #expect(model.appearance == .dark, "the window says what is on screen")
}

@MainActor
@Test func companionListsAreEditedAsLinesInTheFile() throws {
    let file = try temporaryConfig("# mine\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .text("# mine\n"), catalog: ThemeCatalog(directories: []))

    #expect(model.isWithheld("env", in: .commands))
    model.setBuiltIn("env", withheld: false, in: .commands)
    model.addCompanionRule("  terraform   output ", to: .commands)
    model.addCompanionRule("*.tfvars", to: .files)
    model.saveNow()
    #expect(
        try String(contentsOf: file, encoding: .utf8)
            == "# mine\ncompanion-withhold = -env\ncompanion-withhold = terraform output\ncompanion-secret-file = *.tfvars\n"
    )
    #expect(!model.isWithheld("env", in: .commands))
    #expect(model.addedCompanionRules(.commands) == ["terraform output"])

    // Adding a built-in back, and removing an added one, leave no trace.
    model.addCompanionRule("env", to: .commands)
    model.removeCompanionRule("terraform output", from: .commands)
    model.removeCompanionRule("*.tfvars", from: .files)
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "# mine\n")
    #expect(model.isWithheld("env", in: .commands))
}

@MainActor
@Test func turningTheGlowOffIsWrittenAsNoGlowAndOnLeavesItToTheTheme() throws {
    let file = try temporaryConfig("# mine\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .text("# mine\n"), catalog: ThemeCatalog(directories: []))
    #expect(model.settings.allowsGlow)

    model.settings.allowsGlow = false
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "# mine\nrecency-glow = 0\n")
    let glowing = "@theme \"T\"; terminal { recency-glow: 0.35; }"
    func strength() throws -> Float {
        let sheet = try StyleSheetParser.parse(glowing, file: "theme.css")
        let theme = ResolvedTheme(Cascade([sheet, model.settings.overrides.stylesheet]))
        return ThemeBridge.rendererOptions(for: theme).glowStrength
    }
    #expect(try strength() == 0, "whatever the theme asks for")

    model.settings.allowsGlow = true
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "# mine\n")
    #expect(try strength() == 0.35)

    model.settings.recencyGlow = 0.8
    model.settings.allowsGlow = true
    #expect(model.settings.recencyGlow == 0.8, "a strength of the user's own is kept")
}

/// A comment with an accent, saved as Latin-1: one byte that is not UTF-8.
private let latin1 = Data("theme = fantasy\n# caf".utf8) + [0xE9, 0x0A]

@MainActor
@Test func aSaveChecksTheFileAsItIsNow() throws {
    let file = try temporaryConfig("theme = cozy\n")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let model = SettingsModel(file: file, contents: .read(file), catalog: ThemeCatalog(directories: []))
    var saves = 0
    model.onSave = { _, _ in saves += 1 }

    // Nothing has told the model of this yet.
    try latin1.write(to: file)
    model.settings.fontSize = 15
    model.saveNow()
    #expect(try Data(contentsOf: file) == latin1)
    #expect(saves == 0)
    #expect(model.diagnostics.map(\.line) == [2])
    #expect(model.settings.fontSize == nil, "a change that was not saved is not shown as made")
    #expect(model.settings.theme == "cozy")

    // Nor of its repair, which must not be written over with what was read before.
    try "theme = fantasy\n".write(to: file, atomically: true, encoding: .utf8)
    model.saveNow()
    #expect(try String(contentsOf: file, encoding: .utf8) == "theme = fantasy\n")
    #expect(model.settings.theme == "fantasy")
    #expect(model.diagnostics.isEmpty)
    #expect(saves == 1)
}
