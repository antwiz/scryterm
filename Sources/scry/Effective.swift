import Foundation
import TTYApp
import TTYAttention
import TTYConfig
import TTYPty
import TTYSession
import TTYTheme

/// What the app runs with: the config file's settings, with the command
/// line's flags laid over them. Worked out in one place, so launching and
/// every later settings change agree on what wins.
struct Effective: Equatable {
    var themePath: String?
    /// The half shown of a theme that has a day and a night.
    var appearance: ThemeAppearance
    var overrides: ThemeOverrides
    var watchTheme: Bool
    /// Whether themes' sprites are drawn. Off unless asked for: the cast is
    /// set aside while the app's attention goes to what agents change.
    var sprites: Bool
    /// The `command` setting: what every pane runs instead of a login shell.
    var command: [String]
    /// What the app was launched with. Only the first pane runs it; panes
    /// opened later get the shell, so a new pane is a place to type. Given
    /// to every pane, a program that opens panes -- an agent using
    /// `scry-ctl` -- starts itself again in each one, and each of those does
    /// the same.
    var launchCommand: [String]
    var columns: Int
    var rows: Int
    /// Where the tabs go; nil leaves it to the theme.
    var tabBarPosition: TabBarStyle.Position?
    /// Whether a tab is lit by how its agent stands.
    var tabLight: Bool
    var tabTrail: TabbedPaneHost.Trail
    /// Whether each agent has a creature of its own, not a square.
    var agentEmblems: Bool
    var tabBarWidth: Int?
    var tabBarHeight: Int?
    /// Whether a tab names its folder after its name, dimmed.
    var tabFolder: Bool
    /// The state marks to draw over the theme's.
    var statusSymbols: StatusSymbolChoice
    var confirmsClose: Bool
    /// A bar of each pane's directory, above it unless the file says
    /// otherwise, and the focused pane's folder in the title bar.
    var directoryBar: DirectoryBarPlacement
    var windowDirectory: Bool
    /// Whether the changes panel opens by itself while an agent runs.
    var changesFollowAgents: Bool
    /// Which of the side panel's integrations run at all.
    var ci: Bool
    var ports: Bool
    var containers: Bool
    /// Whether scheduled jobs exist at all. Off unless asked for: while it
    /// is off nothing shows them and nothing runs.
    var scheduledJobs: Bool
    /// Whether a password prompt keeps other programs off the keyboard.
    var secureKeyboardEntry: Bool
    /// Whether to look for a new version by itself; nil when the file does
    /// not say, and the user is still to be asked.
    var updateChecks: Bool?
    var desktopNotifications: Bool
    /// Whether a Cmd-clicked file opens in the editor beside its pane.
    var opensFilesInEditor: Bool
    /// Whether coming back to a pane shows what was missed there.
    var recaps: Bool
    var restoreSession: Bool
    var restoreScrollback: Bool
    /// What a restored pane does about the agent that was running in it.
    var resumeAgents: ResumeAgents
    /// Bytes of history a new pane may keep.
    var scrollbackLimit: Int
    /// The global hotkey for the quick terminal, as written; nil for none.
    var quickTerminalHotKey: String?
    var themeRules: [ThemeRule]
    /// What a companion pane withholds: the built-in rules, with the
    /// settings' lines added and taken away.
    var companionRules: CompanionRules
    /// Who may drive the app through `scry-ctl`.
    var control: Control
    enum Control: String { case panes, all, off }
    /// The shipped integration scripts, when the login shell should load them.
    var shellIntegration: URL?
    /// A `theme` setting that names nothing.
    var problems: [String] = []

    /// - Parameter system: macOS's appearance, used when the settings ask
    ///   to follow it.
    init(options: Options, settings: Settings, catalog: ThemeCatalog, system: ThemeAppearance) {
        var half: ThemeAppearance?
        if let path = options.theme {
            let choice = catalog.choice(path)
            themePath = choice?.path ?? path
            half = choice?.appearance
        } else if let name = settings.theme {
            let choice = catalog.choice(name)
            themePath = choice?.path
            half = choice?.appearance
            if themePath == nil { problems.append("no theme named '\(name)'") }
        } else {
            // With nothing chosen, the shipped default rather than the bare
            // built-in look, which is a fallback for a missing theme folder.
            themePath = catalog.resolve("scry")
        }
        // A name that says which half is more particular than the setting.
        appearance = options.appearance ?? half ?? settings.appearanceChoice.half(system: system)
        overrides = options.overrides.layered(over: settings.overrides)
        watchTheme = options.watchTheme ?? settings.themeWatch ?? true
        sprites = settings.sprites ?? false
        command = settings.command.map { ["/bin/sh", "-c", $0] } ?? []
        launchCommand = options.command
        columns = options.columns ?? settings.windowWidth ?? 96
        rows = options.rows ?? settings.windowHeight ?? 28
        tabBarPosition = settings.tabBarPosition.flatMap(TabBarStyle.Position.init(rawValue:))
        tabLight = settings.tabLight ?? true
        tabTrail = settings.tabTrail.flatMap(TabbedPaneHost.Trail.init(rawValue:)) ?? .expanded
        agentEmblems = settings.agentMarks != "squares"
        tabBarWidth = settings.tabBarWidth
        tabBarHeight = settings.tabBarHeight
        tabFolder = settings.tabFolder ?? false
        statusSymbols = settings.symbolChoice
        confirmsClose = settings.confirmClose ?? true
        directoryBar = settings.directoryBar.flatMap(DirectoryBarPlacement.init(rawValue:)) ?? .top
        windowDirectory = settings.windowDirectory ?? false
        changesFollowAgents = settings.changesPanel != "manual"
        ci = settings.ci != "off"
        ports = settings.ports != "off"
        containers = settings.containers != "off"
        scheduledJobs = settings.scheduledJobs ?? false
        secureKeyboardEntry = settings.secureKeyboardEntry ?? true
        updateChecks = settings.updateChecks
        desktopNotifications = settings.desktopNotifications ?? true
        opensFilesInEditor = settings.fileLinks != "system"
        recaps = settings.recaps ?? true
        restoreSession = settings.restoreSession ?? true
        restoreScrollback = settings.restoreScrollback ?? true
        resumeAgents = settings.resumeAgents.flatMap(ResumeAgents.init(rawValue:)) ?? .type
        scrollbackLimit = settings.scrollbackLimitBytes ?? TerminalSession.defaultScrollbackLimit
        quickTerminalHotKey = settings.quickTerminalHotKey
        themeRules = settings.themeRules
        companionRules = CompanionRules(
            commandLines: settings.companionWithhold, fileLines: settings.companionSecretFiles)
        control = settings.control.flatMap(Control.init(rawValue:)) ?? .panes
        shellIntegration =
            settings.shellIntegration ?? true
            ? ShippedResources.directory("shell-integration") : nil
    }

    var configuration: PtyProcess.Configuration {
        // A command of the user's choosing runs as given; only the login
        // shell gets the integration.
        guard command.isEmpty else { return .init(executable: command[0], arguments: command) }
        guard let shellIntegration else { return .loginShell() }
        return ShellIntegration.apply(to: .loginShell(), resources: shellIntegration)
    }

    /// What the first pane runs instead of `configuration`, if anything.
    var launchConfiguration: PtyProcess.Configuration? {
        launchCommand.first.map { .init(executable: $0, arguments: launchCommand) }
    }
}
