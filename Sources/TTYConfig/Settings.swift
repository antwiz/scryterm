import Foundation
import TTYTheme

/// One thing a config file can say.
public struct SettingKey: Sendable {
    public enum Kind: Sendable, Equatable {
        case text
        case number(ClosedRange<Double>)
        case integer(ClosedRange<Int>)
        case boolean
        case keyword([String])
        /// A theme rule; the key can be given on as many lines as there
        /// are rules, and each line adds one.
        case themeRule
        /// Free text, one item per line: as many lines as items, each adding
        /// one, and an empty value clearing those above it.
        case list
    }

    public let name: String
    public let kind: Kind
    /// One line for the settings window and for `scry --help`.
    public let summary: String
}

/// Everything a config file can say, in one table.
///
/// As with the theme vocabulary, one list drives parsing and the settings
/// window, and a test checks that every key reaches `Settings` -- a key that
/// parses and then does nothing is worse than an unknown one, because no one
/// is told.
public enum SettingsSchema {
    public static let keys: [SettingKey] = [
        SettingKey(
            name: "theme", kind: .text,
            summary: "A theme by name, from the themes folders, or a path to a .css file."),
        SettingKey(
            name: "appearance", kind: .keyword(["system", "light", "dark"]),
            summary: "Which half of a theme that holds a day and a night: dark (the default), light, or macOS's."),
        SettingKey(
            name: "theme-watch", kind: .boolean,
            summary: "Reapply the theme when it, or anything it imports, is saved."),
        SettingKey(
            name: "font-family", kind: .text,
            summary: "Overrides the theme's font."),
        SettingKey(
            name: "font-size", kind: .number(4...100),
            summary: "Overrides the theme's font size, in points."),
        SettingKey(
            name: "minimum-contrast", kind: .number(1...21),
            summary: "Overrides the theme's minimum contrast ratio between text and background."),
        SettingKey(
            name: "recency-glow", kind: .number(0...4),
            summary: "Overrides how brightly just-changed cells glow; 0 turns it off."),
        SettingKey(
            name: "recency-decay", kind: .number(0.1...100),
            summary: "Overrides how fast the glow settles."),
        SettingKey(
            name: "pixel-mode", kind: .keyword(["off", "threshold"]),
            summary: "Overrides the theme's pixel-art rendering of the grid."),
        SettingKey(
            name: "pixel-scale", kind: .integer(1...8),
            summary: "Overrides how many screen pixels make one art pixel."),
        SettingKey(
            name: "sprites", kind: .boolean,
            summary:
                "Experimental: draw the theme's sprites, the creatures in panes, tabs and the window. Off by default."),
        SettingKey(
            name: "sprite-scale", kind: .number(0.25...8),
            summary: "Experimental: multiplies the size of the theme's sprites; pixels stay whole screen pixels."),
        SettingKey(
            name: "tab-font-family", kind: .text,
            summary: "Overrides the font of tab labels, and of the lines under them."),
        SettingKey(
            name: "tab-font-size", kind: .number(4...100),
            summary: "Overrides the size of a tab's title, in points."),
        SettingKey(
            name: "tab-detail-font-size", kind: .number(4...100),
            summary: "Overrides the size of the lines under a tab's title, in points."),
        SettingKey(
            name: "tab-bar-position", kind: .keyword(["left", "top", "bottom"]),
            summary:
                "Where the tabs go, instead of where the theme puts them: `left` lists them down the side, `top` and `bottom` show a line of marks and names."
        ),
        SettingKey(
            name: "tab-light", kind: .boolean,
            summary:
                "Light a tab by how its agent stands: moving while it works, still at rest, and the whole tab when it needs you."
        ),
        SettingKey(
            name: "tab-trail", kind: .keyword(["expanded", "always", "off"]),
            summary:
                "Where a sidebar shows how an agent's last 20 minutes went: in `expanded` tabs, `always` under its name, or `off`."
        ),
        SettingKey(
            name: "agent-marks", kind: .keyword(["emblems", "squares"]),
            summary: "How each agent is marked: `emblems` for a pixel creature of its own, or `squares` of colour."
        ),
        SettingKey(
            name: "tab-bar-width", kind: .integer(20...4000),
            summary:
                "The width of a tab bar down the side, in points, instead of the theme's. Dragging its edge sets this."),
        SettingKey(
            name: "tab-bar-height", kind: .integer(20...4000),
            summary:
                "The height of a tab bar along the top or bottom, in points, instead of the theme's. Dragging its edge sets this."
        ),
        SettingKey(
            name: "tab-folder", kind: .boolean,
            summary:
                "Show each tab's folder, short and dimmed, after its name in a tab bar down the side. Off by default."),
        SettingKey(
            name: "status-symbols", kind: .keyword(StatusSymbols.allCases.map(\.rawValue)),
            summary:
                "The set of pixel symbols that show what each tab is doing; `theme` (the default) is the theme's own."),
        SettingKey(
            name: "status-symbol-working", kind: .keyword(StatusSymbols.allCases.map(\.rawValue)),
            summary: "The set to take the symbol for a working tab from, instead of `status-symbols`."),
        SettingKey(
            name: "status-symbol-waiting", kind: .keyword(StatusSymbols.allCases.map(\.rawValue)),
            summary: "The set to take the symbol for a tab waiting on you from, instead of `status-symbols`."),
        SettingKey(
            name: "status-symbol-finished", kind: .keyword(StatusSymbols.allCases.map(\.rawValue)),
            summary: "The set to take the symbol for a finished tab from, instead of `status-symbols`."),
        SettingKey(
            name: "status-symbol-failed", kind: .keyword(StatusSymbols.allCases.map(\.rawValue)),
            summary: "The set to take the symbol for a failed tab from, instead of `status-symbols`."),
        SettingKey(
            name: "bitmap-font", kind: .text,
            summary: "A BDF font to draw the grid with, as pixel art."),
        SettingKey(
            name: "window-width", kind: .integer(10...1000),
            summary: "Columns in a new window."),
        SettingKey(
            name: "window-height", kind: .integer(4...500),
            summary: "Rows in a new window."),
        SettingKey(
            name: "shell-integration", kind: .boolean,
            summary: "Load Scry's shell integration into zsh and bash, without editing your own startup files."),
        SettingKey(
            name: "confirm-close", kind: .boolean,
            summary: "Ask before closing a pane, tab or window, or quitting, while a program is running in it."),
        SettingKey(
            name: "secure-keyboard-entry", kind: .boolean,
            summary: "Keep other programs from reading the keyboard while a password is typed at a prompt."),
        SettingKey(
            name: "desktop-notifications", kind: .boolean,
            summary: "Post a notification when a pane you are not looking at needs you, or an agent there finishes."),
        SettingKey(
            name: "file-links", kind: .keyword(["editor", "system"]),
            summary:
                "Where a Cmd-clicked file goes: `editor` (the default) opens it beside the pane, `system` in its own app."
        ),
        SettingKey(
            name: "recaps", kind: .boolean,
            summary: "When you come back to a pane, show what its agent did while you were away."),
        SettingKey(
            name: "restore-session", kind: .boolean,
            summary: "Reopen the windows, tabs and splits you quit with, each in its directory."),
        SettingKey(
            name: "restore-scrollback", kind: .boolean,
            summary: "Keep each pane's scrollback across a restart. It is saved to disk, readable only by you."),
        SettingKey(
            name: "resume-agents", kind: .keyword(["type", "run", "off"]),
            summary:
                "What a reopened pane does about the coding agent that was running in it: `type` (the default) puts the command that resumes its conversation at the prompt, for you to press Return, `run` runs it, `off` does neither."
        ),
        SettingKey(
            name: "scrollback-limit-bytes", kind: .integer(0...2_000_000_000),
            summary:
                "How much history each pane may keep, in bytes before compression: 50000000 (the default) is about 48,000 lines at 120 columns. Applies to new panes."
        ),
        SettingKey(
            name: "quick-terminal-hotkey", kind: .text,
            summary: "A key that drops a terminal from the top of the screen from any app, like ctrl+grave."),
        SettingKey(
            name: "theme-rule", kind: .themeRule,
            summary:
                "A theme for panes by host, directory or program: `host prod-* -> red-alert`. One per line; the first match wins."
        ),
        SettingKey(
            name: "control", kind: .keyword(["off", "all", "panes"]),
            summary:
                "Who may drive Scry with scry-ctl: programs in its panes (the default), any of your programs, or nothing. Applies at the next launch."
        ),
        SettingKey(
            name: "command", kind: .text,
            summary: "What a new pane runs, through /bin/sh; empty runs your login shell."),
        SettingKey(
            name: "directory-bar", kind: .keyword(["off", "top", "bottom"]),
            summary:
                "A strip along each pane with its directory as a path you can click through to the Finder, and its git branch: above it (the default), below it, or off."
        ),
        SettingKey(
            name: "changes-panel", kind: .keyword(["agent", "manual"]),
            summary:
                "When the changes panel opens: by itself while a coding agent runs in the tab (the default), or only from View › Show Changes."
        ),
        SettingKey(
            name: "ci", kind: .keyword(["auto", "off"]),
            summary:
                "Show the branch's CI in the side panel and beside the branch, detected from the repository and read with the gh or glab login (the default), or never ask."
        ),
        SettingKey(
            name: "ports", kind: .keyword(["auto", "off"]),
            summary:
                "Show what each pane's programs serve and connect to, with a link to a dev server (the default), or never read them."
        ),
        SettingKey(
            name: "containers", kind: .keyword(["auto", "off"]),
            summary:
                "Show the container engine's containers and images in the side panel when Docker, OrbStack, Colima or Podman answers (the default), or never ask."
        ),
        SettingKey(
            name: "scheduled-jobs", kind: .boolean,
            summary:
                "Experimental: run a coding agent on a schedule, each run in a tab of its own. While off, no job is shown and none runs. Off by default."
        ),
        SettingKey(
            name: "update-checks", kind: .boolean,
            summary:
                "Look for a new version of Scry once a day. Unset, Scry asks the second time it opens. Installing one always waits for you."
        ),
        SettingKey(
            name: "companion-withhold", kind: .list,
            summary:
                "A command a companion pane never shares, as words with globs: `terraform output`. One per line, added to the built-in list; `-env` shares a built-in again."
        ),
        SettingKey(
            name: "companion-secret-file", kind: .list,
            summary:
                "A file whose name withholds any companion command that mentions it: `*.tfvars`. One per line, added to the built-in list; `-.envrc` shares a built-in again."
        ),
        SettingKey(
            name: "window-directory", kind: .boolean,
            summary: "Put the focused pane's folder in the title bar, to drag from or Command-click for its parents."),
    ]

    public static func key(_ name: String) -> SettingKey? { keys.first { $0.name == name } }

    /// Keys that meant something once, with what to tell someone whose file
    /// still has one. Reported, but gently: the file was right when written.
    public static let retired: [String: String] = [
        "experimental": "nothing is experimental any more, and tabs are on for everyone; this line can go"
    ]
}

/// A problem in a config file, by line.
public struct ConfigDiagnostic: Sendable, Equatable, CustomStringConvertible {
    /// Nil for a problem with the whole file.
    public let line: Int?
    public let message: String
    public var description: String { line.map { "line \($0): \(message)" } ?? message }
}

/// The `appearance` setting: one half of a theme that has a day and a night,
/// or whichever macOS is in.
public enum AppearanceChoice: String, Sendable {
    case system, light, dark

    /// What a file that never chose gets: the night page, whatever macOS is
    /// in. It is the look the default theme is known by, and a terminal
    /// should not open pale because the rest of the Mac is.
    public static let standard = AppearanceChoice.dark

    /// The half to show, given the one macOS is in.
    public func half(system: ThemeAppearance) -> ThemeAppearance {
        switch self {
        case .system: system
        case .light: .light
        case .dark: .dark
        }
    }
}

/// What a config file says, typed. Nil means "not said": the theme, or the
/// built-in default, decides.
public struct Settings: Sendable, Equatable {
    public var theme: String?
    public var appearance: String?
    public var themeWatch: Bool?
    public var fontFamily: String?
    public var fontSize: Double?
    public var minimumContrast: Double?
    public var recencyGlow: Double?
    public var recencyDecay: Double?
    /// Whether text that just changed may glow, as far as the settings go: on
    /// leaves it to the theme. One key says both this and how strongly, so
    /// the two cannot disagree.
    public var allowsGlow: Bool {
        get { recencyGlow != 0 }
        set {
            guard newValue != allowsGlow else { return }
            recencyGlow = newValue ? nil : 0
        }
    }
    public var pixelMode: String?
    public var pixelScale: Int?
    public var sprites: Bool?
    public var spriteScale: Double?
    public var tabFontFamily: String?
    public var tabFontSize: Double?
    public var tabDetailFontSize: Double?
    public var tabBarPosition: String?
    public var tabLight: Bool?
    public var tabTrail: String?
    public var agentMarks: String?
    public var tabBarWidth: Int?
    public var tabBarHeight: Int?
    public var tabFolder: Bool?
    public var statusSymbols: String?
    public var statusSymbolWorking: String?
    public var statusSymbolWaiting: String?
    public var statusSymbolFinished: String?
    public var statusSymbolFailed: String?
    public var bitmapFont: String?
    public var windowWidth: Int?
    public var windowHeight: Int?
    public var shellIntegration: Bool?
    public var confirmClose: Bool?
    public var secureKeyboardEntry: Bool?
    public var desktopNotifications: Bool?
    public var fileLinks: String?
    public var recaps: Bool?
    public var restoreSession: Bool?
    public var restoreScrollback: Bool?
    public var resumeAgents: String?
    public var scrollbackLimitBytes: Int?
    public var quickTerminalHotKey: String?
    public var themeRules: [ThemeRule] = []
    public var control: String?
    public var command: String?
    public var directoryBar: String?
    public var windowDirectory: Bool?
    public var changesPanel: String?
    public var ci: String?
    public var ports: String?
    public var containers: String?
    public var scheduledJobs: Bool?
    public var updateChecks: Bool?
    /// Lines of `companion-withhold` and `companion-secret-file`, in order:
    /// each adds a rule, or with a leading `-` takes a built-in away.
    public var companionWithhold: [String] = []
    public var companionSecretFiles: [String] = []

    public init() {}

    /// Reads a config file, reporting what it could not use rather than
    /// refusing it: one typo should not cost every other setting.
    public init(_ file: ConfigFile, diagnostics: inout [ConfigDiagnostic]) {
        for (line, text) in file.malformedLines {
            diagnostics.append(.init(line: line, message: "expected `key = value`, not '\(text)'"))
        }
        for entry in file.entries {
            if let note = SettingsSchema.retired[entry.key] {
                diagnostics.append(.init(line: entry.line, message: "\(entry.key): \(note)"))
                continue
            }
            guard let key = SettingsSchema.key(entry.key) else {
                diagnostics.append(.init(line: entry.line, message: "unknown setting '\(entry.key)'"))
                continue
            }
            // An empty value resets.
            if entry.value.isEmpty {
                assign(key.name, nil)
                continue
            }
            switch Self.validate(entry.value, as: key.kind) {
            case .success(let value): assign(key.name, value)
            case .failure(let problem):
                diagnostics.append(.init(line: entry.line, message: "\(key.name): \(problem.message)"))
            }
        }
    }

    public init(_ file: ConfigFile) {
        var ignored: [ConfigDiagnostic] = []
        self.init(file, diagnostics: &ignored)
    }

    /// Writes every setting that differs from what `file` says, leaving the
    /// rest of it alone.
    ///
    /// The comparison is what keeps a line that could not be read. Such a
    /// setting is nil here, the same as one never given, so writing it out
    /// regardless would delete the line, typo and all, on a save that was
    /// about something else.
    public func write(into file: inout ConfigFile) {
        let current = Settings(file)
        for key in SettingsSchema.keys where value(for: key.name) != current.value(for: key.name) {
            if key.kind == .themeRule {
                // Each line is a rule of its own, so changing the others
                // says nothing about one that could not be read.
                file.setAll(key.name, themeRules.map(Self.text(of:))) { text in
                    guard !text.isEmpty, case .failure = Self.validate(text, as: key.kind) else { return false }
                    return true
                }
            } else if key.kind == .list {
                file.setAll(key.name, list(for: key.name))
            } else {
                file.set(key.name, value(for: key.name))
            }
        }
    }

    static func text(of rule: ThemeRule) -> String {
        "\(rule.subject.rawValue) \(rule.pattern) -> \(rule.theme)"
    }

    func list(for name: String) -> [String] {
        switch name {
        case "companion-withhold": companionWithhold
        case "companion-secret-file": companionSecretFiles
        default: []
        }
    }

    /// The theme overrides these settings make. Command-line flags are a
    /// separate layer, laid over this one.
    public var overrides: ThemeOverrides {
        var overrides = ThemeOverrides()
        overrides.fontFamily = fontFamily
        overrides.fontSize = fontSize
        overrides.minimumContrast = minimumContrast
        overrides.recencyGlow = recencyGlow
        overrides.recencyDecay = recencyDecay
        overrides.pixelMode = pixelMode
        overrides.pixelScale = pixelScale
        overrides.spriteScale = spriteScale
        overrides.tabFontFamily = tabFontFamily
        overrides.tabFontSize = tabFontSize
        overrides.tabDetailFontSize = tabDetailFontSize
        overrides.bitmapFont = bitmapFont
        return overrides
    }

    // MARK: - Keys and values

    private struct Problem: Error { let message: String }

    private enum Value {
        case text(String)
        case number(Double)
        case integer(Int)
        case boolean(Bool)
        case rule(ThemeRule)
    }

    private static func validate(_ text: String, as kind: SettingKey.Kind) -> Result<Value, Problem> {
        switch kind {
        case .text, .list:
            return .success(.text(text))
        case .number(let range):
            guard let number = Double(text) else { return .failure(Problem(message: "'\(text)' is not a number")) }
            guard range.contains(number) else {
                return .failure(Problem(message: "\(text) is outside \(range.lowerBound)-\(range.upperBound)"))
            }
            return .success(.number(number))
        case .integer(let range):
            guard let number = Int(text) else { return .failure(Problem(message: "'\(text)' is not a whole number")) }
            guard range.contains(number) else {
                return .failure(Problem(message: "\(text) is outside \(range.lowerBound)-\(range.upperBound)"))
            }
            return .success(.integer(number))
        case .boolean:
            switch text.lowercased() {
            case "true": return .success(.boolean(true))
            case "false": return .success(.boolean(false))
            default: return .failure(Problem(message: "expected true or false, not '\(text)'"))
            }
        case .keyword(let allowed):
            guard allowed.contains(text) else {
                return .failure(Problem(message: "expected one of \(allowed.joined(separator: ", ")), not '\(text)'"))
            }
            return .success(.text(text))
        case .themeRule:
            switch ThemeRule.parse(text) {
            case .success(let rule): return .success(.rule(rule))
            case .failure(let error): return .failure(Problem(message: error.message))
            }
        }
    }

    private mutating func assign(_ name: String, _ value: Value?) {
        func text() -> String? { if case .text(let v)? = value { v } else { nil } }
        func number() -> Double? { if case .number(let v)? = value { v } else { nil } }
        func integer() -> Int? { if case .integer(let v)? = value { v } else { nil } }
        func boolean() -> Bool? { if case .boolean(let v)? = value { v } else { nil } }
        switch name {
        case "theme": theme = text()
        case "appearance": appearance = text()
        case "theme-watch": themeWatch = boolean()
        case "font-family": fontFamily = text()
        case "font-size": fontSize = number()
        case "minimum-contrast": minimumContrast = number()
        case "recency-glow": recencyGlow = number()
        case "recency-decay": recencyDecay = number()
        case "pixel-mode": pixelMode = text()
        case "pixel-scale": pixelScale = integer()
        case "sprites": sprites = boolean()
        case "tab-folder": tabFolder = boolean()
        case "status-symbols": statusSymbols = text()
        case "status-symbol-working": statusSymbolWorking = text()
        case "status-symbol-waiting": statusSymbolWaiting = text()
        case "status-symbol-finished": statusSymbolFinished = text()
        case "status-symbol-failed": statusSymbolFailed = text()
        case "sprite-scale": spriteScale = number()
        case "tab-font-family": tabFontFamily = text()
        case "tab-font-size": tabFontSize = number()
        case "tab-detail-font-size": tabDetailFontSize = number()
        case "tab-bar-position": tabBarPosition = text()
        case "tab-light": tabLight = boolean()
        case "tab-trail": tabTrail = text()
        case "agent-marks": agentMarks = text()
        case "tab-bar-width": tabBarWidth = integer()
        case "tab-bar-height": tabBarHeight = integer()
        case "bitmap-font": bitmapFont = text()
        case "window-width": windowWidth = integer()
        case "window-height": windowHeight = integer()
        case "shell-integration": shellIntegration = boolean()
        case "confirm-close": confirmClose = boolean()
        case "secure-keyboard-entry": secureKeyboardEntry = boolean()
        case "desktop-notifications": desktopNotifications = boolean()
        case "file-links": fileLinks = text()
        case "recaps": recaps = boolean()
        case "restore-session": restoreSession = boolean()
        case "restore-scrollback": restoreScrollback = boolean()
        case "resume-agents": resumeAgents = text()
        case "scrollback-limit-bytes": scrollbackLimitBytes = integer()
        case "quick-terminal-hotkey": quickTerminalHotKey = text()
        case "control": control = text()
        case "theme-rule":
            // Each line adds a rule; an empty value clears those above it.
            if case .rule(let rule)? = value { themeRules.append(rule) } else { themeRules = [] }
        case "companion-withhold":
            if let line = text() { companionWithhold.append(line) } else { companionWithhold = [] }
        case "companion-secret-file":
            if let line = text() { companionSecretFiles.append(line) } else { companionSecretFiles = [] }
        case "command": command = text()
        case "directory-bar": directoryBar = text()
        case "window-directory": windowDirectory = boolean()
        case "changes-panel": changesPanel = text()
        case "ci": ci = text()
        case "ports": ports = text()
        case "containers": containers = text()
        case "scheduled-jobs": scheduledJobs = boolean()
        case "update-checks": updateChecks = boolean()
        default: break
        }
    }

    /// The text a key is written back as, or nil when it is unset.
    func value(for name: String) -> String? {
        func number(_ value: Double?) -> String? {
            value.map { number in Int(exactly: number).map { String($0) } ?? String(number) }
        }
        return switch name {
        case "theme": theme
        case "appearance": appearance
        case "theme-watch": themeWatch.map { $0 ? "true" : "false" }
        case "font-family": fontFamily
        case "font-size": number(fontSize)
        case "minimum-contrast": number(minimumContrast)
        case "recency-glow": number(recencyGlow)
        case "recency-decay": number(recencyDecay)
        case "pixel-mode": pixelMode
        case "pixel-scale": pixelScale.map(String.init)
        case "sprites": sprites.map { $0 ? "true" : "false" }
        case "tab-folder": tabFolder.map { $0 ? "true" : "false" }
        case "status-symbols": statusSymbols
        case "status-symbol-working": statusSymbolWorking
        case "status-symbol-waiting": statusSymbolWaiting
        case "status-symbol-finished": statusSymbolFinished
        case "status-symbol-failed": statusSymbolFailed
        case "sprite-scale": number(spriteScale)
        case "tab-font-family": tabFontFamily
        case "tab-font-size": number(tabFontSize)
        case "tab-detail-font-size": number(tabDetailFontSize)
        case "tab-bar-position": tabBarPosition
        case "tab-light": tabLight.map { $0 ? "true" : "false" }
        case "tab-trail": tabTrail
        case "agent-marks": agentMarks
        case "tab-bar-width": tabBarWidth.map(String.init)
        case "tab-bar-height": tabBarHeight.map(String.init)
        case "bitmap-font": bitmapFont
        case "window-width": windowWidth.map(String.init)
        case "window-height": windowHeight.map(String.init)
        case "shell-integration": shellIntegration.map { $0 ? "true" : "false" }
        case "confirm-close": confirmClose.map { $0 ? "true" : "false" }
        case "secure-keyboard-entry": secureKeyboardEntry.map { $0 ? "true" : "false" }
        case "desktop-notifications": desktopNotifications.map { $0 ? "true" : "false" }
        case "file-links": fileLinks
        case "recaps": recaps.map { $0 ? "true" : "false" }
        case "restore-session": restoreSession.map { $0 ? "true" : "false" }
        case "restore-scrollback": restoreScrollback.map { $0 ? "true" : "false" }
        case "resume-agents": resumeAgents
        case "scrollback-limit-bytes": scrollbackLimitBytes.map(String.init)
        case "quick-terminal-hotkey": quickTerminalHotKey
        case "control": control
        case "theme-rule": themeRules.isEmpty ? nil : themeRules.map(Self.text(of:)).joined(separator: "\n")
        case "companion-withhold", "companion-secret-file":
            list(for: name).isEmpty ? nil : list(for: name).joined(separator: "\n")
        case "command": command
        case "directory-bar": directoryBar
        case "window-directory": windowDirectory.map { $0 ? "true" : "false" }
        case "changes-panel": changesPanel
        case "ci": ci
        case "ports": ports
        case "containers": containers
        case "scheduled-jobs": scheduledJobs.map { $0 ? "true" : "false" }
        case "update-checks": updateChecks.map { $0 ? "true" : "false" }
        default: nil
        }
    }
}

extension Settings {
    /// `appearance`, with the default for a file that does not say.
    public var appearanceChoice: AppearanceChoice {
        appearance.flatMap(AppearanceChoice.init(rawValue:)) ?? .standard
    }
}

extension Settings {
    private static let symbolKeys: [(StatusSymbols.Status, WritableKeyPath<Settings, String?> & Sendable)] = [
        (.working, \.statusSymbolWorking), (.waiting, \.statusSymbolWaiting),
        (.finished, \.statusSymbolFinished), (.failed, \.statusSymbolFailed),
    ]

    /// The five status symbol keys as the one choice they make. Setting it
    /// writes only what is not the default.
    public var symbolChoice: StatusSymbolChoice {
        get {
            var choice = StatusSymbolChoice(statusSymbols.flatMap(StatusSymbols.init(rawValue:)) ?? .theme)
            for (status, key) in Self.symbolKeys {
                if let symbols = self[keyPath: key].flatMap(StatusSymbols.init(rawValue:)) {
                    choice.pick(symbols, for: status)
                }
            }
            return choice
        }
        set {
            statusSymbols = newValue.set == .theme ? nil : newValue.set.rawValue
            for (status, key) in Self.symbolKeys { self[keyPath: key] = newValue.picks[status]?.rawValue }
        }
    }
}
