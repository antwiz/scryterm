import AppKit
import TTYConfig
import TTYSchedule
import TTYTheme

/// The screens of onboarding, in order. One decision each.
public enum OnboardingStep: Int, CaseIterable, Sendable {
    case welcome, theme, font, status, shortcuts

    public init?(name: String) {
        guard let step = Self.allCases.first(where: { "\($0)" == name }) else { return nil }
        self = step
    }

    var next: OnboardingStep? { OnboardingStep(rawValue: rawValue + 1) }
    var previous: OnboardingStep? { OnboardingStep(rawValue: rawValue - 1) }
}

/// Where onboarding is, and what it changes.
///
/// It has no settings of its own: each choice goes into ``SettingsModel``,
/// so it is in the config file and on screen by the time the next is made,
/// and leaving at any point keeps what was chosen so far.
@MainActor
final class OnboardingModel: ObservableObject {
    @Published private(set) var step: OnboardingStep
    /// Which way the last move went, so a screen arrives from the side it
    /// is on.
    @Published private(set) var forward = true
    @Published var look: OnboardingLook
    /// The controls are fading out ahead of the window.
    @Published var isLeaving = false

    let settings: SettingsModel
    /// Themes worth choosing between here, the default first. The other
    /// shipped ones are variants that differ only in sprites, which are off,
    /// or a theme made for rules rather than for a window; Settings and the
    /// palette list every one.
    let themes: [ThemeCatalog.Entry]
    static let offeredThemes = ["scry", "cozy", "cyberpunk", "fantasy"]
    /// Agents installed here that Scry follows with nothing set up.
    let agents: [String]
    static let followedAgents = [("claude", "Claude Code"), ("codex", "Codex"), ("pi", "pi")]

    /// Called with each move, once `step` has changed.
    var onMove: (() -> Void)?
    var onFinish: (() -> Void)?

    init(
        settings: SettingsModel, theme: ResolvedTheme, step: OnboardingStep = .welcome,
        locate: (String) -> String? = { Agent.locate($0) }
    ) {
        self.settings = settings
        self.step = step
        look = OnboardingLook(theme)
        themes = Self.offeredThemes.compactMap { name in settings.themes.first { $0.name == name } }
        agents = Self.followedAgents.filter { locate($0.0) != nil }.map(\.1)
        readTypography()
        readMarks(of: theme)
    }

    // MARK: - Moving

    func go(to destination: OnboardingStep) {
        guard destination != step, !isLeaving else { return }
        forward = destination.rawValue > step.rawValue
        step = destination
        onMove?()
    }

    /// The next screen, or out of the last one.
    func advance() {
        if let next = step.next { go(to: next) } else { finish() }
    }

    func back() {
        if let previous = step.previous { go(to: previous) }
    }

    func finish() {
        guard !isLeaving else { return }
        onFinish?()
    }

    // MARK: - Choices

    /// Changes a setting, and saves at once: the debounce is for sliders,
    /// and here the preview answers the click.
    func change(_ edit: (SettingsModel) -> Void) {
        let before = settings.settings
        edit(settings)
        guard settings.settings != before else { return }
        settings.saveNow()
    }

    /// The theme on screen: the one chosen, or the default until one is.
    var selectedTheme: String? { settings.selectedTheme ?? settings.catalog.resolve("scry") }

    func choose(_ theme: ThemeCatalog.Entry) {
        guard theme.path != selectedTheme else { return }
        change { $0.choose(themeAt: theme.path) }
        readTypography()
    }

    /// The font and size the theme asks for, which the font screen offers
    /// first and measures the user's size against.
    @Published private(set) var themeFont: String?
    @Published private(set) var themeSize: Double = 13

    private func readTypography() {
        guard let path = selectedTheme, let cascade = try? Cascade.load(contentsOf: path) else { return }
        let theme = ResolvedTheme(cascade)
        themeFont = theme.fontFamily
        themeSize = theme.fontSize
    }

    static let sizes: ClosedRange<Double> = 9...24

    var fontSize: Double { settings.settings.fontSize ?? themeSize }

    /// Back at the theme's own size nothing is written, so a theme chosen
    /// later brings its own.
    func setFontSize(_ size: Double) {
        let size = min(max(size, Self.sizes.lowerBound), Self.sizes.upperBound)
        change { $0.settings.fontSize = size == themeSize ? nil : size }
    }

    /// Coding fonts people install, best known first. A handful are offered
    /// by name; the rest of the Mac's fixed-pitch fonts are in a menu.
    static let knownFonts = [
        "SF Mono", "JetBrains Mono", "Fira Code", "Berkeley Mono", "Cascadia Code", "IBM Plex Mono", "Geist Mono",
        "Commit Mono", "Hack", "Source Code Pro", "Iosevka", "Menlo", "Monaco", "Courier New",
    ]

    /// Up to `limit` installed fonts, never the theme's own, which has its
    /// own row; and always the one in use.
    func offeredFonts(installed: [String], limit: Int = 4) -> [String] {
        let have = Set(installed)
        var offered = Array(Self.knownFonts.filter { have.contains($0) && $0 != themeFont }.prefix(limit))
        if let chosen = settings.settings.fontFamily, !offered.contains(chosen) {
            if offered.count == limit { offered.removeLast() }
            offered.append(chosen)
        }
        return offered
    }

    /// The theme's own marks, which are one of the choices.
    @Published private(set) var themeIcons: ThemeIcons?

    /// Takes up what the theme on screen brings to the status screen.
    func readMarks(of theme: ResolvedTheme) { themeIcons = ThemeIcons(theme.icons) }

    var symbols: StatusSymbolChoice {
        get { settings.settings.symbolChoice }
        set { change { $0.settings.symbolChoice = newValue } }
    }

    static let quickTerminalKey = "ctrl+grave"

    var quickTerminal: Bool {
        get { settings.settings.quickTerminalHotKey != nil }
        set {
            change { $0.settings.quickTerminalHotKey = newValue ? Self.quickTerminalKey : nil }
        }
    }
}
