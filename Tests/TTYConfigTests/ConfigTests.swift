import Foundation
import Testing
import TTYTheme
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
    #expect(file.text == """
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

@Test func problemsAreReportedByLineAndTheRestStillApplies() {
    var diagnostics: [ConfigDiagnostic] = []
    let settings = Settings(ConfigFile(parsing: """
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
    let settings = Settings(ConfigFile(parsing: """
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
        let value: String = switch key.kind {
        case .text: "x"
        case .number(let range): String(Int(range.lowerBound + 1))
        case .integer(let range): String(range.lowerBound + 1)
        case .boolean: "true"
        case .keyword(let words): words.last!
        }
        let settings = Settings(ConfigFile(parsing: "\(key.name) = \(value)"))
        #expect(settings.value(for: key.name) == value, "\(key.name) is read into Settings")
    }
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
    let mine = root.appendingPathComponent("mine"), shipped = root.appendingPathComponent("shipped")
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
    #expect(catalog.settingValue(for: shipped.appendingPathComponent("dusk.css").path)
        == shipped.appendingPathComponent("dusk.css").path, "shadowed by name, so kept as a path")
}

@Test func theWatcherReportsAnAtomicSaveButNotItsOwnWrite() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = root.appendingPathComponent("config")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try "theme = a\n".write(to: file, atomically: false, encoding: .utf8)

    let seen = Locked<[String]>([])
    let watcher = ConfigWatcher(file: file) { text in seen.mutate { $0.append(text) } }
    watcher.start(current: "theme = a\n")
    try await Task.sleep(for: .milliseconds(100))

    watcher.noteWritten("theme = b\n")
    try "theme = b\n".write(to: file, atomically: true, encoding: .utf8)
    try await Task.sleep(for: .milliseconds(300))
    #expect(seen.value.isEmpty, "the app's own save is not an edit")

    try "theme = c\n".write(to: file, atomically: true, encoding: .utf8)   // rename over
    for _ in 0..<40 where seen.value.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    #expect(seen.value == ["theme = c\n"])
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
    let contents = root.appendingPathComponent("build/ttyerminal.app/Contents")
    let bundled = contents.appendingPathComponent("Resources/themes")
    let checkout = root.appendingPathComponent("themes")
    try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)

    let catalog = ThemeCatalog.standard(
        configDirectory: root.appendingPathComponent("config"),
        executable: contents.appendingPathComponent("MacOS/ttyterm")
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
        executable: root.appendingPathComponent(".build/debug/ttyterm")
    )
    #expect(catalog.directories.last?.standardizedFileURL == checkout.standardizedFileURL)
}

@Test func theShellIntegrationShipsBesideTheThemes() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let resources = root.appendingPathComponent("ttyerminal.app/Contents/Resources")
    try FileManager.default.createDirectory(
        at: resources.appendingPathComponent("shell-integration"), withIntermediateDirectories: true
    )
    let found = ShippedResources.directory(
        "shell-integration", executable: root.appendingPathComponent("ttyerminal.app/Contents/MacOS/ttyterm")
    )
    #expect(found?.standardizedFileURL == resources.appendingPathComponent("shell-integration").standardizedFileURL)
    #expect(ShippedResources.directory("nothing-by-this-name", executable: root.appendingPathComponent("x")) == nil)
}
