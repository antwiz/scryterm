// The terminal, in a window.
//
//   swift run ttyterm
//   swift run ttyterm --font "SF Mono" --size 14
//   swift run ttyterm --glow 1.2 -- vim

import AppKit
import TTYApp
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

            let window = try TerminalWindow(
                title: resolvedTheme?.name ?? "ttyerminal",
                session: session,
                glyphs: glyphs,
                fonts: fonts,
                pointSize: options.pointSize,
                options: rendererOptions
            )
            window.onClose = { NSApp.terminate(nil) }
            window.show()
            terminal = window

            if let path = options.theme, options.watchTheme {
                startWatching(path)
            }

            NSApp.activate(ignoringOtherApps: true)

            if let path = options.capture {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(options.captureAfter))
                    do {
                        try window.view.capturePNG(to: path)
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
                    window.terminal?.view.apply(resolved)
                    window.terminal?.window.title = resolved.name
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

application.mainMenu = mainMenu

let delegate = AppDelegate(options: parseOptions())
application.delegate = delegate
application.run()
