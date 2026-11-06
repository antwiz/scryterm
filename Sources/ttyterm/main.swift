// The terminal, in a window.
//
//   swift run ttyterm
//   swift run ttyterm --theme themes/cyberpunk.css
//   swift run ttyterm --theme themes/fantasy.css --size 15
//   swift run ttyterm --font "SF Mono" --glow 1.2 -- vim
//
// Settings live in ~/.config/ttyerminal/config (`key = value` lines), edited by
// hand or in the Settings window; flags here win over it.

import AppKit
import TTYApp
import TTYConfig
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme

struct Options {
    /// Nil leaves it to the config file, then the default.
    var columns: Int?
    var rows: Int?
    var command: [String] = []

    /// A stylesheet that sets palette, typography, chrome and effects.
    var theme: String?
    /// False when --no-watch was given; nil leaves it to the config file.
    var watchTheme: Bool?
    /// The config file; nil means the standard place.
    var config: String?
    /// The config keys these flags set, which win over the file.
    var pinned: Set<String> = []
    /// Appearance flags. Each one given becomes an !important declaration
    /// layered over the theme; ones not given contribute nothing.
    var overrides = ThemeOverrides()

    /// Write a PNG of the live window and exit. The app draws itself, which
    /// needs no screen-recording permission.
    var capture: String?
    var captureAfter: Double = 1.5
    /// A sprite to click just before capturing, to show its cloud.
    var captureSpeech: SpriteAnchor?
    /// Split before capturing, to inspect the pane layout: "right", "down".
    var splits: [String] = []
    /// Open this many extra tabs before capturing.
    var extraTabs = 0
    /// Write a PNG of the settings window, on this pane, and exit.
    var captureSettings: String?
    var captureSettingsPane = 0
    /// Unsettled features asked for, here or in TTYTERM_EXPERIMENTAL.
    var experiments: Experiments = []
}

func parseOptions() -> Options {
    var options = Options()
    let fromEnvironment = Experiments.fromEnvironment()
    options.experiments = fromEnvironment.experiments
    reportUnknownExperiments(fromEnvironment.unknown)
    var arguments = Array(CommandLine.arguments.dropFirst())
    while let first = arguments.first {
        if first == "--" {
            arguments.removeFirst()
            options.command = arguments
            break
        }
        guard first.hasPrefix("--") else {
            options.command = arguments
            break
        }
        arguments.removeFirst()
        func value() -> String {
            guard !arguments.isEmpty else {
                FileHandle.standardError.write(Data("missing value for \(first)\n".utf8))
                exit(2)
            }
            return arguments.removeFirst()
        }
        func number() -> Double {
            let text = value()
            guard let parsed = Double(text) else {
                FileHandle.standardError.write(Data("\(first) expects a number, not '\(text)'\n".utf8))
                exit(2)
            }
            return parsed
        }
        switch first {
        case "--columns": options.columns = Int(number()); options.pinned.insert("window-width")
        case "--rows": options.rows = Int(number()); options.pinned.insert("window-height")
        case "--theme": options.theme = value(); options.pinned.insert("theme")
        case "--no-watch": options.watchTheme = false; options.pinned.insert("theme-watch")
        case "--config": options.config = value()
        case "--capture-settings": options.captureSettings = value()
        case "--capture-settings-pane": options.captureSettingsPane = Int(number())
        case "--font": options.overrides.fontFamily = value(); options.pinned.insert("font-family")
        case "--size": options.overrides.fontSize = number(); options.pinned.insert("font-size")
        case "--glow": options.overrides.recencyGlow = number(); options.pinned.insert("recency-glow")
        case "--glow-decay":
            options.overrides.recencyDecay = number(); options.pinned.insert("recency-decay")
        case "--min-contrast":
            options.overrides.minimumContrast = number(); options.pinned.insert("minimum-contrast")
        case "--pixelize": options.overrides.pixelMode = "threshold"; options.pinned.insert("pixel-mode")
        case "--pixel-scale":
            options.overrides.pixelScale = Int(number()); options.pinned.insert("pixel-scale")
        case "--sprite-scale":
            options.overrides.spriteScale = number(); options.pinned.insert("sprite-scale")
        case "--tab-font":
            options.overrides.tabFontFamily = value(); options.pinned.insert("tab-font-family")
        case "--tab-font-size":
            options.overrides.tabFontSize = number(); options.pinned.insert("tab-font-size")
        case "--tab-detail-font-size":
            options.overrides.tabDetailFontSize = number(); options.pinned.insert("tab-detail-font-size")
        case "--bdf": options.overrides.bitmapFont = value(); options.pinned.insert("bitmap-font")
        case "--capture": options.capture = value()
        case "--capture-after": options.captureAfter = number()
        case "--capture-speech":
            let anchor = value()
            guard let parsed = SpriteAnchor(rawValue: anchor) else {
                FileHandle.standardError.write(Data("--capture-speech expects tab, pane or window\n".utf8))
                exit(2)
            }
            options.captureSpeech = parsed
        case "--split": options.splits = value().split(separator: ",").map(String.init)
        case "--tabs":
            options.extraTabs = Int(number())
            // Capturing tabs means wanting them.
            options.experiments.insert(.tabs)
        case "--experimental":
            let parsed = Experiments.parse(value())
            options.experiments.formUnion(parsed.experiments)
            reportUnknownExperiments(parsed.unknown)
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    if !options.command.isEmpty { options.pinned.insert("command") }
    if !options.experiments.isEmpty { options.pinned.insert("experimental") }
    return options
}

/// What the app runs with: the config file's settings, with the command
/// line's flags laid over them. Worked out in one place, so launching and
/// every later settings change agree on what wins.
struct Effective: Equatable {
    var themePath: String?
    var overrides: ThemeOverrides
    var watchTheme: Bool
    var experiments: Experiments
    var command: [String]
    var columns: Int
    var rows: Int
    var tabBarWidth: Int?
    var tabBarHeight: Int?
    /// A `theme` setting that names nothing.
    var problems: [String] = []

    init(options: Options, settings: Settings, catalog: ThemeCatalog) {
        if let path = options.theme {
            themePath = path
        } else if let name = settings.theme {
            themePath = catalog.resolve(name)
            if themePath == nil { problems.append("no theme named '\(name)'") }
        }
        overrides = options.overrides.layered(over: settings.overrides)
        watchTheme = options.watchTheme ?? settings.themeWatch ?? true
        var experiments = options.experiments
        let configured = Experiments.parse(settings.experimental.joined(separator: ","))
        experiments.formUnion(configured.experiments)
        self.experiments = experiments
        command = !options.command.isEmpty
            ? options.command
            : settings.command.map { ["/bin/sh", "-c", $0] } ?? []
        columns = options.columns ?? settings.windowWidth ?? 96
        rows = options.rows ?? settings.windowHeight ?? 28
        tabBarWidth = settings.tabBarWidth
        tabBarHeight = settings.tabBarHeight
    }

    var configuration: PtyProcess.Configuration {
        command.isEmpty ? .loginShell() : .init(executable: command[0], arguments: command)
    }
}

func reportUnknownExperiments(_ names: [String]) {
    guard !names.isEmpty else { return }
    let known = Experiments.names.map(\.name).joined(separator: ", ")
    FileHandle.standardError.write(Data(
        "unknown experiment \(names.joined(separator: ", ")); known: \(known)\n".utf8
    ))
}

func report(_ diagnostics: [Diagnostic]) {
    for diagnostic in diagnostics {
        FileHandle.standardError.write(Data("theme: \(diagnostic)\n".utf8))
    }
}

/// Builds terminals for new panes and tabs from the *current* theme.
///
/// A factory rather than a closure over launch-time values: a pane opened
/// after a hot reload must start with the reloaded theme, not be built with
/// the old glyphs and then rebuilt.
@MainActor
final class PaneFactory {
    /// Variable, so a settings change applies to the next pane.
    var configuration: PtyProcess.Configuration
    var columns: Int
    var rows: Int
    private(set) var theme: ResolvedTheme
    /// Held so the current typography's atlas outlives a moment with no panes
    /// using it, ready for the next one.
    private(set) var glyphs: SharedGlyphs

    init(
        configuration: PtyProcess.Configuration,
        columns: Int,
        rows: Int,
        theme: ResolvedTheme
    ) throws {
        self.configuration = configuration
        self.columns = columns
        self.rows = rows
        self.theme = theme
        self.glyphs = try SharedGlyphs.lookUp(
            for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
        )
    }

    func update(_ theme: ResolvedTheme) {
        guard let glyphs = try? SharedGlyphs.lookUp(
            for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
        ) else { return }
        self.theme = theme
        self.glyphs = glyphs
    }

    func makeSession(onExit: (@Sendable (PtyProcess.Exit) -> Void)? = nil) throws -> TerminalSession {
        let session = try TerminalSession(
            configuration,
            size: PtySize(
                columns: columns,
                rows: rows,
                cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                cellHeightPx: glyphs.glyphs.metrics.cellHeight
            ),
            onExit: onExit
        )
        // Colours go on the terminal itself, so a theme changes what "red"
        // means rather than overriding what a program chose.
        session.withTerminal { ThemeBridge.applyColors(theme, to: $0) }
        return session
    }

    func makeView(_ session: TerminalSession) throws -> TerminalView {
        try TerminalView(
            session: session,
            glyphs: glyphs,
            options: ThemeBridge.rendererOptions(for: theme)
        )
    }

    func makePane() throws -> TerminalView {
        try makeView(makeSession())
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

// Launched from Finder or the Dock, the working directory is the root of the
// disk, and that is where the shell would open. Only the app does this: a bare
// executable in `/` was started there by someone.
if Bundle.main.bundleURL.pathExtension == "app",
   FileManager.default.currentDirectoryPath == "/" {
    FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)

/// Routes the pane shortcuts, which live on the window rather than the view
/// because they are about the arrangement, not about any one terminal.
@MainActor
final class PaneCommands: NSObject {
    static let shared = PaneCommands()

    private var window: TerminalWindow? {
        (NSApp.delegate as? AppDelegate)?.terminal
    }

    @objc func splitRight(_ sender: Any?) { window?.splitRight() }
    @objc func splitDown(_ sender: Any?) { window?.splitDown() }
    @objc func closePane(_ sender: Any?) { window?.closeFocusedPane() }
    @objc func focusLeft(_ sender: Any?) { window?.moveFocus(.left) }
    @objc func focusRight(_ sender: Any?) { window?.moveFocus(.right) }
    @objc func focusUp(_ sender: Any?) { window?.moveFocus(.up) }
    @objc func focusDown(_ sender: Any?) { window?.moveFocus(.down) }
    @objc func cycleForward(_ sender: Any?) { window?.cycleFocus() }
    @objc func cycleBack(_ sender: Any?) { window?.cycleFocus(reversed: true) }
    @objc func jumpToAlert(_ sender: Any?) { window?.jumpToLatestAlert() }

    @objc func newTab(_ sender: Any?) { window?.newTab() }
    @objc func closeTab(_ sender: Any?) { window?.closeTab() }
    @objc func nextTab(_ sender: Any?) { window?.nextTab() }
    @objc func previousTab(_ sender: Any?) { window?.previousTab() }
    @objc func selectTab(_ sender: Any?) {
        // The ordinal is carried on the menu item rather than in nine
        // selectors, so Cmd-1 through Cmd-9 are one code path.
        guard let item = sender as? NSMenuItem else { return }
        window?.selectTab(ordinal: item.tag)
    }
}

// A minimal menu, mostly so Cmd-Q works: without a main menu AppKit gives the
// app no standard key equivalents at all.
let mainMenu = NSMenu()

let appMenuItem = NSMenuItem()
let appMenu = NSMenu()
// Nil targets: the responder chain ends at the app's delegate, which owns
// the settings. The shortcuts follow macOS conventions.
appMenu.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
appMenu.addItem(withTitle: "Open Config File", action: #selector(AppDelegate.openConfigFile(_:)), keyEquivalent: "")
let reloadItem = appMenu.addItem(
    withTitle: "Reload Configuration", action: #selector(AppDelegate.reloadConfig(_:)), keyEquivalent: ","
)
reloadItem.keyEquivalentModifierMask = [.command, .shift]
appMenu.addItem(.separator())
appMenu.addItem(
    withTitle: "Quit ttyerminal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
)
appMenuItem.submenu = appMenu
mainMenu.addItem(appMenuItem)

// Edit menu with nil targets, so Cmd-C/V/A travel the responder chain to the
// terminal view. Without these AppKit never dispatches them at all -- the
// view's copy(_:) would simply never be called.
let editMenuItem = NSMenuItem()
let editMenu = NSMenu(title: "Edit")
editMenu.addItem(
    withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"
)
editMenu.addItem(
    withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"
)
editMenu.addItem(
    withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"
)
editMenuItem.submenu = editMenu
mainMenu.addItem(editMenuItem)

// Pane shortcuts. Targeted at PaneCommands rather than left to the responder
// chain, because they act on the window's arrangement and must work whichever
// pane currently has focus.
let paneMenuItem = NSMenuItem()
let paneMenu = NSMenu(title: "Panes")
let commands = PaneCommands.shared

@MainActor
func addPaneItem(
    _ title: String,
    _ action: Selector,
    _ key: String,
    _ modifiers: NSEvent.ModifierFlags = .command
) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = commands
    paneMenu.addItem(item)
}

addPaneItem("Split Right", #selector(PaneCommands.splitRight(_:)), "d")
addPaneItem("Split Down", #selector(PaneCommands.splitDown(_:)), "d", [.command, .shift])
addPaneItem("Close Pane", #selector(PaneCommands.closePane(_:)), "w")
paneMenu.addItem(.separator())
// Cmd-Option-arrow: the same shape as moving between panes in every tiling
// window manager, and it does not collide with a program's own Cmd-arrow.
addPaneItem("Focus Left", #selector(PaneCommands.focusLeft(_:)), "\u{2190}", [.command, .option])
addPaneItem("Focus Right", #selector(PaneCommands.focusRight(_:)), "\u{2192}", [.command, .option])
addPaneItem("Focus Up", #selector(PaneCommands.focusUp(_:)), "\u{2191}", [.command, .option])
addPaneItem("Focus Down", #selector(PaneCommands.focusDown(_:)), "\u{2193}", [.command, .option])
paneMenu.addItem(.separator())
addPaneItem("Next Pane", #selector(PaneCommands.cycleForward(_:)), "]")
addPaneItem("Previous Pane", #selector(PaneCommands.cycleBack(_:)), "[")
paneMenu.addItem(.separator())
// The pane whose alert arrived most recently, in whichever tab it is.
addPaneItem("Jump to Latest Alert", #selector(PaneCommands.jumpToAlert(_:)), "u", [.command, .shift])

paneMenuItem.submenu = paneMenu
mainMenu.addItem(paneMenuItem)

let options = parseOptions()

let tabMenuItem = NSMenuItem()
let tabMenu = NSMenu(title: "Tabs")

@MainActor
func addTabItem(
    _ title: String,
    _ action: Selector,
    _ key: String,
    _ modifiers: NSEvent.ModifierFlags = .command,
    tag: Int = 0
) {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = commands
    item.tag = tag
    tabMenu.addItem(item)
}

addTabItem("New Tab", #selector(PaneCommands.newTab(_:)), "t")
addTabItem("Close Tab", #selector(PaneCommands.closeTab(_:)), "w", [.command, .shift])
tabMenu.addItem(.separator())
addTabItem("Next Tab", #selector(PaneCommands.nextTab(_:)), "}", [.command, .shift])
addTabItem("Previous Tab", #selector(PaneCommands.previousTab(_:)), "{", [.command, .shift])
tabMenu.addItem(.separator())
for ordinal in 1...9 {
    addTabItem(
        "Tab \(ordinal)", #selector(PaneCommands.selectTab(_:)),
        String(ordinal), .command, tag: ordinal
    )
}

tabMenuItem.submenu = tabMenu
// Added by the delegate when the tabs experiment is on, from the command
// line or the config file.

application.mainMenu = mainMenu

let delegate = AppDelegate(options: options)
application.delegate = delegate
application.run()
