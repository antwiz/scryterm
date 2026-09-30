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

struct Options {
    var columns = 96
    var rows = 28
    var pointSize: Double = 13
    var font: String?
    var glow: Float = 0
    var glowDecay: Float = 12
    var minimumContrast: Double = 1.0
    var command: [String] = []
    /// Write a PNG of the live window and exit. The app photographs itself,
    /// which needs no screen-recording permission and captures the surface
    /// rather than whatever is composited over it.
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
        case "--glow": options.glow = Float(value()) ?? options.glow
        case "--glow-decay": options.glowDecay = Float(value()) ?? options.glowDecay
        case "--min-contrast": options.minimumContrast = Double(value()) ?? 1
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

    init(options: Options) {
        self.options = options
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let fonts = FontStack(
                families: options.font.map { [$0] } ?? FontStack.defaultFamilies,
                pointSize: options.pointSize,
                scale: scale
            )

            var rendererOptions = TerminalRenderer.Options()
            rendererOptions.glowStrength = options.glow
            rendererOptions.glowDecay = options.glowDecay
            rendererOptions.effectsEnabled = options.glow > 0
            rendererOptions.minimumContrast = options.minimumContrast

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
                    cellWidthPx: fonts.metrics.cellWidth,
                    cellHeightPx: fonts.metrics.cellHeight
                ),
                onExit: { _ in
                    // A shell exiting is the user closing the terminal.
                    Task { @MainActor in NSApp.terminate(nil) }
                }
            )

            let window = try TerminalWindow(
                title: "ttyerminal",
                session: session,
                fonts: fonts,
                pointSize: options.pointSize,
                options: rendererOptions
            )
            window.onClose = { NSApp.terminate(nil) }
            window.show()
            terminal = window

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
application.mainMenu = mainMenu

let delegate = AppDelegate(options: parseOptions())
application.delegate = delegate
application.run()
