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
        func number() -> Double {
            let text = value()
            guard let parsed = Double(text) else {
                FileHandle.standardError.write(Data("\(first) expects a number, not '\(text)'\n".utf8))
                exit(2)
            }
            return parsed
        }
        switch first {
        case "--columns":
            options.columns = Int(number())
            options.pinned.insert("window-width")
        case "--rows":
            options.rows = Int(number())
            options.pinned.insert("window-height")
        case "--theme":
            options.theme = value()
            options.pinned.insert("theme")
        case "--appearance":
            let word = value()
            guard let parsed = ThemeAppearance(rawValue: word) else {
                FileHandle.standardError.write(Data("--appearance expects light or dark\n".utf8))
                exit(2)
            }
            options.appearance = parsed
            options.pinned.insert("appearance")
        case "--no-watch":
            options.watchTheme = false
            options.pinned.insert("theme-watch")
        case "--config": options.config = value()
        case "--capture-settings": options.captureSettings = value()
        case "--capture-settings-pane": options.captureSettingsPane = Int(number())
        case "--capture-welcome": options.captureWelcome = value()
        case "--capture-welcome-step":
            let name = value()
            guard let step = OnboardingStep(name: name) else {
                let names = OnboardingStep.allCases.map { "\($0)" }.joined(separator: ", ")
                FileHandle.standardError.write(Data("--capture-welcome-step expects one of \(names)\n".utf8))
                exit(2)
            }
            options.captureWelcomeStep = step
        case "--font":
            options.overrides.fontFamily = value()
            options.pinned.insert("font-family")
        case "--size":
            options.overrides.fontSize = number()
            options.pinned.insert("font-size")
        case "--glow":
            options.overrides.recencyGlow = number()
            options.pinned.insert("recency-glow")
        case "--glow-decay":
            options.overrides.recencyDecay = number()
            options.pinned.insert("recency-decay")
        case "--min-contrast":
            options.overrides.minimumContrast = number()
            options.pinned.insert("minimum-contrast")
        case "--pixelize":
            options.overrides.pixelMode = "threshold"
            options.pinned.insert("pixel-mode")
        case "--pixel-scale":
            options.overrides.pixelScale = Int(number())
            options.pinned.insert("pixel-scale")
        case "--sprite-scale":
            options.overrides.spriteScale = number()
            options.pinned.insert("sprite-scale")
        case "--tab-font":
            options.overrides.tabFontFamily = value()
            options.pinned.insert("tab-font-family")
        case "--tab-font-size":
            options.overrides.tabFontSize = number()
            options.pinned.insert("tab-font-size")
        case "--tab-detail-font-size":
            options.overrides.tabDetailFontSize = number()
            options.pinned.insert("tab-detail-font-size")
        case "--bdf":
            options.overrides.bitmapFont = value()
            options.pinned.insert("bitmap-font")
        case "--capture": options.capture = value()
        case "--capture-after": options.captureAfter = number()
        case "--capture-seconds": options.captureSeconds = number()
        case "--capture-fps": options.captureFPS = max(1, number())
        case "--capture-speech":
            let anchor = value()
            guard let parsed = SpriteAnchor(rawValue: anchor) else {
                FileHandle.standardError.write(Data("--capture-speech expects tab, pane or window\n".utf8))
                exit(2)
            }
            options.captureSpeech = parsed
        case "--capture-find": options.captureFind = value()
        case "--capture-palette": options.capturePalette = value()
        case "--capture-quick": options.captureQuick = true
        case "--capture-open": options.captureOpen = value()
        case "--capture-activity": options.captureActivity = true
        case "--split":
            options.splits = value().split(separator: ",").map(String.init)
            guard options.splits.allSatisfy({ ["right", "down"].contains($0) }) else {
                FileHandle.standardError.write(
                    Data("--split expects right or down, or several with commas; --companion makes a companion\n".utf8))
                exit(2)
            }
        case "--tabs": options.extraTabs = Int(number())
        case "--changes": options.showChanges = true
        case "--files": options.showFiles = true
        case "--dashboard": options.showDashboard = true
        case "--companion": options.firstPaneIsCompanion = true
        default:
            FileHandle.standardError.write(Data("unknown option \(first)\n".utf8))
            exit(2)
        }
    }
    return options
}
