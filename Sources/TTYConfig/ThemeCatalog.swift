import Foundation
import TTYTheme

/// Where configuration lives.
public enum ConfigLocation {
    /// `$XDG_CONFIG_HOME/ttyerminal`, else `~/.config/ttyerminal`, on macOS too: one place a person already looks.
    public static func directory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: xdg).appendingPathComponent("ttyerminal")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ttyerminal")
    }

    public static func file(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        directory(environment: environment).appendingPathComponent("config")
    }
}

/// The themes a person can pick from by name.
///
/// Themes are found in folders, earlier folders winning a name: the user's
/// own `themes` beside their config, then the ones that ship. "The ones that
/// ship" is the nearest folder above the executable with themes in it, which
/// is `Contents/Resources/themes` in the app and `themes` in the checkout a
/// bare executable was built in. Asking Bundle would only answer for the app.
public struct ThemeCatalog: Sendable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public var id: String { path }
        public let path: String
        /// What it is asked for by: the file name without `.css`.
        public let name: String
        /// From `@theme`, else the name.
        public let title: String
        public let summary: String?
        public let background: ThemeColor
        public let foreground: ThemeColor
        public let palette: [ThemeColor]
    }

    public let directories: [URL]

    public init(directories: [URL]) { self.directories = directories }

    public static func standard(
        configDirectory: URL = ConfigLocation.directory(),
        executable: URL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    ) -> ThemeCatalog {
        var directories = [configDirectory.appendingPathComponent("themes")]
        var candidate = executable.deletingLastPathComponent()
        for _ in 0..<6 {
            let found = ["themes", "Resources/themes"]
                .map { candidate.appendingPathComponent($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            if let found {
                directories.append(found)
                break
            }
            candidate.deleteLastPathComponent()
        }
        return ThemeCatalog(directories: directories)
    }

    /// Every theme, by name, the first folder's winning. A theme that does
    /// not load is left out rather than listed broken.
    public func entries() -> [Entry] {
        var seen: Set<String> = []
        var found: [Entry] = []
        for directory in directories {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for file in files.sorted() where file.hasSuffix(".css") {
                let name = String(file.dropLast(4))
                guard seen.insert(name).inserted else { continue }
                let path = directory.appendingPathComponent(file).path
                guard let cascade = try? Cascade.load(contentsOf: path) else { continue }
                let theme = ResolvedTheme(cascade)
                found.append(Entry(
                    path: path, name: name, title: cascade.name ?? name, summary: cascade.description,
                    background: theme.background, foreground: theme.foreground, palette: theme.ansi
                ))
            }
        }
        return found
    }

    /// The file a `theme` setting means: a path as given (with `~`), or a
    /// name looked up in the folders. Nil when nothing matches.
    public func resolve(_ value: String) -> String? {
        if value.contains("/") || value.hasSuffix(".css") {
            let path = (value as NSString).expandingTildeInPath
            return FileManager.default.fileExists(atPath: path) ? path : nil
        }
        for directory in directories {
            let path = directory.appendingPathComponent("\(value).css").path
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }

    /// How a theme file is best written in a config: by name when the
    /// catalog would find that same file by it, else by path.
    public func settingValue(for path: String) -> String {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return resolve(name) == path ? name : path
    }
}
