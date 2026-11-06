import Foundation
import TTYApp
import TTYConfig
import TTYPty
import TTYTheme

/// What the app runs with: the config file's settings, with the command
/// line's flags laid over them. Worked out in one place, so launching and
/// every later settings change agree on what wins.
struct Effective: Equatable {
    var themePath: String?
    var overrides: ThemeOverrides
    var watchTheme: Bool
    var experiments: Experiments
    var command: [String]
    var columns: Int
    var rows: Int
    var tabBarWidth: Int?
    var tabBarHeight: Int?
    var confirmsClose: Bool
    /// A `theme` setting that names nothing.
    var problems: [String] = []

    init(options: Options, settings: Settings, catalog: ThemeCatalog) {
        if let path = options.theme {
            themePath = path
        } else if let name = settings.theme {
            themePath = catalog.resolve(name)
            if themePath == nil { problems.append("no theme named '\(name)'") }
        }
        overrides = options.overrides.layered(over: settings.overrides)
        watchTheme = options.watchTheme ?? settings.themeWatch ?? true
        var experiments = options.experiments
        let configured = Experiments.parse(settings.experimental.joined(separator: ","))
        experiments.formUnion(configured.experiments)
        self.experiments = experiments
        command = !options.command.isEmpty
            ? options.command
            : settings.command.map { ["/bin/sh", "-c", $0] } ?? []
        columns = options.columns ?? settings.windowWidth ?? 96
        rows = options.rows ?? settings.windowHeight ?? 28
        tabBarWidth = settings.tabBarWidth
        tabBarHeight = settings.tabBarHeight
        confirmsClose = settings.confirmClose ?? true
    }

    var configuration: PtyProcess.Configuration {
        command.isEmpty ? .loginShell() : .init(executable: command[0], arguments: command)
    }
}
