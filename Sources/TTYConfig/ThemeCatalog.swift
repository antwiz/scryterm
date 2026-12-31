import Foundation
import TTYTheme

/// Where configuration lives.
public enum ConfigLocation {
    /// `$XDG_CONFIG_HOME/scry`, else `~/.config/scry`, on macOS too: one
    /// place a person already looks.
    ///
    /// Scry was called Spritty, and a folder of that name is used while no
    /// `scry` folder exists, so a config written before the rename keeps
    /// applying instead of silently reverting to the defaults.
    ///
    /// A nightly has a folder of its own (``BuildChannel``).
    public static func directory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        channel: BuildChannel = .current
    ) -> URL {
        let parent: URL
        if let xdg = environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            parent = URL(fileURLWithPath: xdg)
        } else {
            parent = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        }
        guard channel == .standard else {
            return parent.appendingPathComponent(channel.folderName("scry"), isDirectory: true)
        }
        return PreviousName.folder(in: parent, named: "scry")
    }

    public static func file(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        directory(environment: environment).appendingPathComponent("config")
    }
}

/// The project's name before it was Scry.
public enum PreviousName {
    public static let folderName = "spritty"

    /// `parent/name`, unless only the folder under the previous name exists.
    public static func folder(in parent: URL, named name: String) -> URL {
        let current = parent.appendingPathComponent(name, isDirectory: true)
        let previous = parent.appendingPathComponent(folderName, isDirectory: true)
        let manager = FileManager.default
        if !manager.fileExists(atPath: current.path), manager.fileExists(atPath: previous.path) {
            return previous
        }
        return current
    }
}

/// What a theme's name means: a file, and the half of it to keep to if the
/// name says one.
public struct ThemeChoice: Sendable, Hashable {
    public let path: String
    /// From a `-day` or `-night` on the name; nil follows the window.
    public let appearance: ThemeAppearance?

    public init(path: String, appearance: ThemeAppearance? = nil) {
        self.path = path
        self.appearance = appearance
    }
}

/// The themes a person can pick from by name.
///
/// Themes are found in folders, earlier folders winning a name: the user's
/// own `themes` beside their config, then the ones that ship
/// (``ShippedResources``).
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
        /// The page by day, for a file that holds both; the colours above
        /// are then the night's. Nil for a theme with one page.
        public let day: Page?
    }

    /// A theme's colours in one appearance, as the gallery shows them.
    public struct Page: Sendable, Equatable {
        public let background: ThemeColor
        public let foreground: ThemeColor
        public let palette: [ThemeColor]

        init(_ theme: ResolvedTheme) {
            background = theme.background
            foreground = theme.foreground
            palette = theme.ansi
        }
    }

    public let directories: [URL]

    public init(directories: [URL]) { self.directories = directories }

    public static func standard(
        configDirectory: URL = ConfigLocation.directory(),
        executable: URL = ShippedResources.executable
    ) -> ThemeCatalog {
        let mine = configDirectory.appendingPathComponent("themes")
        let shipped = ShippedResources.directory("themes", executable: executable)
        return ThemeCatalog(directories: [mine] + (shipped.map { [$0] } ?? []))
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
                found.append(
                    Entry(
                        path: path, name: name, title: cascade.name ?? name, summary: cascade.description,
                        background: theme.background, foreground: theme.foreground, palette: theme.ansi,
                        day: cascade.counterpart.map { Page(ResolvedTheme($0)) }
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

    /// What a `theme` setting or a rule means. Beyond ``resolve(_:)``, the
    /// name of a theme that has a day and a night can end in `-day` or
    /// `-night` to keep to that half, whatever macOS shows: a rule may want
    /// one, and the halves were files of those names before a theme could
    /// hold both, which configs still say. A real file of the name wins.
    public func choice(_ value: String) -> ThemeChoice? {
        if let path = resolve(value) { return ThemeChoice(path: path) }
        let ending = value.hasSuffix(".css") ? ".css" : ""
        let name = value.dropLast(ending.count)
        for (suffix, appearance) in [("-day", ThemeAppearance.light), ("-night", .dark)] where name.hasSuffix(suffix) {
            guard let path = resolve(name.dropLast(suffix.count) + ending),
                let cascade = try? Cascade.load(contentsOf: path), cascade.adapts
            else { return nil }
            return ThemeChoice(path: path, appearance: appearance)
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
