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
    /// Every terminal window, oldest first.
    private(set) var windows: [TerminalWindow] = []
    private var themeWatcher: ThemeWatcher?
    private var factory: PaneFactory?
    /// The theme as last loaded, before the zoom, so zooming does not read the
    /// file again.
    private var loadedTheme: ResolvedTheme?
    private var zoom = FontZoom()

    let catalog = ThemeCatalog.standard()
    let configFile: URL
    private(set) var settings: SettingsModel
    private var settingsWindow: SettingsWindowController?
    private var configWatcher: ConfigWatcher?
    private var effective: Effective
    /// One for the app: a notice's click can lead to any window.
    private let notifier = DesktopNotifier.system()

    init(options: Options) {
        self.options = options
        configFile = options.config.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? ConfigLocation.file()
        let text = try? String(contentsOf: configFile, encoding: .utf8)
        settings = SettingsModel(file: configFile, text: text, catalog: catalog, pinned: options.pinned)
        for diagnostic in settings.diagnostics {
            FileHandle.standardError.write(Data("config: \(configFile.path): \(diagnostic)\n".utf8))
        }
        effective = Effective(options: options, settings: settings.settings, catalog: catalog)
        super.init()

        notifier?.onReveal = { [weak self] pane in
            NSApp.activate(ignoringOtherApps: true)
            _ = self?.windows.first { $0.reveal(pane) }
        }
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

    /// The window menu commands act on: the key window, or failing that the
    /// main one -- the settings window can be key while a terminal is main.
    var activeWindow: TerminalWindow? {
        windows.first { $0.window.isKeyWindow } ?? windows.first { $0.window.isMainWindow } ?? windows.last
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
            loadedTheme = loaded.theme

            factory = try PaneFactory(
                configuration: effective.configuration,
                columns: effective.columns,
                rows: effective.rows,
                theme: zoom.applied(to: loaded.theme)
            )
            let window = try openWindow()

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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard effective.confirmsClose else { return .terminateNow }
        let running = windows.flatMap(\.runningPrograms)
        return CloseConfirmation.askNow(closing: .app, programs: running) ? .terminateNow : .terminateCancel
    }

    // MARK: - Windows

    @objc func newWindow(_ sender: Any?) {
        do {
            try openWindow()
        } catch {
            NSLog("could not open a window: \(error)")
        }
    }

    @objc func closeWindow(_ sender: Any?) {
        activeWindow?.window.performClose(sender)
    }

    /// A new window from the current theme and settings. It opens where the
    /// last one would cascade to, so it does not land exactly on top of it.
    @discardableResult
    private func openWindow() throws -> TerminalWindow {
        guard let factory else { throw StartupError.notLaunched }
        let theme = factory.theme
        let window = try TerminalWindow(
            title: theme.name,
            session: try factory.makeSession(),
            glyphs: factory.glyphs,
            options: ThemeBridge.rendererOptions(for: theme),
            makePane: { try factory.makePane() }
        )
        // Renderer options were built from the theme above, but the chrome --
        // tab bar, dividers, focus ring -- only learns it here.
        window.apply(theme)
        configure(window)
        // What a drag leaves goes into the config file, and comes back the way
        // a hand edit would.
        window.host.onTabBarResized = { [weak self] isWidth, size in
            guard let self else { return }
            if isWidth {
                self.settings.settings.tabBarWidth = size
            } else {
                self.settings.settings.tabBarHeight = size
            }
            self.settings.saveNow()
        }
        window.onClose = { [weak self, weak window] in
            guard let self else { return }
            self.windows.removeAll { $0 === window }
            // Explicitly rather than on the last window closing: the settings
            // window being open would otherwise keep a terminal with no
            // terminals running.
            if self.windows.isEmpty { NSApp.terminate(nil) }
        }
        if let previous = activeWindow {
            let corner = NSPoint(x: previous.window.frame.minX, y: previous.window.frame.maxY)
            window.window.setFrameTopLeftPoint(window.window.cascadeTopLeft(from: corner))
        }
        windows.append(window)
        window.show()
        return window
    }

    /// What the settings say about a window, applied when it opens and again
    /// whenever they change.
    private func configure(_ window: TerminalWindow) {
        window.host.tabBarWidth = effective.tabBarWidth
        window.host.tabBarHeight = effective.tabBarHeight
        window.confirmsClose = effective.confirmsClose
        window.notifier = notifier
        notifier?.isEnabled = effective.desktopNotifications
    }

    enum StartupError: Error { case notLaunched }

    // MARK: - Command palette

    @objc func toggleCommandPalette(_ sender: Any?) {
        guard let window = activeWindow, let menu = NSApp.mainMenu else { return }
        // Listed before it opens, while the pane still has focus: that is
        // what decides which commands can run.
        let commands = window.host.palette == nil ? PaletteCatalog.commands(menu: menu, settings: settings) : []
        window.host.togglePalette(commands)
    }

    // MARK: - Font size

    @objc func makeTextBigger(_ sender: Any?) {
        guard let loadedTheme else { return }
        zoom.bigger(than: loadedTheme)
        present(loadedTheme)
    }

    @objc func makeTextSmaller(_ sender: Any?) {
        guard let loadedTheme else { return }
        zoom.smaller(than: loadedTheme)
        present(loadedTheme)
    }

    @objc func makeTextStandardSize(_ sender: Any?) {
        guard let loadedTheme else { return }
        zoom.reset()
        present(loadedTheme)
    }

    /// Hands a loaded theme, at the current zoom, to new panes and every window.
    private func present(_ theme: ResolvedTheme) {
        loadedTheme = theme
        let zoomed = zoom.applied(to: theme)
        factory?.update(zoomed)
        for window in windows { window.apply(zoomed) }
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
    /// theme reload rebuilds glyphs, which a toggled setting should not.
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
        for window in windows { configure(window) }
        factory?.configuration = effective.configuration
        factory?.columns = effective.columns
        factory?.rows = effective.rows
    }

    private func reloadTheme() {
        do {
            let loaded = try ThemeLoading.load(path: effective.themePath, overrides: effective.overrides)
            report(loaded.diagnostics)
            settings.themeProblems = effective.problems + loaded.diagnostics.prefix(5).map(\.description)
            present(loaded.theme)
        } catch {
            settings.themeProblems = effective.problems + ["could not load the theme: \(error)"]
        }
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
                if let query = self.options.capturePalette {
                    self.toggleCommandPalette(nil)
                    window.host.palette?.type(query)
                    try? await Task.sleep(for: .milliseconds(200))
                }
                if let needle = self.options.captureFind {
                    window.view.showFind(nil)
                    window.view.find(needle)
                    window.view.findNext(nil)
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
                    (NSApp.delegate as? AppDelegate)?.present(theme)
                }
            case .failure(let error):
                FileHandle.standardError.write(Data("theme not reloaded: \(error)\n".utf8))
            }
        }
        watcher.start()
        themeWatcher = watcher
    }

}
