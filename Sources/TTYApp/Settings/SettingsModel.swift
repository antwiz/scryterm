import AppKit
import Combine
import TTYAttention
import TTYConfig
import TTYTheme

/// What the settings window edits: the config file, through `Settings`.
///
/// The file is the source of truth. The window reads it,
/// writes changes back into it -- editing lines in place, so a person's
/// comments survive -- and the app applies whatever the file now says. A
/// hand edit in an editor arrives the same way, through `reload(from:)`, so
/// the window and the file can never disagree for long.
@MainActor
public final class SettingsModel: ObservableObject {
    @Published public var settings: TTYConfig.Settings {
        didSet {
            guard !isLoading, settings != oldValue else { return }
            scheduleSave()
        }
    }
    @Published public private(set) var diagnostics: [ConfigDiagnostic] = []
    @Published public private(set) var themes: [ThemeCatalog.Entry] = []
    /// Problems with the theme the settings point at, from the app.
    @Published public var themeProblems: [String] = []
    /// Whether the theme on screen has a day and a night in its file, from
    /// the app: only then is there a choice of appearance to offer.
    @Published public var themeAdapts = false
    /// Why the quick terminal's hotkey is not working, from the app.
    @Published public var hotKeyProblem: String?
    /// Whether this build can update itself. One that cannot is not offered
    /// a setting that would do nothing.
    @Published public var updatesItself = false

    public let file: URL
    public let catalog: ThemeCatalog
    /// Settings the command line gave, which win over the file until the
    /// app restarts. Shown, so a change that seems to do nothing explains
    /// itself.
    public let pinned: Set<String>
    /// Called after each save, with what was saved.
    public var onSave: ((TTYConfig.Settings, String) -> Void)?

    private var document: ConfigFile
    private var isLoading = false
    private var pendingSave: Task<Void, Never>?

    public init(file: URL, text: String?, catalog: ThemeCatalog, pinned: Set<String> = []) {
        self.file = file
        self.catalog = catalog
        self.pinned = pinned
        let document = ConfigFile(parsing: text ?? "")
        self.document = document
        var diagnostics: [ConfigDiagnostic] = []
        self.settings = Settings(document, diagnostics: &diagnostics)
        self.diagnostics = diagnostics
        refreshThemes()
    }

    /// Takes in an edit made outside the window.
    public func reload(from text: String) {
        pendingSave?.cancel()
        document = ConfigFile(parsing: text)
        var diagnostics: [ConfigDiagnostic] = []
        isLoading = true
        settings = Settings(document, diagnostics: &diagnostics)
        isLoading = false
        self.diagnostics = diagnostics
    }

    public func refreshThemes() {
        themes = catalog.entries()
    }

    /// Writes now rather than after the debounce, for a window closing.
    public func saveNow() {
        pendingSave?.cancel()
        save()
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        // A slider being dragged changes the value every frame; writing a
        // file and reloading a theme for each would stutter.
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        settings.write(into: &document)
        let text = document.text
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try text.write(to: file, atomically: true, encoding: .utf8)
        } catch {
            NSLog("could not save settings: \(error)")
            return
        }
        var diagnostics: [ConfigDiagnostic] = []
        _ = Settings(document, diagnostics: &diagnostics)
        self.diagnostics = diagnostics
        onSave?(settings, text)
    }

    // MARK: - What a companion withholds

    /// One of the two lists a companion withholds by.
    public enum CompanionList: Sendable {
        /// Commands, as words with globs.
        case commands
        /// Files, by name or path glob.
        case files

        var builtIns: [String] {
            switch self {
            case .commands: CompanionRules.builtInCommands
            case .files: CompanionRules.builtInFiles
            }
        }

        var path: WritableKeyPath<TTYConfig.Settings, [String]> {
            switch self {
            case .commands: \.companionWithhold
            case .files: \.companionSecretFiles
            }
        }
    }

    /// The rules in force for a list: the built-ins, with the file's lines
    /// added and taken away.
    public func companionRules(_ list: CompanionList) -> [String] {
        CompanionRules.applying(settings[keyPath: list.path], to: list.builtIns)
    }

    /// The rules the user added, in the order added.
    public func addedCompanionRules(_ list: CompanionList) -> [String] {
        let builtIns = Set(list.builtIns.map(CompanionRules.normalized))
        return companionRules(list).filter { !builtIns.contains(CompanionRules.normalized($0)) }
    }

    public func isWithheld(_ rule: String, in list: CompanionList) -> Bool {
        let rule = CompanionRules.normalized(rule)
        return companionRules(list).contains { CompanionRules.normalized($0) == rule }
    }

    /// Turns a built-in rule on or off. Off is a `-rule` line; on is that
    /// line gone, so a file that never chose follows the built-ins.
    public func setBuiltIn(_ rule: String, withheld: Bool, in list: CompanionList) {
        let normal = CompanionRules.normalized(rule)
        var lines = settings[keyPath: list.path].filter {
            CompanionRules.normalized($0.trimmingCharacters(in: .whitespaces).drop { $0 == "-" }.description) != normal
        }
        if !withheld { lines.append("-" + normal) }
        settings[keyPath: list.path] = lines
    }

    /// Adds a rule the user typed; a built-in they had turned off comes back.
    public func addCompanionRule(_ raw: String, to list: CompanionList) {
        let rule = CompanionRules.normalized(raw.trimmingCharacters(in: .whitespaces))
        guard !rule.isEmpty, !rule.hasPrefix("-") else { return }
        if list.builtIns.map(CompanionRules.normalized).contains(rule) {
            setBuiltIn(rule, withheld: true, in: list)
        } else if !isWithheld(rule, in: list) {
            settings[keyPath: list.path].append(rule)
        }
    }

    /// Removes a rule the user added.
    public func removeCompanionRule(_ rule: String, from list: CompanionList) {
        let normal = CompanionRules.normalized(rule)
        settings[keyPath: list.path].removeAll {
            CompanionRules.normalized($0.trimmingCharacters(in: .whitespaces)) == normal
        }
    }

    // MARK: - For the window

    /// The theme entry the settings name, if the catalog has it.
    var selectedTheme: String? {
        settings.theme.flatMap(catalog.choice)?.path
    }

    /// The half of the theme to keep to, or macOS's. The setting, unless the
    /// theme's own name says one (`cozy-night`), as an older config's may.
    var appearance: AppearanceChoice {
        get {
            switch settings.theme.flatMap(catalog.choice)?.appearance {
            case .light: .light
            case .dark: .dark
            case nil: settings.appearanceChoice
            }
        }
        set {
            var changed = settings
            // The name would win over the setting, so it stops saying.
            if let choice = changed.theme.flatMap(catalog.choice), choice.appearance != nil {
                changed.theme = catalog.settingValue(for: choice.path)
            }
            // Written out even when it is the default: this file chose, so a
            // later default must not move it.
            changed.appearance = newValue.rawValue
            settings = changed
        }
    }

    public func choose(themeAt path: String?) {
        settings.theme = path.map(catalog.settingValue(for:))
    }

    /// Every font family installed, for the tab font menu: a label need not
    /// be fixed pitch.
    static let allFamilies: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }

    /// Fixed-pitch font families installed, for the font menu. Read once:
    /// asking every family for a font is slow and the list rarely changes.
    static let monospacedFamilies: [String] = {
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.filter { family in
            guard let member = manager.availableMembers(ofFontFamily: family)?.first,
                let name = member.first as? String,
                let font = NSFont(name: name, size: 12)
            else { return false }
            return font.isFixedPitch
        }
    }()
}
