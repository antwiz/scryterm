import AppKit
import TTYApp
import TTYAttention
import TTYConfig
import TTYControl
import TTYPty
import TTYTheme

func report(_ diagnostics: [Diagnostic]) {
    for diagnostic in diagnostics {
        FileHandle.standardError.write(Data("theme: \(diagnostic)\n".utf8))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let options: Options
    /// Every terminal window, oldest first. Only `adopt` and a window's
    /// closing change it, and a test, which never puts one on screen.
    var windows: [TerminalWindow] = []
    private var themeWatcher: ThemeWatcher?
    private(set) var factory: PaneFactory?
    /// The theme as last loaded, before the zoom, so zooming does not read the
    /// file again.
    private var loadedTheme: ResolvedTheme? {
        didSet {
            guard let page = loadedTheme?.page, page != oldValue?.page else { return }
            DockIcon.show(page)
        }
    }
    /// macOS switching between light and dark, for as long as the app runs.
    private var appearanceObservation: NSKeyValueObservation?
    private var zoom = FontZoom()

    let catalog = ThemeCatalog.standard()
    let configFile: URL
    private(set) var settings: SettingsModel
    private var settingsWindow: SettingsWindowController?
    private var configWatcher: ConfigWatcher?
    private(set) var effective: Effective
    /// Answers `scry-ctl`, while the `control` setting allows it.
    var controlServer: ControlServer?
    /// One for the app: a notice's click can lead to any window.
    private let notifier = DesktopNotifier.system()
    /// Scheduled jobs, one scheduler for every window. It runs only in the
    /// app's own session, never in a capture, a test or a `swift run` with
    /// a command: a job firing there would start an agent nobody asked for.
    /// And only while the `scheduled-jobs` setting is on.
    let scheduler = JobScheduler.standard(configDirectory: ConfigLocation.directory())

    init(options: Options) {
        self.options = options
        configFile =
            options.config.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? ConfigLocation.file()
        let contents = ConfigContents.read(configFile)
        settings = SettingsModel(file: configFile, contents: contents, catalog: catalog, pinned: options.pinned)
        effective = Effective(
            options: options, settings: settings.settings, catalog: catalog, system: Self.systemAppearance)
        super.init()
        reportConfigProblems()

        notifier?.onReveal = { [weak self] pane in
            NSApp.activate(ignoringOtherApps: true)
            guard let self else { return }
            if self.quickTerminal?.terminal.host.allPanes.contains(where: { $0.contains(pane) }) == true {
                self.quickTerminal?.show()
            }
            _ = self.allWindows.first { $0.reveal(pane) }
        }
        settings.themeProblems = effective.problems
        settings.onSave = { [weak self] saved, text in
            self?.configWatcher?.noteWritten(text)
            self?.apply(saved)
        }
        settings.onRecordingShortcut = { [weak self] isRecording in
            guard let self else { return }
            if isRecording {
                self.quickTerminalHotKey?.unregister()
                self.quickTerminalHotKey = nil
            } else {
                self.applyQuickTerminalHotKey(previous: self.effective.quickTerminalHotKey)
            }
        }
        let watcher = ConfigWatcher(file: configFile) { [weak self] contents in
            Task { @MainActor in self?.takeConfig(contents) }
        }
        watcher.start(current: contents)
        configWatcher = watcher
    }

    /// What macOS shows now. Asked of the app rather than a window, which can
    /// have an appearance of its own.
    private static var systemAppearance: ThemeAppearance {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    /// The window menu commands act on: the key window, or failing that the
    /// main one -- the settings window can be key while a terminal is main.
    var activeWindow: TerminalWindow? {
        allWindows.first { $0.window.isKeyWindow } ?? windows.first { $0.window.isMainWindow } ?? windows.last
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            for problem in effective.problems {
                FileHandle.standardError.write(Data("config: \(problem)\n".utf8))
            }
            // One path, with or without a theme file: flags are a layer over
            // the defaults or over the theme, never a separate code path.
            let loaded = try ThemeLoading.load(
                path: effective.themePath, overrides: effective.overrides, appearance: effective.appearance)
            report(loaded.diagnostics)
            loadedTheme = loaded.theme
            settings.themeLoaded(
                path: effective.themePath, appearance: effective.appearance, adapts: loaded.cascade.adapts)

            factory = try PaneFactory(
                configuration: effective.configuration,
                columns: effective.columns,
                rows: effective.rows,
                scrollbackLimit: effective.scrollbackLimit,
                theme: shown(loaded.theme)
            )
            factory?.opensFilesInEditor = effective.opensFilesInEditor
            factory?.showsRecaps = effective.recaps
            SecureInput.shared.isAllowed = effective.secureKeyboardEntry
            factory?.companionRules = effective.companionRules
            // Before the first pane, which is told where the socket is.
            startControl()
            applyScheduledJobs(launching: true)
            // Onboarding opens the first window itself, when it ends.
            let welcomes = options.captureWelcome != nil || isFirstRun
            let restored = effective.restoreSession && !welcomes ? restoreSession() : []
            let window =
                try welcomes
                ? nil
                : restored.first ?? openWindow(program: effective.launchConfiguration, history: setAsideNotice)
            startSaving()
            startUpdates()

            if let path = effective.themePath, effective.watchTheme {
                startWatching(path)
            }
            applyQuickTerminalHotKey(previous: nil)
            applyThemeRules()
            // The same path as a saved setting, which works out what moved.
            appearanceObservation = NSApp.observe(\.effectiveAppearance) { _, _ in
                Task { @MainActor in
                    guard let delegate = NSApp.delegate as? AppDelegate else { return }
                    delegate.apply(delegate.settings.settings)
                }
            }

            if let window { runCaptureHooks(window) } else { try startWelcome() }
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            FileHandle.standardError.write(Data("could not start: \(error)\n".utf8))
            exit(1)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        welcome?.close()
        scheduler.stop()
        saveTimer?.invalidate()
        saveSession(finished: true)
        controlServer?.stop()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard UnsavedEdits.resolve(allWindows.flatMap(\.unsavedEditors)) else { return .terminateCancel }
        guard effective.confirmsClose else { return .terminateNow }
        let running = allWindows.flatMap(\.runningPrograms)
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
        if let welcome, welcome.window.isKeyWindow { return welcome.window.performClose(sender) }
        activeWindow?.window.performClose(sender)
    }

    /// A new window from the current theme and settings, where the active
    /// window's focused pane is. It opens where the last one would cascade
    /// to, so it does not land exactly on top of it.
    @discardableResult
    private func openWindow(
        program: PtyProcess.Configuration? = nil, history: [UInt8]? = nil
    ) throws -> TerminalWindow {
        guard let factory else { throw StartupError.notLaunched }
        let first = try factory.makePane(
            directory: activeWindow?.view.currentDirectory, history: history, program: program)
        let window = TerminalWindow(
            title: factory.theme.name, tree: .leaf(first), focusing: 0,
            makePane: { try factory.makePane(directory: $0) }
        )
        if let previous = activeWindow {
            let corner = NSPoint(x: previous.window.frame.minX, y: previous.window.frame.maxY)
            window.window.setFrameTopLeftPoint(window.window.cascadeTopLeft(from: corner))
        }
        adopt(window)
        return window
    }

    /// The tab in front, in a window of its own, its programs undisturbed.
    @objc func moveTabToNewWindow(_ sender: Any?) {
        guard let factory, let previous = activeWindow, previous.kind == .standard, let tab = previous.releaseTab(),
            let window = TerminalWindow(
                title: factory.theme.name, tab: tab, size: previous.host.frame.size,
                makePane: { try factory.makePane(directory: $0) })
        else { return NSSound.beep() }
        let corner = NSPoint(x: previous.window.frame.minX, y: previous.window.frame.maxY)
        window.window.setFrameTopLeftPoint(window.window.cascadeTopLeft(from: corner))
        adopt(window)
    }

    /// Themes, configures and shows a window, and keeps it in the list.
    private func adopt(_ window: TerminalWindow) {
        prepare(window)
        window.onClose = { [weak self, weak window] in
            guard let self else { return }
            self.windows.removeAll { $0 === window }
            // Explicitly rather than on the last window closing: the settings
            // window being open would otherwise keep a terminal with no
            // terminals running.
            if self.windows.isEmpty { NSApp.terminate(nil) }
        }
        windows.append(window)
        window.show()
    }

    /// What every terminal window gets, the quick terminal's included.
    private func prepare(_ window: TerminalWindow) {
        guard let theme = factory?.theme else { return }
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
    }

    // MARK: - Onboarding

    private var welcome: OnboardingWindowController?

    /// Whether to open on onboarding instead of a terminal. Only in the
    /// app's own session, for the reasons only that keeps one: a capture, a
    /// test or a `swift run` with a command is not someone's first launch.
    private var isFirstRun: Bool {
        guard let sessions, savesSession else { return false }
        return FirstRun.standard().claim(
            hasConfig: FileManager.default.fileExists(atPath: configFile.path), hasSession: sessions.load() != nil)
    }

    @objc func showWelcome(_ sender: Any?) {
        do {
            try startWelcome()
        } catch {
            NSLog("could not open onboarding: \(error)")
        }
    }

    /// Opens onboarding, or brings it forward. Without it there would be no
    /// window at all on a first launch, so a failure to open it is thrown.
    private func startWelcome() throws {
        if let welcome { return welcome.window.makeKeyAndOrderFront(nil) }
        guard let factory else { throw StartupError.notLaunched }
        let controller = try OnboardingWindowController(
            settings: settings, theme: factory.theme, step: options.captureWelcomeStep,
            makePane: factory.makePreviewPane)
        controller.openTerminal = { [weak self] in
            // Opened from the menu, there is a terminal to go back to.
            guard let self, self.windows.isEmpty, self.options.captureWelcome == nil else { return nil }
            do {
                return try self.openWindow().window
            } catch {
                FileHandle.standardError.write(Data("could not start: \(error)\n".utf8))
                exit(1)
            }
        }
        controller.onClose = { [weak self] in self?.welcome = nil }
        welcome = controller
        controller.present()
        guard let path = options.captureWelcome else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(self.options.captureAfter))
            do {
                try controller.capturePNG(to: path)
                print("wrote \(path)")
            } catch {
                FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: - Quick terminal

    private var quickTerminal: QuickTerminal?
    private var quickTerminalHotKey: GlobalHotKey?

    /// Every terminal window, the quick terminal's last: what theme and
    /// settings changes reach, and what quitting asks about.
    var allWindows: [TerminalWindow] { windows + [quickTerminal?.terminal].compactMap { $0 } }

    @objc func toggleQuickTerminal(_ sender: Any?) {
        if quickTerminal == nil {
            guard let factory, let first = try? factory.makePane() else { return }
            let window = TerminalWindow(
                title: factory.theme.name, tree: .leaf(first), focusing: 0, kind: .quick,
                makePane: { try factory.makePane(directory: $0) }
            )
            prepare(window)
            // Closing its last pane ends it; the next toggle starts another.
            window.onClose = { [weak self] in self?.quickTerminal = nil }
            quickTerminal = QuickTerminal(terminal: window)
        }
        quickTerminal?.toggle()
    }

    /// Registers the configured hotkey, releasing the last one. A key
    /// another app holds is reported rather than silently not working.
    private func applyQuickTerminalHotKey(previous: String?) {
        guard effective.quickTerminalHotKey != previous || quickTerminalHotKey == nil else { return }
        quickTerminalHotKey?.unregister()
        quickTerminalHotKey = nil
        settings.hotKeyProblem = nil
        guard let text = effective.quickTerminalHotKey else { return }
        guard let key = HotKey(text) else {
            settings.hotKeyProblem = "Cannot read '\(text)'. A modifier and a key, like ctrl+grave."
            FileHandle.standardError.write(Data("config: quick-terminal-hotkey: \(settings.hotKeyProblem!)\n".utf8))
            return
        }
        quickTerminalHotKey = GlobalHotKey(key) { [weak self] in self?.toggleQuickTerminal(nil) }
        if quickTerminalHotKey == nil { settings.hotKeyProblem = "'\(text)' is taken by another app." }
        if let problem = settings.hotKeyProblem {
            FileHandle.standardError.write(Data("config: quick-terminal-hotkey: \(problem)\n".utf8))
        }
    }

    // MARK: - Sessions

    /// Where the session is kept between launches. Only the app keeps one:
    /// a bare executable is a checkout's build or a test, and one started
    /// with a command or arranged by flags is not the user's session --
    /// restoring into it, or saving over the real one from it, would both
    /// be wrong.
    private lazy var sessions: SessionStore? = {
        let isApp = Bundle.main.bundleURL.pathExtension == "app"
        let isOwnSession =
            options.command.isEmpty && options.captureSettings == nil && options.captureWelcome == nil
            && options.splits.isEmpty && options.extraTabs == 0
        return isApp && isOwnSession ? SessionStore.standard() : nil
    }()

    /// A capture shows the session it opened to and saves nothing: it quits
    /// on its own, and what it quits with is not what the user left.
    private var savesSession: Bool { options.capture == nil }

    private lazy var saver = sessions.map { SessionSaver(store: $0) }
    private var saveTimer: Timer?
    /// Says, in the window opened instead, that the last session was not.
    private var setAsideNotice: [UInt8]?

    /// Saves the session every so often while the app runs, so what a crash
    /// loses is little. A look that finds nothing changed writes nothing.
    private func startSaving() {
        guard saver != nil, savesSession else { return }
        let timer = Timer(timeInterval: SessionSaver.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession(finished: false) }
        }
        // Nobody waits for it, so it can go with whatever else wakes the Mac.
        timer.tolerance = SessionSaver.interval / 3
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    /// Saves every window as it is. With none left, forgets the session: the
    /// user closed them, and the next launch should start fresh.
    private func saveSession(finished: Bool) {
        guard let saver, savesSession else { return }
        guard effective.restoreSession, !windows.isEmpty else { return saver.clear() }
        if finished {
            saver.finish(windows, keepingHistory: effective.restoreScrollback)
        } else {
            saver.save(windows, keepingHistory: effective.restoreScrollback)
        }
    }

    /// Opens the saved session's windows, oldest first. Empty when there is
    /// none, or none of it would start.
    private func restoreSession() -> [TerminalWindow] {
        guard let sessions, let factory else { return [] }
        // A capture saves nothing, so its note would never be taken back.
        if savesSession, !sessions.beginRestoring() {
            let folder = sessions.setAsideFolder.path
            NSLog("the last session stopped the app each time it was opened; it is in \(folder)")
            setAsideNotice = Array(
                "\u{1b}[2mScry stopped twice while reopening your last session, so it started fresh.\r\nThat session is kept in \(folder)\u{1b}[0m\r\n\r\n"
                    .utf8)
            return []
        }
        guard let archive = sessions.load() else { return [] }
        let marker = SessionArchive.restoredMarker(at: archive.saved ?? Date(), finished: archive.finished ?? true)
        let makePane: @MainActor (String?) throws -> TerminalView = { try factory.makePane(directory: $0) }
        func start(_ pane: SessionArchive.Pane) throws -> TerminalView {
            let history = sessions.history(named: pane.history).map { $0 + marker }
            let view = try factory.makePane(directory: pane.directory, history: history)
            // Commands from before the restart are not kept: only what is
            // run from now on is there to read.
            view.isCompanion = pane.companion == true
            if let conversation = pane.conversation { view.offer(conversation, mode: effective.resumeAgents) }
            return view
        }

        var restored: [TerminalWindow] = []
        for saved in archive.windows {
            do {
                guard let first = saved.tabs.first else { continue }
                let window = TerminalWindow(
                    title: factory.theme.name, tree: try first.panes.map(start),
                    focusing: first.focused, makePane: makePane
                )
                for tab in saved.tabs.dropFirst() {
                    window.host.addTab(tree: try tab.panes.map(start), focusing: tab.focused, select: false)
                }
                for (index, tab) in saved.tabs.enumerated() where tab.expanded == true {
                    window.host.toggleExpanded(tabAt: index)
                }
                window.host.select(min(saved.activeTab, saved.tabs.count - 1))
                // A frame from a display that is gone would open off screen.
                if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(saved.frame) }) {
                    window.window.setFrame(saved.frame, display: false)
                }
                adopt(window)
                restored.append(window)
            } catch {
                NSLog("could not restore a window: \(error)")
            }
        }
        return restored
    }

    /// What the settings say about a window, applied when it opens and again
    /// whenever they change.
    private func configure(_ window: TerminalWindow) {
        window.host.tabBarPosition = effective.tabBarPosition
        window.host.lightsTabs = effective.tabLight
        window.host.tabTrail = effective.tabTrail
        window.host.tabBarWidth = effective.tabBarWidth
        window.host.tabBarHeight = effective.tabBarHeight
        window.host.showsTabFolder = effective.tabFolder
        window.confirmsClose = effective.confirmsClose
        window.host.directoryBar = effective.directoryBar
        window.showsDirectory = effective.windowDirectory
        window.changesFollowAgents = effective.changesFollowAgents
        window.setIntegrations(ci: effective.ci, ports: effective.ports, containers: effective.containers)
        // Set only when it moves: the panel lays out again for it.
        let jobs = scheduler.isRunning ? scheduler : nil
        if window.scheduler !== jobs { window.scheduler = jobs }
        window.notifier = notifier
        notifier?.isEnabled = effective.desktopNotifications
    }

    enum StartupError: Error { case notLaunched }

    // MARK: - Scheduled jobs

    /// Starts or stops the scheduler with its setting, and shows or hides
    /// its commands. Stopping leaves the job files, their history and any
    /// run's tab alone.
    private func applyScheduledJobs(launching: Bool = false) {
        MainMenu.showJobs(effective.scheduledJobs, in: NSApp.mainMenu)
        if effective.scheduledJobs {
            startJobs(catchingUp: launching)
        } else {
            scheduler.stop()
        }
    }

    private func startJobs(catchingUp: Bool) {
        guard sessions != nil, savesSession, !scheduler.isRunning else { return }
        // A run opens behind the tab in front of the user's terminal window
        // -- never the quick terminal, which hides itself.
        scheduler.openRun = { [weak self] directory, command in
            guard let self,
                let window = self.windows.first(where: { $0.window.isKeyWindow })
                    ?? self.windows.first(where: { $0.window.isMainWindow }) ?? self.windows.last,
                let pane = window.host.openTab(directory: directory, select: false)
            else { return nil }
            pane.send(afterPrompt: command)
            return pane
        }
        scheduler.notifier = notifier
        scheduler.revealPane = { [weak self] pane in
            NSApp.activate(ignoringOtherApps: true)
            _ = self?.allWindows.first { $0.reveal(pane) }
        }
        scheduler.start(catchingUp: catchingUp)
    }

    @objc func newScheduledJob(_ sender: Any?) {
        activeWindow?.newScheduledJob()
    }

    @objc func showScheduledJobs(_ sender: Any?) {
        activeWindow?.showScheduledJobs()
    }

    // MARK: - Updates

    private var updates: AppUpdates?

    /// Only in the app's own session, like saving one: a capture that asked
    /// about updates would be a picture of the question.
    private func startUpdates() {
        if sessions != nil, savesSession {
            updates = AppUpdates(bundle: .main, automatic: effective.updateChecks) { [weak self] automatic in
                // The answer goes in the file, like any change made in a window.
                guard let self, automatic != (self.settings.settings.updateChecks ?? false) else { return }
                self.settings.settings.updateChecks = automatic
                self.settings.saveNow()
            }
        }
        settings.updatesItself = updates != nil
        MainMenu.showUpdates(updates != nil, in: NSApp.mainMenu)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        updates?.check()
    }

    // MARK: - Command palette

    @objc func toggleCommandPalette(_ sender: Any?) {
        guard let window = activeWindow, let menu = NSApp.mainMenu else { return }
        // Listed before it opens, while the pane still has focus: that is
        // what decides which commands can run.
        let commands = window.host.palette == nil ? PaletteCatalog.commands(menu: menu, settings: settings) : []
        window.host.togglePalette(commands)
    }

    // MARK: - Changes

    @objc func toggleChanges(_ sender: Any?) {
        activeWindow?.toggleChanges()
    }

    /// Chooses a file and opens it in an editor beside the focused pane,
    /// starting in that pane's folder.
    @objc func openFile(_ sender: Any?) {
        guard let window = activeWindow else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let directory = window.view.currentDirectory { panel.directoryURL = URL(fileURLWithPath: directory) }
        panel.beginSheetModal(for: window.window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                if !window.openFile(url) {
                    let alert = NSAlert()
                    alert.messageText = "\(url.lastPathComponent) is not a text file Scry can open."
                    alert.informativeText = "It may be binary, or larger than 16 MB."
                    alert.runModal()
                }
            }
        }
    }

    @objc func toggleFiles(_ sender: Any?) {
        activeWindow?.toggleFiles()
    }

    @objc func toggleDashboard(_ sender: Any?) {
        activeWindow?.toggleDashboard()
    }

    @objc func openDevServer(_ sender: Any?) {
        if activeWindow?.openDevServer() != true { NSSound.beep() }
    }

    @objc func toggleTabActivity(_ sender: Any?) {
        activeWindow?.host.toggleTabActivity()
    }

    @objc func toggleTabExpanded(_ sender: Any?) {
        guard let host = activeWindow?.host else { return }
        host.toggleExpanded(tabAt: host.activeTabIndex)
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(newScheduledJob(_:)) || item.action == #selector(showScheduledJobs(_:)) {
            return scheduler.isRunning && activeWindow != nil
        }
        if item.action == #selector(moveTabToNewWindow(_:)) {
            return activeWindow?.kind == .standard && activeWindow?.canMoveTab == true
        }
        if item.action == #selector(checkForUpdates(_:)) { return updates?.canCheck == true }
        if item.action == #selector(toggleChanges(_:)) {
            item.title = activeWindow?.showsChanges == true ? "Hide Changes" : "Show Changes"
            return activeWindow != nil
        }
        if item.action == #selector(toggleDashboard(_:)) {
            item.title = activeWindow?.showsDashboard == true ? "Hide Dashboard" : "Show Dashboard"
        }
        if item.action == #selector(toggleFiles(_:)) {
            item.title = activeWindow?.showsFiles == true ? "Hide Files" : "Show Files"
            return activeWindow != nil
        }
        if item.action == #selector(toggleTabExpanded(_:)) {
            guard let host = activeWindow?.host else { return false }
            item.title = host.isExpanded(tabAt: host.activeTabIndex) ? "Collapse Tab" : "Expand Tab"
            return host.canExpand(tabAt: host.activeTabIndex)
        }
        if item.action == #selector(toggleTabActivity(_:)) {
            item.title = activeWindow?.host.showsTabActivity == true ? "Hide Tab Activity" : "Show Tab Activity"
            return activeWindow != nil
        }
        return true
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

    /// A loaded theme as the windows get it: at the current zoom, without
    /// its sprites unless the settings ask for them, and with the user's
    /// status symbols and agent marks.
    private func shown(_ theme: ResolvedTheme) -> ResolvedTheme {
        var shown = zoom.applied(to: theme)
        if !effective.sprites { shown.sprites = [:] }
        shown.use(effective.statusSymbols)
        shown.agentEmblems = effective.agentEmblems
        return shown
    }

    /// Hands a loaded theme, at the current zoom, to new panes and every window.
    private func present(_ theme: ResolvedTheme) {
        loadedTheme = theme
        let zoomed = shown(theme)
        factory?.update(zoomed)
        for window in allWindows { window.apply(zoomed) }
        welcome?.apply(zoomed)
        // Rule themes are laid over this one, so they are rebuilt with it.
        ruleThemes.removeAll()
        ruleChoices.removeAll()
        chosen.removeAll()
        applyThemeRules()
    }

    // MARK: - Theme rules

    /// Rule themes by what the rule named, each laid over the window's theme
    /// and zoomed.
    private var ruleThemes: [ThemeChoice: ResolvedTheme] = [:]
    /// What each rule's theme name means. Kept, because a `-day` or `-night`
    /// name is only settled by reading the theme, and rules are matched for
    /// every pane on every beat.
    private var ruleChoices: [String: ThemeChoice] = [:]
    /// What each pane was last given, by the theme chosen (nil for the
    /// window's), so a pane is restyled only when its answer changes. A pane
    /// missing from it has not been asked yet.
    private var chosen: [ObjectIdentifier: ThemeChoice?] = [:]
    private var ruleTimer: Timer?

    /// Matches every pane against the rules, and restyles those whose answer
    /// changed. On a one-second beat while there are rules, like titles: a
    /// directory or an ssh changes without telling anyone, and a second is
    /// soon enough to turn the pane red before anything is typed there.
    private func applyThemeRules() {
        let rules = effective.themeRules
        if rules.isEmpty {
            ruleTimer?.invalidate()
            ruleTimer = nil
        } else if ruleTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.applyThemeRules() }
            }
            RunLoop.main.add(timer, forMode: .common)
            ruleTimer = timer
        }
        var seen: Set<ObjectIdentifier> = []
        for window in allWindows {
            for panes in window.host.allPanes {
                for leaf in panes.tree.leaves {
                    guard let view = panes.view(for: leaf) else { continue }
                    let key = ObjectIdentifier(view)
                    seen.insert(key)
                    let choice =
                        rules.isEmpty
                        ? nil : ThemeRule.theme(for: view.themeContext, in: rules).flatMap(ruleChoice(named:))
                    if let previous = chosen[key], previous == choice { continue }
                    chosen[key] = choice
                    if choice != nil || view.ruleTheme != nil { view.ruleTheme = choice.flatMap(ruleTheme(for:)) }
                }
            }
        }
        chosen = chosen.filter { seen.contains($0.key) }
    }

    private func ruleChoice(named name: String) -> ThemeChoice? {
        if let known = ruleChoices[name] { return known }
        let choice = catalog.choice(name)
        ruleChoices[name] = choice
        return choice
    }

    /// A rule's theme on the window's page: beside a dark window that has no
    /// day, `red-alert` is dark by day too, or production would be the one
    /// pale pane in it.
    private func ruleTheme(for choice: ThemeChoice) -> ResolvedTheme? {
        if let cached = ruleThemes[choice] { return cached }
        let path = choice.path
        do {
            let loaded = try ThemeLoading.load(
                path: path, over: effective.themePath, overrides: effective.overrides,
                appearance: choice.appearance ?? loadedTheme?.page ?? effective.appearance)
            report(loaded.diagnostics)
            let theme = shown(loaded.theme)
            ruleThemes[choice] = theme
            return theme
        } catch {
            FileHandle.standardError.write(Data("theme-rule: could not load \(path): \(error)\n".utf8))
            return nil
        }
    }

    // MARK: - Settings

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil { settingsWindow = SettingsWindowController(model: settings) }
        settingsWindow?.present()
    }

    /// Opens Scry's issues in the browser: where to report a problem, and
    /// where to see whether someone already has. Nothing about the user or
    /// their machine goes with it.
    @objc func showIssues(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/antwiz/scryterm/issues")!)
    }

    @objc func openConfigFile(_ sender: Any?) {
        if !FileManager.default.fileExists(atPath: configFile.path) { settings.saveNow() }
        let probe = URL(fileURLWithPath: "/tmp/scry.txt")
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: probe) {
            NSWorkspace.shared.open(
                [configFile], withApplicationAt: editor,
                configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @objc func reloadConfig(_ sender: Any?) {
        takeConfig(.read(configFile))
    }

    private func takeConfig(_ contents: ConfigContents) {
        settings.reload(from: contents)
        reportConfigProblems()
        apply(settings.settings)
    }

    private func reportConfigProblems() {
        for diagnostic in settings.diagnostics {
            FileHandle.standardError.write(Data("config: \(configFile.path): \(diagnostic)\n".utf8))
        }
    }

    /// Applies what the settings now say, changing only what moved: a
    /// theme reload rebuilds glyphs, which a toggled setting should not.
    func apply(_ saved: Settings) {
        let previous = effective
        effective = Effective(options: options, settings: saved, catalog: catalog, system: Self.systemAppearance)
        settings.themeProblems = effective.problems

        let turned = effective.appearance != previous.appearance
        if effective.themePath != previous.themePath || effective.overrides != previous.overrides
            || (turned && settings.themeAdapts)
        {
            reloadTheme()
        } else if effective.sprites != previous.sprites || effective.statusSymbols != previous.statusSymbols
            || effective.agentEmblems != previous.agentEmblems,
            let loadedTheme
        {
            present(loadedTheme)
        }
        if effective.themePath != previous.themePath || effective.watchTheme != previous.watchTheme
            || effective.overrides != previous.overrides || turned
        {
            themeWatcher?.stop()
            themeWatcher = nil
            if let path = effective.themePath, effective.watchTheme { startWatching(path) }
        }
        if effective.scheduledJobs != previous.scheduledJobs { applyScheduledJobs() }
        if effective.updateChecks != previous.updateChecks { updates?.apply(automatic: effective.updateChecks) }
        for window in allWindows { configure(window) }
        if effective.themeRules != previous.themeRules {
            chosen.removeAll()
            applyThemeRules()
        }
        applyQuickTerminalHotKey(previous: previous.quickTerminalHotKey)
        factory?.configuration = effective.configuration
        factory?.columns = effective.columns
        factory?.rows = effective.rows
        factory?.scrollbackLimit = effective.scrollbackLimit
        factory?.opensFilesInEditor = effective.opensFilesInEditor
        factory?.showsRecaps = effective.recaps
        SecureInput.shared.isAllowed = effective.secureKeyboardEntry
        factory?.companionRules = effective.companionRules
        for window in allWindows {
            for view in window.host.allPanes.flatMap(\.terminalViews) {
                view.opensFilesInEditor = effective.opensFilesInEditor
                view.showsRecaps = effective.recaps
                view.companionRules = effective.companionRules
            }
        }
    }

    private func reloadTheme() {
        do {
            let loaded = try ThemeLoading.load(
                path: effective.themePath, overrides: effective.overrides, appearance: effective.appearance)
            report(loaded.diagnostics)
            settings.themeLoaded(
                path: effective.themePath, appearance: effective.appearance, adapts: loaded.cascade.adapts)
            settings.themeProblems = effective.problems + loaded.diagnostics.prefix(5).map(\.description)
            present(loaded.theme)
        } catch {
            settings.themeProblems = effective.problems + ["could not load the theme: \(error)"]
        }
    }

    // MARK: - Capture

    private func runCaptureHooks(_ window: TerminalWindow) {
        if options.showChanges { window.toggleChanges() }
        if options.showFiles { window.toggleFiles() }
        if !options.splits.isEmpty || options.firstPaneIsCompanion || options.extraTabs > 0
            || !options.sectionPanes.isEmpty
        {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                for split in self.options.splits {
                    if split == "down" { window.splitDown() } else { window.splitRight() }
                    try? await Task.sleep(for: .milliseconds(400))
                }
                // Before the tabs, so a command the first pane runs soon
                // after launch is already one its companion keeps.
                if self.options.firstPaneIsCompanion {
                    window.panes.makeCompanion(window.panes.terminalViews.first)
                }
                // Behind the first, so the capture shows the tab the
                // splits were made in, with the others in the bar.
                for _ in 0..<self.options.extraTabs {
                    window.host.openTab(select: false)
                    try? await Task.sleep(for: .milliseconds(500))
                }
                // Last, so the splits and tabs go where they would by hand.
                if self.options.showDashboard { window.toggleDashboard() }
                for section in self.options.sectionPanes {
                    window.togglePane(of: section)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        } else if options.showDashboard {
            window.toggleDashboard()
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
                if let file = self.options.captureOpen {
                    _ = window.openFile(URL(fileURLWithPath: file))
                    try? await Task.sleep(for: .seconds(1))
                }
                if self.options.captureExpanded {
                    for index in 0..<window.host.tabCount { window.host.toggleExpanded(tabAt: index) }
                    try? await Task.sleep(for: .milliseconds(200))
                }
                if self.options.captureActivity {
                    window.host.toggleTabActivity()
                }
                if let needle = self.options.captureFind {
                    window.view.showFind(nil)
                    window.view.find(needle)
                    window.view.findNext(nil)
                }
                var window = window
                if self.options.captureQuick {
                    self.toggleQuickTerminal(nil)
                    try? await Task.sleep(for: .seconds(1))
                    if let quick = self.quickTerminal?.terminal { window = quick }
                }
                do {
                    if self.options.captureSeconds > 0 {
                        try await Self.film(
                            window, into: path, for: self.options.captureSeconds, fps: self.options.captureFPS)
                    } else {
                        try window.capturePNG(to: path)
                    }
                    print("wrote \(path)")
                } catch {
                    FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
                }
                NSApp.terminate(nil)
            }
        }
    }

    /// Writes a frame of `window` into `folder` on each tick for `seconds`,
    /// and `frames.ffconcat`, which gives each frame the time until the
    /// next: a frame that took longer than a tick to draw stays on screen
    /// as long as it really did, so the film keeps the demo's own pace.
    private static func film(_ window: TerminalWindow, into folder: String, for seconds: Double, fps: Double)
        async throws
    {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let start = Date()
        let tick = 1 / fps
        var frames: [(name: String, at: Double)] = []
        var writing: [Task<Void, any Error>] = []
        while true {
            let at = Date().timeIntervalSince(start)
            guard at < seconds else { break }
            let name = String(format: "frame-%05d.png", frames.count)
            writing.append(try window.startCapturingPNG(to: (folder as NSString).appendingPathComponent(name)))
            // A frame waiting to be written is held whole in memory.
            if writing.count > 12 { try await writing.removeFirst().value }
            frames.append((name, at))
            let next = Double(frames.count) * tick
            let wait = next - Date().timeIntervalSince(start)
            // Always some, or a film too fast for its window starves the app.
            try await Task.sleep(for: .seconds(max(wait, 0.008)))
        }
        for write in writing { try await write.value }
        var list = "ffconcat version 1.0\n"
        for (index, frame) in frames.enumerated() {
            let end = index + 1 < frames.count ? frames[index + 1].at : seconds
            list += "file '\(frame.name)'\nduration \(String(format: "%.4f", end - frame.at))\n"
        }
        // The concat demuxer drops the last frame's duration unless the
        // frame is listed again.
        if let last = frames.last { list += "file '\(last.name)'\n" }
        try list.write(
            toFile: (folder as NSString).appendingPathComponent("frames.ffconcat"), atomically: true, encoding: .utf8)
    }

    /// Reapplies the theme whenever it, or anything it imports, is saved.
    ///
    /// A theme being edited is invalid a lot of the time. Keeping the last
    /// good version and printing the problem means a stray comma never blanks
    /// the terminal you are looking at.
    private func startWatching(_ path: String) {
        let watcher = ThemeWatcher(
            path: path, overrides: effective.overrides, appearance: effective.appearance
        ) { result in
            switch result {
            case .success(let cascade):
                report(ThemeVocabulary.validate(cascade))
                let theme = ResolvedTheme(cascade)
                Task { @MainActor in
                    guard let delegate = NSApp.delegate as? AppDelegate else { return }
                    // Read before macOS switched: the switch loaded the file
                    // again, and this would put the other half back.
                    guard cascade.appearance == delegate.effective.appearance else { return }
                    delegate.settings.themeLoaded(
                        path: delegate.effective.themePath, appearance: cascade.appearance, adapts: cascade.adapts)
                    delegate.present(theme)
                }
            case .failure(let error):
                FileHandle.standardError.write(Data("theme not reloaded: \(error)\n".utf8))
            }
        }
        watcher.start()
        themeWatcher = watcher
    }

}
