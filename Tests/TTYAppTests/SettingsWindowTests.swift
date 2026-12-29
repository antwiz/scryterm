import AppKit
import Carbon.HIToolbox
import TTYConfig
import TTYTheme
import Testing

@testable import TTYApp

private let themes = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("themes")

/// Settings on a temporary file, beside the shipped themes.
@MainActor
private func withSettings(_ text: String = "", _ body: (SettingsModel) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("config")
    try text.write(to: file, atomically: true, encoding: .utf8)
    try body(SettingsModel(file: file, contents: .text(text), catalog: ThemeCatalog(directories: [themes])))
}

@MainActor
private func saved(_ model: SettingsModel) throws -> String {
    model.saveNow()
    return try String(contentsOf: model.file, encoding: .utf8)
}

private func key(_ code: Int, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code)))
}

// MARK: - The panes

@MainActor
@Test func theWindowIsTitledWithThePaneItShows() throws {
    try withSettings { model in
        let controller = SettingsWindowController(model: model)
        let window = try #require(controller.window)
        for pane in SettingsPane.allCases {
            controller.select(pane: pane.rawValue)
            window.layoutIfNeeded()
            #expect(window.title == pane.title)
        }
        controller.select(pane: 99)
        #expect(window.title == "Config File", "a pane past the last is the last")
    }
}

@MainActor
@Test func theSettingsTheWindowGainedWriteTheirKeysAndNothingAtTheirDefaults() throws {
    try withSettings { model in
        let recaps = model.onByDefault(\.recaps)
        let folder = model.offByDefault(\.tabFolder)
        let switches = [
            model.onUnless("off", \.ci), model.onUnless("off", \.ports), model.onUnless("off", \.containers),
        ]
        let files = model.keyword(\.fileLinks, default: "editor")
        let control = model.keyword(\.control, default: "panes")
        let scrollback = model.integer(\.scrollbackLimitBytes, default: 50_000_000)
        #expect(recaps.wrappedValue && !folder.wrappedValue && switches.allSatisfy(\.wrappedValue))

        recaps.wrappedValue = false
        folder.wrappedValue = true
        for item in switches { item.wrappedValue = false }
        files.wrappedValue = "system"
        control.wrappedValue = "off"
        scrollback.wrappedValue = 200_000_000
        let lines = Set(try saved(model).split(separator: "\n").map(String.init))
        #expect(
            lines == [
                "recaps = false", "tab-folder = true", "ci = off", "ports = off", "containers = off",
                "file-links = system", "control = off", "scrollback-limit-bytes = 200000000",
            ])
        #expect(model.diagnostics.isEmpty)

        recaps.wrappedValue = true
        folder.wrappedValue = false
        for item in switches { item.wrappedValue = true }
        files.wrappedValue = "editor"
        control.wrappedValue = "panes"
        scrollback.wrappedValue = 50_000_000
        #expect(try saved(model) == "", "a file at the defaults says nothing")
    }
}

// MARK: - What the theme decides

@MainActor
@Test func theWindowShowsTheThemesOwnValuesUnderTheUsers() throws {
    try withSettings("font-size = 31\n") { model in
        let path = try #require(model.catalog.resolve("scry"))
        let own = ResolvedTheme(try Cascade.load(contentsOf: path)).fontSize
        #expect(own != 31)

        model.themeLoaded(path: path, appearance: .dark, adapts: true)
        #expect(model.themeDefaults == nil, "not loaded a second time for a window nobody opened")
        model.isShown = true
        #expect(model.themeDefaults?.fontSize == own)

        let other = try #require(model.catalog.resolve("fantasy"))
        model.themeLoaded(path: other, appearance: .dark, adapts: true)
        #expect(model.themeDefaults?.background == ResolvedTheme(try Cascade.load(contentsOf: other)).background)
    }
}

@MainActor
@Test func theGalleryMarksTheThemeInUseWhetherOrNotTheFileNamesOne() throws {
    try withSettings { model in
        #expect(model.themeInUse == model.catalog.resolve("scry"), "with none named, the default is on screen")
        #expect(model.galleryThemes.first?.name == "scry")
        #expect(model.galleryThemes.count == model.themes.count)
        let names = model.galleryThemes.map(\.name)
        let base = try #require(names.firstIndex(of: "cyberpunk"))
        #expect(names.firstIndex(of: "cyberpunk-skull") == base + 1, "a variant follows its theme")

        model.choose(themeAt: model.catalog.resolve("fantasy"))
        #expect(model.themeInUse == model.catalog.resolve("fantasy"))
    }
}

// MARK: - The shortcut

@MainActor
@Test func aPressedKeyIsWrittenAsTheFileWritesIt() throws {
    let grave = try #require(HotKey(try key(kVK_ANSI_Grave, .control)))
    #expect(grave.text == "ctrl+grave")
    #expect(grave.symbols == "⌃`")
    let all = try #require(HotKey(try key(kVK_ANSI_T, [.command, .shift, .option, .control])))
    #expect(all.text == "ctrl+alt+shift+cmd+t")
    #expect(all.symbols == "⌃⌥⇧⌘T")
    #expect(HotKey(all.text) == all)
    #expect(HotKey(try key(kVK_F5, []))?.text == "f5")
    #expect(HotKey("alt+space")?.symbols == "⌥Space")

    #expect(HotKey(try key(kVK_ANSI_T, [])) == nil)
    #expect(HotKey(try key(kVK_ANSI_T, .shift)) == nil, "a capital T is typing")
    #expect(HotKey(try key(kVK_UpArrow, .control)) == nil, "the file has no name for it")
}

@MainActor
@Test func everyKeyThatCanBePressedReadsBackAsItself() throws {
    var named = 0
    for code in 0..<128 {
        guard let pressed = HotKey(try key(code, .control)) else { continue }
        named += 1
        #expect(HotKey(pressed.text) == pressed, "\(pressed.text)")
        #expect(pressed.symbols.count > 1, "\(pressed.text) shows as more than its modifier")
    }
    #expect(named > 50)
}

@MainActor
@Test func recordingTakesTheNextUsableKeyAndLetsGoOfTheOldOneMeanwhile() throws {
    _ = NSApplication.shared
    try withSettings("quick-terminal-hotkey = ctrl+grave\n") { model in
        var told: [Bool] = []
        model.onRecordingShortcut = { told.append($0) }
        let recorder = ShortcutRecorder()

        recorder.start(model: model)
        #expect(told == [true])
        NSApp.sendEvent(try key(kVK_ANSI_T, []))
        #expect(recorder.isRecording, "a bare letter is not taken, and it goes on listening")
        NSApp.sendEvent(try key(kVK_Space, .option))
        #expect(!recorder.isRecording)
        #expect(told == [true, false])
        #expect(try saved(model) == "quick-terminal-hotkey = alt+space\n")

        recorder.start(model: model)
        NSApp.sendEvent(try key(kVK_Escape, []))
        #expect(!recorder.isRecording)
        #expect(model.settings.quickTerminalHotKey == "alt+space", "Escape changes nothing")
    }
}
