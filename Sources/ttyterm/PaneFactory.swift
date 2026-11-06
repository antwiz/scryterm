import AppKit
import TTYApp
import TTYPty
import TTYSession
import TTYTheme

/// Builds terminals for new panes and tabs from the *current* theme.
///
/// A factory rather than a closure over launch-time values: a pane opened
/// after a hot reload must start with the reloaded theme, not be built with
/// the old glyphs and then rebuilt.
@MainActor
final class PaneFactory {
    /// Variable, so a settings change applies to the next pane.
    var configuration: PtyProcess.Configuration
    var columns: Int
    var rows: Int
    private(set) var theme: ResolvedTheme
    /// Held so the current typography's atlas outlives a moment with no panes
    /// using it, ready for the next one.
    private(set) var glyphs: SharedGlyphs

    init(
        configuration: PtyProcess.Configuration,
        columns: Int,
        rows: Int,
        theme: ResolvedTheme
    ) throws {
        self.configuration = configuration
        self.columns = columns
        self.rows = rows
        self.theme = theme
        self.glyphs = try SharedGlyphs.lookUp(
            for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
        )
    }

    func update(_ theme: ResolvedTheme) {
        guard let glyphs = try? SharedGlyphs.lookUp(
            for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
        ) else { return }
        self.theme = theme
        self.glyphs = glyphs
    }

    /// - Parameters:
    ///   - directory: where the program starts, when it still exists; a
    ///     pane opened from another starts where that one is.
    ///   - history: drawn into the terminal before the program's first output,
    ///     as a restored pane's scrollback is.
    func makeSession(directory: String? = nil, history: [UInt8]? = nil) throws -> TerminalSession {
        var configuration = configuration
        if let directory, Self.isDirectory(directory) { configuration.workingDirectory = directory }
        let session = try TerminalSession(
            configuration,
            size: PtySize(
                columns: columns,
                rows: rows,
                cellWidthPx: glyphs.glyphs.metrics.cellWidth,
                cellHeightPx: glyphs.glyphs.metrics.cellHeight
            ),
            history: history
        )
        // Colours go on the terminal itself, so a theme changes what "red"
        // means rather than overriding what a program chose.
        session.withTerminal { ThemeBridge.applyColors(theme, to: $0) }
        return session
    }

    func makeView(_ session: TerminalSession) throws -> TerminalView {
        try TerminalView(
            session: session,
            glyphs: glyphs,
            options: ThemeBridge.rendererOptions(for: theme)
        )
    }

    func makePane(directory: String? = nil, history: [UInt8]? = nil) throws -> TerminalView {
        try makeView(makeSession(directory: directory, history: history))
    }

    /// A directory that went away since it was saved -- an unmounted volume,
    /// a deleted checkout -- would fail the spawn, not just the chdir.
    private static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
