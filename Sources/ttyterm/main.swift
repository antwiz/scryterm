// The terminal, in a window.
//
//   swift run ttyterm
//   swift run ttyterm --font "SF Mono" --size 14
//   swift run ttyterm --glow 1.2 -- vim

import AppKit
import TTYApp
import TTYPanes
import TTYPty
import TTYRender
import TTYSession
import TTYTheme

struct Options {
    var columns = 96
    var rows = 28
    var pointSize: Double = 13
    var font: String?
    var glow: Float = 0
    var glowDecay: Float = 12
    var minimumContrast: Double = 1.0
    var command: [String] = []
    /// Path to a theme document, which sets palette, typography, chrome and
    /// effects together.
    var theme: String?
    /// Watch the theme file and reapply on save.
    var watchTheme = true
    /// Write a PNG of the live window and exit. The app photographs itself,
    /// which needs no screen-recording permission and captures the surface
    /// rather than whatever is composited over it.
    /// Integer magnification of the grid, for pixel-art rendering.
    var pixelScale = 1
    /// Threshold glyph coverage to one bit.
    var pixelize = false
    /// Load a BDF bitmap font instead of an installed one.
    var bdf: String?
    var capture: String?
    var captureAfter: Double = 1.5
    /// Split the window before capturing, to inspect the pane layout.
    /// Comma-separated: "right", "down".
    var splits: [String] = []
    /// Open this many extra tabs before capturing.
    var extraTabs = 0
}

func parseOptions() -> Options {
    var options = Options()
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
        switch first {
        case "--columns": options.columns = Int(value()) ?? options.columns
        case "--rows": options.rows = Int(value()) ?? options.rows
        case "--size": options.pointSize = Double(value()) ?? options.pointSize
        case "--font": options.font = value()
        case "--theme": options.theme = value()
        case "--no-watch": options.watchTheme = false
        case "--glow": options.glow = Float(value()) ?? options.glow
        case "--glow-decay": options.glowDecay = Float(value()) ?? options.glowDecay
        case "--min-contrast": options.minimumContrast = Double(value()) ?? 1
        case "--pixel-scale": options.pixelScale = Int(value()) ?? options.pixelScale
        case "--pixelize": options.pixelize = true
        case "--bdf": options.bdf = value()
        case "--capture": options.capture = value()
        case "--capture-after": options.captureAfter = Double(value()) ?? options.captureAfter
        case "--split": options.splits = value().split(separator: ",").map(String.init)
        case "--tabs": options.extraTabs = Int(value()) ?? 0
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    return options
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let options: Options
    var terminal: TerminalWindow?
    var themeWatcher: ThemeWatcher?

    init(options: Options) {
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            // Pixel art rasterizes glyphs at their final resolution, so the
            // font stack must not pre-scale for Retina: the magnification is
            // the point and it has to be whole pixels.
            let scale = options.pixelize || options.bdf != nil
                ? 1
                : (NSScreen.main?.backingScaleFactor ?? 2)
            var fonts = FontStack(
                families: options.font.map { [$0] } ?? FontStack.defaultFamilies,
                pointSize: options.pointSize,
                scale: scale
            )

            // A theme configures palette, typography, chrome and effects
            // together; the flags below stay as overrides for quick
            // experiments without editing a document.
            var resolvedTheme: ResolvedTheme?
            if let path = options.theme {
                resolvedTheme = try Theme.load(contentsOf: path).resolved()
            }

            let glyphs: any GlyphProvider
            if let theme = resolvedTheme, options.bdf == nil, !options.pixelize {
                let built = try ThemeBridge.glyphProvider(
                    for: theme,
                    displayScale: NSScreen.main?.backingScaleFactor ?? 2
                )
                glyphs = built.glyphs
                fonts = built.fonts
            } else if let bdf = options.bdf {
                glyphs = try BitmapFont(bdf: bdf)
            } else if options.pixelize {
                // Pixel-art text needs the glyph rasterized at its final size,
                // so the font stack stays at 1x and the grid is magnified
                // afterwards instead.
                glyphs = PixelizedFont(source: fonts)
            } else {
                glyphs = fonts
            }

            var rendererOptions = resolvedTheme.map(ThemeBridge.rendererOptions(for:))
                ?? TerminalRenderer.Options()
            if options.glow > 0 { rendererOptions.glowStrength = options.glow }
            if options.glowDecay != 12 { rendererOptions.glowDecay = options.glowDecay }
            if options.glow > 0 { rendererOptions.effectsEnabled = true }
            if options.minimumContrast > 1 {
                rendererOptions.minimumContrast = options.minimumContrast
            }
            if options.pixelScale > 1 { rendererOptions.pixelScale = options.pixelScale }

            let configuration: PtyProcess.Configuration =
                if options.command.isEmpty {
                    .loginShell()
                } else {
                    .init(executable: options.command[0], arguments: options.command)
                }

            let session = try TerminalSession(
                configuration,
                size: PtySize(
                    columns: options.columns,
                    rows: options.rows,
                    cellWidthPx: glyphs.metrics.cellWidth,
                    cellHeightPx: glyphs.metrics.cellHeight
                ),
                onExit: { _ in
                    // A shell exiting is the user closing the terminal.
                    Task { @MainActor in NSApp.terminate(nil) }
                }
            )

            // Colours go on the terminal itself, so a theme changes what
            // "red" means rather than overriding what a program chose.
            if let theme = resolvedTheme {
                session.withTerminal { ThemeBridge.applyColors(theme, to: $0) }
            }

            // A new pane runs the same thing the window was opened with.
            // Inheriting the focused pane's working directory needs OSC 7,
            // which is a shell-integration question rather than a pane one.
            let paneSize = PtySize(
                columns: options.columns,
                rows: options.rows,
                cellWidthPx: glyphs.metrics.cellWidth,
                cellHeightPx: glyphs.metrics.cellHeight
            )
            let capturedGlyphs = glyphs
            let capturedFonts = fonts
            let capturedOptions = rendererOptions
            let capturedTheme = resolvedTheme
            let pointSize = options.pointSize

            let window = try TerminalWindow(
                title: resolvedTheme?.name ?? "ttyerminal",
                session: session,
                glyphs: glyphs,
                fonts: fonts,
                pointSize: options.pointSize,
                options: rendererOptions,
                makePane: {
                    let paneSession = try TerminalSession(configuration, size: paneSize)
                    if let capturedTheme {
                        paneSession.withTerminal {
                            ThemeBridge.applyColors(capturedTheme, to: $0)
                        }
                    }
                    return try TerminalView(
                        session: paneSession,
                        glyphs: capturedGlyphs,
                        fonts: capturedFonts,
                        pointSize: pointSize,
                        options: capturedOptions
                    )
                }
            )
            // The renderer options were built from the theme, but the chrome
            // -- tab bar, dividers, dimming -- only learns about it here.
            // Leaving this to the hot-reload path meant a theme's tab bar
            // appeared only if you saved the file.
            if let theme = resolvedTheme { window.apply(theme) }

            window.onClose = { NSApp.terminate(nil) }
            window.show()
            terminal = window

            if let path = options.theme, options.watchTheme {
                startWatching(path)
            }

            NSApp.activate(ignoringOtherApps: true)

            if !options.splits.isEmpty || options.extraTabs > 0 {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    for split in options.splits {
                        if split == "down" { window.splitDown() } else { window.splitRight() }
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                    for _ in 0..<options.extraTabs {
                        window.newTab()
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                }
            }

            if let path = options.capture {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(options.captureAfter))
                    do {
                        try window.capturePNG(to: path)
                        print("wrote \(path)")
                    } catch {
                        FileHandle.standardError.write(
                            Data("capture failed: \(error)\n".utf8)
                        )
                    }
                    NSApp.terminate(nil)
                }
            }
        } catch {
            FileHandle.standardError.write(Data("could not start: \(error)\n".utf8))
            exit(1)
        }
    }

    /// Reapplies the theme whenever the file is saved.
    ///
    /// A file caught mid-save is usually invalid, and a theme being edited is
    /// invalid a lot of the time. Keeping the last good version and logging
    /// the failure means a stray comma never blanks the terminal you are
    /// looking at.
    private func startWatching(_ path: String) {
        let watcher = ThemeWatcher(path: path) { result in
            switch result {
            case .success(let theme):
                let resolved = theme.resolved()
                Task { @MainActor in
                    guard let window = NSApp.delegate as? AppDelegate else { return }
                    window.terminal?.apply(resolved)
                }
            case .failure(let error):
                FileHandle.standardError.write(
                    Data("theme not reloaded: \(error)\n".utf8)
                )
            }
        }
        watcher.start()
        themeWatcher = watcher
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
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

paneMenuItem.submenu = paneMenu
mainMenu.addItem(paneMenuItem)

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
mainMenu.addItem(tabMenuItem)

application.mainMenu = mainMenu

let delegate = AppDelegate(options: parseOptions())
application.delegate = delegate
application.run()
