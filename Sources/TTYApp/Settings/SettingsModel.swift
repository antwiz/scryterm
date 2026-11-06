import AppKit
import Combine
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
    /// Why the quick terminal's hotkey is not working, from the app.
    @Published public var hotKeyProblem: String?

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

    // MARK: - For the window

    /// The theme entry the settings name, if the catalog has it.
    var selectedTheme: String? {
        settings.theme.flatMap(catalog.resolve)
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
