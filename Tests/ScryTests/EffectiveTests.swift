import Foundation
import TTYApp
import TTYConfig
import TTYTheme
import Testing

@testable import scry

private let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("themes")

private func effective(
    _ file: String = "", flags: [String] = [], system: ThemeAppearance = .light
) throws -> Effective {
    Effective(
        options: try parseOptions(flags), settings: TTYConfig.Settings(ConfigFile(parsing: file)),
        catalog: ThemeCatalog(directories: [themes]), system: system)
}

@Test func aFlagWinsOverTheFileAndTheFileOverTheDefault() throws {
    #expect(try effective().columns == 96)
    #expect(try effective("window-width = 120").columns == 120)
    #expect(try effective("window-width = 120", flags: ["--columns", "80"]).columns == 80)

    let layered = try effective("font-size = 11\nfont-family = Monaco", flags: ["--size", "15"]).overrides
    #expect(layered.fontSize == 15)
    #expect(layered.fontFamily == "Monaco", "the flag not given leaves the file's")
}

@Test func whatIsExperimentalOrSetAsideIsOffUntilAskedFor() throws {
    let standard = try effective()
    #expect(!standard.scheduledJobs)
    #expect(!standard.sprites)
    #expect(try effective("scheduled-jobs = true").scheduledJobs)
    #expect(try effective("sprites = true").sprites)
}

@Test func onlyProgramsInAPaneMayControlTheAppUnlessTheFileSaysOtherwise() throws {
    #expect(try effective().control == .panes)
    #expect(try effective("control = all").control == .all)
    #expect(try effective("control = off").control == .off)
    #expect(try effective("control = everyone").control == .panes, "a word it does not know opens nothing")
}

@Test func withNothingChosenItIsTheShippedThemesNight() throws {
    let standard = try effective(system: .light)
    #expect(standard.themePath == themes.appendingPathComponent("scry.css").path)
    #expect(standard.appearance == .dark)
    #expect(try effective("appearance = system", system: .light).appearance == .light)
    #expect(try effective("appearance = system", system: .dark).appearance == .dark)
}

@Test func aThemesHalfByNameWinsOverTheAppearanceSetting() throws {
    let day = try effective("theme = fantasy-day\nappearance = dark")
    #expect(day.themePath == themes.appendingPathComponent("fantasy.css").path)
    #expect(day.appearance == .light)
    #expect(try effective("theme = fantasy-day", flags: ["--appearance", "dark"]).appearance == .dark)
}

@Test func aThemeThatNamesNothingIsReported() throws {
    let missing = try effective("theme = no-such-theme")
    #expect(missing.themePath == nil)
    #expect(missing.problems == ["no theme named 'no-such-theme'"])
}

@Test func theCommandTheAppIsLaunchedWithIsTheFirstPanesAlone() throws {
    // Given to every pane, an agent that opens panes would start itself
    // again in each.
    let launched = try effective(flags: ["--", "claude", "--continue"])
    #expect(launched.launchConfiguration?.arguments == ["claude", "--continue"])
    #expect(launched.command.isEmpty)
    #expect(launched.configuration.arguments.contains("claude") == false)

    let configured = try effective("command = htop")
    #expect(configured.configuration.arguments == ["/bin/sh", "-c", "htop"])
    #expect(configured.launchConfiguration == nil)
}
