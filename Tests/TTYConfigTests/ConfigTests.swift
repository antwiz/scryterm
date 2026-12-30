import Foundation
import TTYTheme
import Testing

@testable import TTYConfig

private let sample = """
    # My terminal
    theme = fantasy

    font-size = 15
    # a comment between
    font-size = 16
    """

@Test func theLastValueGivenCounts() {
    let file = ConfigFile(parsing: sample)
    #expect(file.value("font-size") == "16")
    #expect(Settings(file).fontSize == 16)
    #expect(Settings(file).theme == "fantasy")
}

@Test func writingBackKeepsCommentsAndOrder() {
    var file = ConfigFile(parsing: sample)
    file.set("font-size", "18")
    #expect(
        file.text == """
            # My terminal
            theme = fantasy

            # a comment between
            font-size = 18

            """, "edited where it counted, the overridden line dropped")
    file.set("command", "htop")
    #expect(file.text.hasSuffix("font-size = 18\ncommand = htop\n"), "a new key goes at the end")
    file.set("theme", nil)
    #expect(!file.text.contains("theme"), "unset removes it")
}

@Test func anUntouchedFileWritesBackUnchanged() {
    let text = "# keep me\n\ntheme = cyberpunk\n  # indented comment\n"
    var file = ConfigFile(parsing: text)
    Settings(file).write(into: &file)
    #expect(file.text == text)
}

@Test(arguments: [
    "font-size = nope\ntheme = scry\n",
    "font-size = 14\nfont-size = nope\n",
    "font-size=14\n  tab-font-size  =  12.50\nsprites = TRUE\n",
    "font-size = 12\nfont-size = 14\n",
    "font-size = 14\nfont-size =\n",
    "font-size = nope\r\ntheme = scry\r\n",
    "theme = \"scry\"\nappearance = dusk",
    "theme-rule = host prod-*\ntheme-rule = host  prod-*  ->  red\ntheme-rule = planet mars -> x\n",
    "companion-withhold = env\ncompanion-withhold =\ncompanion-withhold = psql\n",
    "", "\n", "# only a comment",
])
func savingWithNothingChangedLeavesEveryByte(text: String) {
    var file = ConfigFile(parsing: text)
    Settings(file).write(into: &file)
    #expect(file.text == text)
}

@Test func aLineThatCouldNotBeReadStaysUntilItsSettingIsChanged() {
    var file = ConfigFile(parsing: "# size\nfont-size = nope\ntheme = scry\n")
    var settings = Settings(file)
    settings.theme = "cozy"
    settings.write(into: &file)
    #expect(file.text == "# size\nfont-size = nope\ntheme = cozy\n", "another setting's save is not about it")

    settings.fontSize = 15
    settings.write(into: &file)
    #expect(file.text == "# size\nfont-size = 15\ntheme = cozy\n", "setting it replaces the line")
}

@Test func clearingASettingTakesTheLineThatCouldNotBeReadToo() {
    var file = ConfigFile(parsing: "font-size = 14\nfont-size = nope\ntheme = scry\n")
    var settings = Settings(file)
    settings.fontSize = nil
    settings.write(into: &file)
    #expect(file.text == "theme = scry\n")
}

@Test func aRuleThatCouldNotBeReadStaysWhileTheOthersChange() {
    let bad = "theme-rule = planet mars -> x"
    var file = ConfigFile(
        parsing: "theme-rule = host prod-* -> red\n\(bad)\ntheme-rule = command psql -> cozy\n")
    var settings = Settings(file)
    #expect(settings.themeRules.map(\.theme) == ["red", "cozy"])

    settings.themeRules[1] = ThemeRule(subject: .command, pattern: "psql", theme: "fantasy")
    settings.themeRules.append(ThemeRule(subject: .command, pattern: "top", theme: "scry"))
    settings.write(into: &file)
    #expect(
        file.text == """
            theme-rule = host prod-* -> red
            \(bad)
            theme-rule = command psql -> fantasy
            theme-rule = command top -> scry

            """)

    settings.themeRules.removeFirst(2)
    settings.write(into: &file)
    #expect(Settings(file).themeRules == settings.themeRules)
    settings.themeRules = []
    settings.write(into: &file)
    #expect(file.text == "\(bad)\n", "removing the rules that were read is not removing this one")

    settings.themeRules = [ThemeRule(subject: .host, pattern: "a", theme: "b")]
    settings.write(into: &file)
    #expect(file.text == "\(bad)\ntheme-rule = host a -> b\n")
}

@Test func anEditEndsTheLastLineItsFileDidNot() {
    var file = ConfigFile(parsing: "theme = scry")
    file.set("font-size", "14")
    #expect(file.text == "theme = scry\nfont-size = 14\n")
}

@Test func problemsAreReportedByLineAndTheRestStillApplies() {
    var diagnostics: [ConfigDiagnostic] = []
    let settings = Settings(
        ConfigFile(
            parsing: """
                font-size = huge
                colour = red
                theme cyberpunk
                minimum-contrast = 40
                window-width = 120
                """), diagnostics: &diagnostics)
    #expect(diagnostics.map(\.line) == [3, 1, 2, 4])
    #expect(diagnostics[1].message.contains("not a number"))
    #expect(settings.windowWidth == 120, "one bad line costs only itself")
    #expect(settings.fontSize == nil)
}

@Test func anEmptyValueResets() {
    let settings = Settings(
        ConfigFile(
            parsing: """
                font-family = Menlo
                font-family =
                """))
    #expect(settings.fontFamily == nil)
}

@Test func aRetiredKeyIsExplainedRatherThanCalledUnknown() {
    var diagnostics: [ConfigDiagnostic] = []
    _ = Settings(ConfigFile(parsing: "experimental = tabs\n"), diagnostics: &diagnostics)
    #expect(diagnostics.count == 1)
    #expect(diagnostics[0].message.contains("tabs are on for everyone"))
    #expect(!diagnostics[0].message.contains("unknown"))
}

@Test func everyKeyRoundTripsThroughSettings() {
    // A key that parses and then does nothing would be silently ignored;
    // writing a value and reading it back proves each one lands somewhere.
    for key in SettingsSchema.keys {
        let value: String =
            switch key.kind {
            case .text: "x"
            case .number(let range): String(Int(range.lowerBound + 1))
            case .integer(let range): String(range.lowerBound + 1)
            case .boolean: "true"
            case .keyword(let words): words.last!
            case .themeRule: "host prod-* -> red-alert"
            case .list: "x"
            }
        let settings = Settings(ConfigFile(parsing: "\(key.name) = \(value)"))
        #expect(settings.value(for: key.name) == value, "\(key.name) is read into Settings")
    }
}

@Test func theStatusSymbolKeysMakeOneChoiceInAnyOrder() {
    let lines = ["status-symbols = signs", "status-symbol-waiting = theme", "status-symbol-failed = weather"]
    for text in [lines, lines.reversed()].map({ $0.joined(separator: "\n") }) {
        let choice = Settings(ConfigFile(parsing: text)).symbolChoice
        #expect(choice.set == .signs)
        #expect(choice.picks == [.waiting: .theme, .failed: .weather])
    }
    #expect(Settings().symbolChoice == StatusSymbolChoice(.theme))
}

@Test func settingsBecomeOverridesUnderTheCommandLine() {
    var settings = Settings()
    settings.fontSize = 15
    settings.fontFamily = "Menlo"
    var flags = ThemeOverrides()
    flags.fontSize = 20
    let merged = flags.layered(over: settings.overrides)
    #expect(merged.fontSize == 20, "the command line wins")
    #expect(merged.fontFamily == "Menlo", "the config fills the rest")
}

@Test func themesAreFoundByNameAndListedWithTheirColours() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let mine = root.appendingPathComponent("mine")
    let shipped = root.appendingPathComponent("shipped")
    try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: shipped, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "@theme \"Mine\"; terminal { background: #102030; }".write(
        to: mine.appendingPathComponent("dusk.css"), atomically: true, encoding: .utf8)
    try "terminal { background: #ffffff; }".write(
        to: shipped.appendingPathComponent("dusk.css"), atomically: true, encoding: .utf8)
    try "terminal { background: #000000; }".write(
        to: shipped.appendingPathComponent("night.css"), atomically: true, encoding: .utf8)

    let catalog = ThemeCatalog(directories: [mine, shipped])
    let entries = catalog.entries()
    #expect(entries.map(\.name) == ["dusk", "night"], "a name in an earlier folder wins")
    #expect(entries[0].title == "Mine")
    #expect(entries[0].background == ThemeColor(hex: "#102030"))
    #expect(catalog.resolve("night") == shipped.appendingPathComponent("night.css").path)
    #expect(catalog.resolve("nope") == nil)
    #expect(catalog.settingValue(for: shipped.appendingPathComponent("night.css").path) == "night")
    #expect(
        catalog.settingValue(for: shipped.appendingPathComponent("dusk.css").path)
            == shipped.appendingPathComponent("dusk.css").path, "shadowed by name, so kept as a path")
}

@Test func aThemeWithADayAndANightIsListedWithBoth() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try "terminal { background: light-dark(#ffffff, #000000); }".write(
        to: folder.appendingPathComponent("both.css"), atomically: true, encoding: .utf8)
    try "terminal { background: #ffffff; }".write(
        to: folder.appendingPathComponent("one.css"), atomically: true, encoding: .utf8)

    let entries = ThemeCatalog(directories: [folder]).entries()
    #expect(entries.map(\.name) == ["both", "one"])
    #expect(entries[0].background == ThemeColor(hex: "#000000"))
    #expect(entries[0].day?.background == ThemeColor(hex: "#ffffff"))
    #expect(entries[1].day == nil, "one page, whichever it is")
}

@Test func aNameEndingInDayOrNightKeepsToThatHalf() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func write(_ name: String, _ css: String) throws -> String {
        let file = folder.appendingPathComponent("\(name).css")
        try css.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }
    let both = try write("both", "terminal { background: light-dark(#ffffff, #000000); }")
    let own = try write("own", "terminal { background: light-dark(#ffffff, #000000); }")
    let ownNight = try write("own-night", "terminal { background: #101010; }")
    _ = try write("one", "terminal { background: #ffffff; }")

    let catalog = ThemeCatalog(directories: [folder])
    #expect(catalog.choice("both") == ThemeChoice(path: both))
    #expect(catalog.choice("both-day") == ThemeChoice(path: both, appearance: .light))
    #expect(catalog.choice("both-night") == ThemeChoice(path: both, appearance: .dark))
    #expect(
        catalog.choice(folder.path + "/both-night.css") == ThemeChoice(path: both, appearance: .dark),
        "a config may hold the path of a file that is now a half")
    #expect(catalog.choice("own-night") == ThemeChoice(path: ownNight), "a real file wins")
    #expect(catalog.choice("own-day") == ThemeChoice(path: own, appearance: .light))
    #expect(catalog.choice("one-night") == nil, "a theme with one page has no night to keep to")
    #expect(catalog.choice("nope-day") == nil)
}

@Test func theAppearanceIsDarkUnlessTheFileSaysOtherwise() {
    func half(_ text: String, on system: ThemeAppearance) -> ThemeAppearance {
        Settings(ConfigFile(parsing: text)).appearanceChoice.half(system: system)
    }
    #expect(half("", on: .light) == .dark, "a light Mac does not make the terminal pale")
    #expect(half("", on: .dark) == .dark)
    #expect(half("appearance = system\n", on: .light) == .light, "following macOS is asked for")
    #expect(half("appearance = system\n", on: .dark) == .dark)
    #expect(half("appearance = light\n", on: .dark) == .light)
}

@Test func theOldNamesOfTheShippedHalvesStillWork() throws {
    let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")
    let catalog = ThemeCatalog(directories: [themes])
    for (name, half) in [
        ("scry-day", ThemeAppearance.light), ("cyberpunk-day", .light), ("cyberpunk-skull-day", .light),
        ("red-alert-day", .light), ("fantasy-night", .dark), ("fantasy-mimic-night", .dark), ("cozy-night", .dark),
    ] {
        #expect(catalog.choice(name)?.appearance == half, "\(name)")
    }
}

@Test func theWatcherReportsAnAtomicSaveButNotItsOwnWrite() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = root.appendingPathComponent("config")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "theme = a\n".write(to: file, atomically: false, encoding: .utf8)

    let seen = Locked<[ConfigContents]>([])
    let watcher = ConfigWatcher(file: file) { contents in seen.mutate { $0.append(contents) } }
    watcher.start(current: .text("theme = a\n"))
    try await Task.sleep(for: .milliseconds(100))

    watcher.noteWritten("theme = b\n")
    try "theme = b\n".write(to: file, atomically: true, encoding: .utf8)
    try await Task.sleep(for: .milliseconds(300))
    #expect(seen.value.isEmpty, "the app's own save is not an edit")

    try "theme = c\n".write(to: file, atomically: true, encoding: .utf8)  // rename over
    for _ in 0..<40 where seen.value.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    #expect(seen.value == [.text("theme = c\n")])
    watcher.stop()
}

private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@Test func theAppFindsTheThemesInsideItself() throws {
    // Also inside a checkout, whose own themes must not win: the app should
    // show what it shipped with, wherever it is.
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let contents = root.appendingPathComponent("build/Scry.app/Contents")
    let bundled = contents.appendingPathComponent("Resources/themes")
    let checkout = root.appendingPathComponent("themes")
    try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)

    let catalog = ThemeCatalog.standard(
        configDirectory: root.appendingPathComponent("config"),
        executable: contents.appendingPathComponent("MacOS/scry")
    )
    #expect(catalog.directories.last?.standardizedFileURL == bundled.standardizedFileURL)
}

@Test func aBareExecutableStillFindsItsCheckoutsThemes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let checkout = root.appendingPathComponent("themes")
    try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)

    let catalog = ThemeCatalog.standard(
        configDirectory: root.appendingPathComponent("config"),
        executable: root.appendingPathComponent(".build/debug/scry")
    )
    #expect(catalog.directories.last?.standardizedFileURL == checkout.standardizedFileURL)
}

@Test func theShellIntegrationShipsBesideTheThemes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let resources = root.appendingPathComponent("Scry.app/Contents/Resources")
    try FileManager.default.createDirectory(
        at: resources.appendingPathComponent("shell-integration"), withIntermediateDirectories: true
    )
    let found = ShippedResources.directory(
        "shell-integration", executable: root.appendingPathComponent("Scry.app/Contents/MacOS/scry")
    )
    #expect(found?.standardizedFileURL == resources.appendingPathComponent("shell-integration").standardizedFileURL)
    #expect(ShippedResources.directory("nothing-by-this-name", executable: root.appendingPathComponent("x")) == nil)
}

@Test func listsAreReadInOrderAndWrittenBackLineByLine() {
    var file = ConfigFile(
        parsing: """
            companion-withhold = terraform output
            font-size = 13
            companion-withhold = -env
            """)
    var settings = Settings(file)
    #expect(settings.companionWithhold == ["terraform output", "-env"])
    settings.companionWithhold.append("vault kv get")
    settings.companionSecretFiles = ["*.tfvars"]
    settings.write(into: &file)
    #expect(Settings(file).companionWithhold == ["terraform output", "-env", "vault kv get"])
    #expect(Settings(file).companionSecretFiles == ["*.tfvars"])
    #expect(file.text.contains("font-size = 13\ncompanion-withhold = -env\ncompanion-withhold = vault kv get\n"))
}

@Test func themeRulesAreReadInOrderAndWrittenBackLineByLine() {
    let text = """
        # production in red
        theme-rule = host prod-* -> red-alert
        font-size = 14
        theme-rule = directory ~/work -> fantasy

        """
    var file = ConfigFile(parsing: text)
    var settings = Settings(file)
    #expect(settings.themeRules.map(\.theme) == ["red-alert", "fantasy"])
    settings.write(into: &file)
    #expect(file.text == text, "unchanged rules leave their lines alone")

    settings.themeRules.append(ThemeRule(subject: .command, pattern: "psql", theme: "cozy"))
    settings.write(into: &file)
    #expect(
        file.text.hasSuffix("theme-rule = directory ~/work -> fantasy\ntheme-rule = command psql -> cozy\n"),
        "a new rule goes after the last")
    settings.themeRules.removeFirst()
    settings.write(into: &file)
    #expect(Settings(file).themeRules.map(\.theme) == ["fantasy", "cozy"])
    #expect(file.text.contains("# production in red"))
}

@Test func aMalformedRuleIsReportedOnItsLine() {
    var diagnostics: [ConfigDiagnostic] = []
    let settings = Settings(
        ConfigFile(parsing: "theme-rule = host prod-*\ntheme-rule = planet mars -> x\n"),
        diagnostics: &diagnostics)
    #expect(settings.themeRules.isEmpty)
    #expect(diagnostics.map(\.line) == [1, 2])
    #expect(diagnostics[1].message.contains("unknown subject 'planet'"))
}

@Test func aRuleMatchesItsSubjectByGlob() {
    func rule(_ text: String) -> ThemeRule { try! ThemeRule.parse(text).get() }
    let host = rule("host prod-* -> red")
    #expect(host.matches(.init(host: "PROD-db-1")), "host names ignore case")
    #expect(!host.matches(.init(host: "staging-1")))
    #expect(!host.matches(.init(directory: "/prod-x")), "a host rule reads only the host")

    let directory = rule("directory ~/work/payments/ -> red")
    #expect(directory.matches(.init(directory: "/Users/me/work/payments"), home: "/Users/me"))
    #expect(
        directory.matches(.init(directory: "/Users/me/work/payments/api/src"), home: "/Users/me"),
        "and everything inside it")
    #expect(!directory.matches(.init(directory: "/Users/me/work/payments-old"), home: "/Users/me"))

    #expect(rule("command ps* -> x").matches(.init(command: "psql")))
    let rules = [rule("host prod-* -> red"), rule("command * -> blue")]
    #expect(ThemeRule.theme(for: .init(host: "prod-1", command: "ssh"), in: rules) == "red", "the first match wins")
    #expect(ThemeRule.theme(for: .init(), in: rules) == nil)
}

@Test func aConfigFolderFromBeforeTheRenameIsUsedUntilANewOneExists() throws {
    let parent = FileManager.default.temporaryDirectory
        .appendingPathComponent("scry-rename-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: parent) }
    let environment = ["XDG_CONFIG_HOME": parent.path]

    #expect(ConfigLocation.directory(environment: environment).lastPathComponent == "scry")

    try FileManager.default.createDirectory(
        at: parent.appendingPathComponent("spritty"), withIntermediateDirectories: true)
    #expect(ConfigLocation.directory(environment: environment).lastPathComponent == "spritty")

    try FileManager.default.createDirectory(
        at: parent.appendingPathComponent("scry"), withIntermediateDirectories: true)
    #expect(ConfigLocation.directory(environment: environment).lastPathComponent == "scry")
}

@Test func aConfigFileWithWindowsLineEndingsIsReadAndKeepsThem() {
    let text = "# mine\r\ntheme=scry\r\n\r\nfont-size = 14\r\nnonsense\r\n"
    var file = ConfigFile(parsing: text)
    #expect(file.entries.map(\.key) == ["theme", "font-size"])
    #expect(file.entries.map(\.value) == ["scry", "14"])
    #expect(file.entries.map(\.line) == [2, 4])
    #expect(file.malformedLines.map(\.text) == ["nonsense"])
    #expect(file.text == text, "written back as it was")
    file.set("font-size", "15")
    file.set("appearance", "light")
    #expect(
        file.text
            == "# mine\r\ntheme=scry\r\n\r\nfont-size = 15\r\nnonsense\r\nappearance = light\r\n")
}

@Test func theWatcherReportsAnEditInPlace() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = root.appendingPathComponent("config")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "a = 1\n".write(to: file, atomically: true, encoding: .utf8)
    let seen = Locked<[ConfigContents]>([])
    let watcher = ConfigWatcher(file: file) { contents in seen.mutate { $0.append(contents) } }
    watcher.start(current: .text("a = 1\n"))
    defer { watcher.stop() }
    try await Task.sleep(for: .milliseconds(100))

    func append(_ line: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
        try handle.close()
    }
    func waitFor(_ count: Int) async throws {
        for _ in 0..<40 where seen.value.count < count { try await Task.sleep(for: .milliseconds(50)) }
    }
    try append("b = 2\n")
    try await waitFor(1)
    #expect(seen.value.last == .text("a = 1\nb = 2\n"))
    // Replaced by a rename, then the new file edited in place.
    try "c = 3\n".write(to: file, atomically: true, encoding: .utf8)
    try await waitFor(2)
    try append("d = 4\n")
    try await waitFor(3)
    #expect(seen.value.last == .text("c = 3\nd = 4\n"))
}

@Test func aFileThatCannotBeReadIsNeitherMissingNorEmpty() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("config")
    #expect(ConfigContents.read(file) == .missing)

    try Data().write(to: file)
    #expect(ConfigContents.read(file) == .text(""))
    try Data("# café\n".utf8).write(to: file)
    #expect(ConfigContents.read(file) == .text("# café\n"))

    func problem(_ url: URL) throws -> ConfigDiagnostic {
        guard case .unreadable(let problem) = ConfigContents.read(url) else {
            throw CocoaError(.fileReadUnknown)
        }
        return problem
    }
    try (Data("theme = scry\n# caf".utf8) + [0xE9, 0x0A]).write(to: file)
    #expect(try problem(file).description.hasPrefix("line 2: not UTF-8 text."))

    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
    #expect(try problem(file).line == nil)
    #expect(try !problem(file).description.hasPrefix("line"))
    #expect(try problem(root).line == nil, "a folder in its place")
}
