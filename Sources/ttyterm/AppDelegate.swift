import AppKit
import TTYApp
import TTYConfig
import TTYTheme

func report(_ diagnostics: [Diagnostic]) {
    for diagnostic in diagnostics {
        FileHandle.standardError.write(Data("theme: \(diagnostic)\n".utf8))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let options: Options
    var terminal: TerminalWindow?
    var themeWatcher: ThemeWatcher?
    var factory: PaneFactory?

    let catalog = ThemeCatalog.standard()
    let configFile: URL
    private(set) var settings: SettingsModel
    private var settingsWindow: SettingsWindowController?
    private var configWatcher: ConfigWatcher?
    private var effective: Effective

    /// The Tabs menu, in the menu bar only while the experiment is on.
    private let tabMenuItem: NSMenuItem

    init(options: Options, tabMenu: NSMenuItem) {
        self.options = options
        self.tabMenuItem = tabMenu
        configFile = options.config.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? ConfigLocation.file()
        let text = try? String(contentsOf: configFile, encoding: .utf8)
        settings = SettingsModel(file: configFile, text: text, catalog: catalog, pinned: options.pinned)
        for diagnostic in settings.diagnostics {
            FileHandle.standardError.write(Data("config: \(configFile.path): \(diagnostic)\n".utf8))
        }
        effective = Effective(options: options, settings: settings.settings, catalog: catalog)
        super.init()

        settings.themeProblems = effective.problems
        settings.onSave = { [weak self] saved, text in
            self?.configWatcher?.noteWritten(text)
            self?.apply(saved)
        }
        let watcher = ConfigWatcher(file: configFile) { text in
            Task { @MainActor in
                guard let delegate = NSApp.delegate as? AppDelegate else { return }
                delegate.settings.reload(from: text)
                delegate.apply(delegate.settings.settings)
            }
        }
        watcher.start(current: text)
        configWatcher = watcher
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            for problem in effective.problems {
                FileHandle.standardError.write(Data("config: \(problem)\n".utf8))
            }
            // One path, with or without a theme file: flags are a layer over
            // the defaults or over the theme, never a separate code path.
            let loaded = try ThemeLoading.load(path: effective.themePath, overrides: effective.overrides)
            report(loaded.diagnostics)
            let theme = loaded.theme

            let factory = try PaneFactory(
                configuration: effective.configuration,
                columns: effective.columns,
                rows: effective.rows,
                theme: theme
            )
            self.factory = factory

            let session = try factory.makeSession(onExit: { _ in
                // The first shell exiting before any split is the user closing
                // the terminal; once split, its pane closes instead.
                Task { @MainActor in
                    if (NSApp.delegate as? AppDelegate)?.terminal?.panes.paneCount ?? 0 <= 1 {
                        NSApp.terminate(nil)
                    }
                }
            })

            let window = try TerminalWindow(
                title: loaded.cascade.name ?? "ttyerminal",
                session: session,
                glyphs: factory.glyphs,
                options: ThemeBridge.rendererOptions(for: theme),
                makePane: { try factory.makePane() }
            )
            // Renderer options were built from the theme above, but the
            // chrome -- tab bar, dividers, focus ring -- only learns it here.
            window.apply(theme)
            window.onClose = { NSApp.terminate(nil) }
            window.host.tabBarWidth = effective.tabBarWidth
            window.host.tabBarHeight = effective.tabBarHeight
            // What a drag leaves goes into the config file, and comes back
            // the way a hand edit would.
            window.host.onTabBarResized = { [weak self] isWidth, size in
                guard let self else { return }
                if isWidth {
                    self.settings.settings.tabBarWidth = size
                } else {
                    self.settings.settings.tabBarHeight = size
                }
                self.settings.saveNow()
            }
            window.show()
            terminal = window
            applyExperiments()

            if let path = effective.themePath, effective.watchTheme {
                startWatching(path)
            }

            runCaptureHooks(window)
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            FileHandle.standardError.write(Data("could not start: \(error)\n".utf8))
            exit(1)
        }
    }

    // MARK: - Settings

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil { settingsWindow = SettingsWindowController(model: settings) }
        settingsWindow?.present()
    }

    @objc func openConfigFile(_ sender: Any?) {
        if !FileManager.default.fileExists(atPath: configFile.path) { settings.saveNow() }
        let probe = URL(fileURLWithPath: "/tmp/ttyerminal.txt")
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: probe) {
            NSWorkspace.shared.open([configFile], withApplicationAt: editor,
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc func reloadConfig(_ sender: Any?) {
        let text = (try? String(contentsOf: configFile, encoding: .utf8)) ?? ""
        settings.reload(from: text)
        apply(settings.settings)
    }

    /// Applies what the settings now say, changing only what moved: a
    /// theme reload rebuilds glyphs, which a toggled experiment should not.
    func apply(_ saved: Settings) {
        let previous = effective
        effective = Effective(options: options, settings: saved, catalog: catalog)
        settings.themeProblems = effective.problems

        if effective.themePath != previous.themePath || effective.overrides != previous.overrides {
            reloadTheme()
        }
        if effective.themePath != previous.themePath || effective.watchTheme != previous.watchTheme
            || effective.overrides != previous.overrides {
            themeWatcher?.stop()
            themeWatcher = nil
            if let path = effective.themePath, effective.watchTheme { startWatching(path) }
        }
        if effective.experiments != previous.experiments { applyExperiments() }
        terminal?.host.tabBarWidth = effective.tabBarWidth
        terminal?.host.tabBarHeight = effective.tabBarHeight
        factory?.configuration = effective.configuration
        factory?.columns = effective.columns
        factory?.rows = effective.rows
    }

    private func reloadTheme() {
        do {
            let loaded = try ThemeLoading.load(path: effective.themePath, overrides: effective.overrides)
            report(loaded.diagnostics)
            settings.themeProblems = effective.problems + loaded.diagnostics.prefix(5).map(\.description)
            factory?.update(loaded.theme)
            terminal?.apply(loaded.theme)
            terminal?.window.title = loaded.cascade.name ?? "ttyerminal"
        } catch {
            settings.themeProblems = effective.problems + ["could not load the theme: \(error)"]
        }
    }

    /// An experiment that is off leaves no menu and no shortcut behind.
    private func applyExperiments() {
        let tabs = effective.experiments.contains(.tabs)
        terminal?.host.tabsEnabled = tabs
        guard let menu = NSApp.mainMenu else { return }
        let present = menu.items.contains(tabMenuItem)
        if tabs, !present { menu.addItem(tabMenuItem) }
        if !tabs, present { menu.removeItem(tabMenuItem) }
    }

    // MARK: - Capture

    private func runCaptureHooks(_ window: TerminalWindow) {
        if !options.splits.isEmpty || options.extraTabs > 0 {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                for split in self.options.splits {
                    if split == "down" { window.splitDown() } else { window.splitRight() }
                    try? await Task.sleep(for: .milliseconds(400))
                }
                for _ in 0..<self.options.extraTabs {
                    window.newTab()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }

        if let path = options.captureSettings {
            Task { @MainActor in
                self.showSettings(nil)
                self.settingsWindow?.select(pane: self.options.captureSettingsPane)
                try? await Task.sleep(for: .seconds(1))
                do {
                    try self.settingsWindow?.capturePNG(to: path)
                    print("wrote \(path)")
                } catch {
                    FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
                }
                NSApp.terminate(nil)
            }
        }

        if let path = options.capture {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(self.options.captureAfter))
                if let anchor = self.options.captureSpeech {
                    print("said: \(window.host.speakForCapture(anchor) ?? "nothing")")
                }
                do {
                    try window.capturePNG(to: path)
                    print("wrote \(path)")
                } catch {
                    FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// Reapplies the theme whenever it, or anything it imports, is saved.
    ///
    /// A theme being edited is invalid a lot of the time. Keeping the last
    /// good version and printing the problem means a stray comma never blanks
    /// the terminal you are looking at.
    private func startWatching(_ path: String) {
        let watcher = ThemeWatcher(path: path, overrides: effective.overrides) { result in
            switch result {
            case .success(let cascade):
                report(ThemeVocabulary.validate(cascade))
                let theme = ResolvedTheme(cascade)
                Task { @MainActor in
                    guard let delegate = NSApp.delegate as? AppDelegate else { return }
                    delegate.factory?.update(theme)
                    delegate.terminal?.apply(theme)
                }
            case .failure(let error):
                FileHandle.standardError.write(Data("theme not reloaded: \(error)\n".utf8))
            }
        }
        watcher.start()
        themeWatcher = watcher
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
