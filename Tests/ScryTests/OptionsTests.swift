import TTYApp
import TTYTheme
import Testing

@testable import scry

@Test func everythingAfterTheOptionsIsTheCommand() throws {
    #expect(try parseOptions([]).command.isEmpty)
    #expect(try parseOptions(["vim", "--clean"]).command == ["vim", "--clean"], "its flags are its own")
    #expect(try parseOptions(["--rows", "30", "--", "--odd", "name"]).command == ["--odd", "name"])
}

@Test func aFlagThatSetsASettingPinsIt() throws {
    // The settings window greys out what a flag holds, so a flag that sets
    // a value without pinning its key leaves a control that does nothing.
    let options = try parseOptions([
        "--columns", "100", "--rows", "30", "--theme", "fantasy", "--appearance", "light", "--no-watch",
        "--font", "Menlo", "--size", "15",
    ])
    #expect(options.columns == 100)
    #expect(options.rows == 30)
    #expect(options.theme == "fantasy")
    #expect(options.appearance == .light)
    #expect(options.watchTheme == false)
    #expect(options.overrides.fontFamily == "Menlo")
    #expect(options.overrides.fontSize == 15)
    #expect(
        options.pinned == [
            "window-width", "window-height", "theme", "appearance", "theme-watch", "font-family", "font-size",
        ])
}

@Test func splitsAreRightOrDownAndACompanionIsItsOwnFlag() throws {
    #expect(try parseOptions(["--split", "right,down"]).splits == ["right", "down"])
    #expect(try parseOptions(["--companion"]).firstPaneIsCompanion)
    #expect(try !parseOptions(["--split", "right"]).firstPaneIsCompanion)
    let error = #expect(throws: UsageError.self) { try parseOptions(["--split", "companion"]) }
    #expect(error?.message.contains("--companion makes a companion") == true)
}

@Test(arguments: [
    (["--nonsense"], "unknown option --nonsense"),
    (["--theme"], "missing value for --theme"),
    (["--rows", "many"], "--rows expects a number, not 'many'"),
    (["--appearance", "dusk"], "--appearance expects light or dark"),
    (["--capture-speech", "roof"], "--capture-speech expects tab, pane or window"),
])
func aMistakeSaysWhatItIs(_ arguments: [String], _ message: String) {
    #expect(throws: UsageError(message: message)) { try parseOptions(arguments) }
}
