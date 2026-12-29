import AppKit
import Foundation
import TTYApp
import TTYConfig
import Testing

@testable import scry

/// A comment with an accent, saved as Latin-1: one byte that is not UTF-8.
private let latin1 = Data("# caf".utf8) + [0xE9] + Data("\ntheme = fantasy\nfont-size = 15\n".utf8)

/// The app without its launch, on a config file of its own.
@MainActor
private final class App {
    let delegate: AppDelegate
    let file: URL

    init(_ config: Data) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scry-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("config")
        try config.write(to: file)
        delegate = AppDelegate(options: try parseOptions(["--config", file.path]))
    }

    var bytes: Data { get throws { try Data(contentsOf: file) } }

    /// Closes the settings window, which saves.
    func closeSettings() throws {
        try #require(SettingsWindowController(model: delegate.settings).window).close()
    }

    func close() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

@MainActor
@Test func aFileUnreadableAtLaunchSurvivesClosingSettings() throws {
    let app = try App(latin1)
    defer { app.close() }
    #expect(app.delegate.settings.settings == Settings(), "nothing in it is applied")
    #expect(app.delegate.settings.diagnostics.map(\.line) == [1], "and Problems says why")
    try app.closeSettings()
    #expect(try app.bytes == latin1)
}

@MainActor
@Test func aFileUnreadableOnReloadSurvivesClosingSettings() throws {
    let app = try App(Data("theme = fantasy\n".utf8))
    defer { app.close() }
    try latin1.write(to: app.file)
    app.delegate.reloadConfig(nil)
    try app.closeSettings()
    #expect(try app.bytes == latin1)
}

@MainActor
@Test func theWatcherHearsAFileBecomeUnreadableAndReadableAgain() async throws {
    let app = try App(Data("recaps = false\n".utf8))
    defer { app.close() }
    let settings = app.delegate.settings
    func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<100 where !isDone() { try await Task.sleep(for: .milliseconds(50)) }
    }

    // The watcher arms itself on its own queue.
    try await Task.sleep(for: .milliseconds(100))

    // In place, then by a rename, as editors save.
    try latin1.write(to: app.file)
    try await wait { settings.fileProblem != nil }
    #expect(settings.diagnostics.map(\.line) == [1])
    #expect(!app.delegate.effective.recaps, "what was last read still applies")
    try app.closeSettings()
    #expect(try app.bytes == latin1)

    try Data("recaps = true\n".utf8).write(to: app.file, options: .atomic)
    try await wait { settings.fileProblem == nil }
    #expect(settings.diagnostics.isEmpty)
    #expect(app.delegate.effective.recaps)
}
