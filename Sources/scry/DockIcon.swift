import AppKit
import TTYTheme

/// The app's icon in the Dock, by day and by night, as the window is.
///
/// The bundle has one icon, the night's, because macOS reads it without
/// running the app; the day's is a second file beside it. An icon set here
/// lasts only while the app runs, so the Dock goes back to the night's when
/// it quits.
@MainActor
enum DockIcon {
    /// The icon to put over the bundle's own, or nil to leave that one. Nil by
    /// day as well for a build with no bundle round it, which has no icons.
    nonisolated static func file(for page: ThemeAppearance, in resources: URL?) -> URL? {
        guard page == .light, let file = resources?.appendingPathComponent("AppIconDay.icns"),
            FileManager.default.fileExists(atPath: file.path)
        else { return nil }
        return file
    }

    static func show(_ page: ThemeAppearance, in resources: URL? = Bundle.main.resourceURL) {
        NSApp.applicationIconImage = file(for: page, in: resources).flatMap(NSImage.init(contentsOf:))
    }
}
