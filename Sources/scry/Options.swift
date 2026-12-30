import Foundation
import TTYApp
import TTYTheme

struct Options {
    /// Nil leaves it to the config file, then the default.
    var columns: Int?
    var rows: Int?
    var command: [String] = []

    /// A stylesheet that sets palette, typography, chrome and effects.
    var theme: String?
    /// The half of the theme to show; nil leaves it to the config file, then
    /// to macOS.
    var appearance: ThemeAppearance?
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
    /// Film rather than photograph: `capture` names a folder, which gets a
    /// frame every 1/`captureFPS` seconds for this long, and a list of them
    /// with how long each stayed on screen.
    var captureSeconds: Double = 0
    var captureFPS: Double = 10
    /// A sprite to click just before capturing, to show its cloud.
    var captureSpeech: SpriteAnchor?
    /// Text to find just before capturing, to show the find bar and matches.
    var captureFind: String?
    /// Text to type into the command palette just before capturing.
    var capturePalette: String?
    /// Show the active tab's activity card just before capturing.
    var captureActivity = false
    /// Open every tab's details for a capture.
    var captureExpanded = false
    /// A file to open in the editor beside the pane just before capturing.
    var captureOpen: String?
    /// Capture the quick terminal, dropped down, instead of the window.
    var captureQuick = false
    /// Split before capturing, to inspect the pane layout: "right", "down".
    var splits: [String] = []
    /// Open this many extra tabs before capturing.
    var extraTabs = 0
    /// Open the changes panel at launch.
    var showChanges = false
    /// Open the panel on its tree at launch.
    var showFiles = false
    /// Open the side panel as a dashboard at launch.
    var showDashboard = false
    /// Sections of the side panel to open as panes, after the splits and tabs.
    var sectionPanes: [ChangesView.Section] = []
    /// Make the first pane its tab's companion, after the splits and before
    /// the tabs.
    var firstPaneIsCompanion = false
    /// Write a PNG of the settings window, on this pane, and exit.
    var captureSettings: String?
    var captureSettingsPane = 0
    /// Write a PNG of onboarding, on this screen, and exit.
    var captureWelcome: String?
    var captureWelcomeStep = OnboardingStep.welcome
}

/// A command line that cannot be followed, and what to say about it.
struct UsageError: Error, Equatable {
    var message: String
}

/// The command line's options; a mistake in it is reported and ends the app.
func parseOptions() -> Options {
    do {
        return try parseOptions(Array(CommandLine.arguments.dropFirst()))
    } catch {
        FileHandle.standardError.write(Data("\(error.message)\n".utf8))
        exit(2)
    }
}

/// Apart from the exit, so a test can give it any command line.
func parseOptions(_ given: [String]) throws(UsageError) -> Options {
    var options = Options()
    var arguments = given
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
        func value() throws(UsageError) -> String {
            guard !arguments.isEmpty else {
                throw UsageError(message: "missing value for \(first)")
            }
            return arguments.removeFirst()
        }
        func number() throws(UsageError) -> Double {
            let text = try value()
            guard let parsed = Double(text) else {
                throw UsageError(message: "\(first) expects a number, not '\(text)'")
            }
            return parsed
        }
        switch first {
        case "--columns":
            options.columns = Int(try number())
            options.pinned.insert("window-width")
        case "--rows":
            options.rows = Int(try number())
            options.pinned.insert("window-height")
        case "--theme":
            options.theme = try value()
            options.pinned.insert("theme")
        case "--appearance":
            let word = try value()
            guard let parsed = ThemeAppearance(rawValue: word) else {
                throw UsageError(message: "--appearance expects light or dark")
            }
            options.appearance = parsed
            options.pinned.insert("appearance")
        case "--no-watch":
            options.watchTheme = false
            options.pinned.insert("theme-watch")
        case "--config": options.config = try value()
        case "--capture-settings": options.captureSettings = try value()
        case "--capture-settings-pane": options.captureSettingsPane = Int(try number())
        case "--capture-welcome": options.captureWelcome = try value()
        case "--capture-welcome-step":
            let name = try value()
            guard let step = OnboardingStep(name: name) else {
                let names = OnboardingStep.allCases.map { "\($0)" }.joined(separator: ", ")
                throw UsageError(message: "--capture-welcome-step expects one of \(names)")
            }
            options.captureWelcomeStep = step
        case "--font":
            options.overrides.fontFamily = try value()
            options.pinned.insert("font-family")
        case "--size":
            options.overrides.fontSize = try number()
            options.pinned.insert("font-size")
        case "--glow":
            options.overrides.recencyGlow = try number()
            options.pinned.insert("recency-glow")
        case "--glow-decay":
            options.overrides.recencyDecay = try number()
            options.pinned.insert("recency-decay")
        case "--min-contrast":
            options.overrides.minimumContrast = try number()
            options.pinned.insert("minimum-contrast")
        case "--pixelize":
            options.overrides.pixelMode = "threshold"
            options.pinned.insert("pixel-mode")
        case "--pixel-scale":
            options.overrides.pixelScale = Int(try number())
            options.pinned.insert("pixel-scale")
        case "--sprite-scale":
            options.overrides.spriteScale = try number()
            options.pinned.insert("sprite-scale")
        case "--tab-font":
            options.overrides.tabFontFamily = try value()
            options.pinned.insert("tab-font-family")
        case "--tab-font-size":
            options.overrides.tabFontSize = try number()
            options.pinned.insert("tab-font-size")
        case "--tab-detail-font-size":
            options.overrides.tabDetailFontSize = try number()
            options.pinned.insert("tab-detail-font-size")
        case "--bdf":
            options.overrides.bitmapFont = try value()
            options.pinned.insert("bitmap-font")
        case "--capture": options.capture = try value()
        case "--capture-after": options.captureAfter = try number()
        case "--capture-seconds": options.captureSeconds = try number()
        case "--capture-fps": options.captureFPS = max(1, try number())
        case "--capture-speech":
            let anchor = try value()
            guard let parsed = SpriteAnchor(rawValue: anchor) else {
                throw UsageError(message: "--capture-speech expects tab, pane or window")
            }
            options.captureSpeech = parsed
        case "--capture-find": options.captureFind = try value()
        case "--capture-palette": options.capturePalette = try value()
        case "--capture-quick": options.captureQuick = true
        case "--capture-open": options.captureOpen = try value()
        case "--capture-activity": options.captureActivity = true
        case "--capture-expanded": options.captureExpanded = true
        case "--split":
            options.splits = try value().split(separator: ",").map(String.init)
            guard options.splits.allSatisfy({ ["right", "down"].contains($0) }) else {
                throw UsageError(
                    message: "--split expects right or down, or several with commas; --companion makes a companion")
            }
        case "--tabs": options.extraTabs = Int(try number())
        case "--changes": options.showChanges = true
        case "--files": options.showFiles = true
        case "--dashboard": options.showDashboard = true
        case "--section-panes":
            for word in try value().split(separator: ",") {
                guard let section = ChangesView.Section.allCases.first(where: { $0.name.lowercased() == word }) else {
                    throw UsageError(message: "--section-panes expects the panel's sections, such as files,history")
                }
                options.sectionPanes.append(section)
            }
        case "--companion": options.firstPaneIsCompanion = true
        default:
            throw UsageError(message: "unknown option \(first)")
        }
    }
    return options
}
