import AppKit
import TTYApp
import TTYAttention
import TTYControl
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
    var scrollbackLimit: Int
    var opensFilesInEditor = true
    var showsRecaps = true
    var companionRules = CompanionRules()
    private(set) var theme: ResolvedTheme
    /// Held so the current typography's atlas outlives a moment with no panes
    /// using it, ready for the next one.
    private(set) var glyphs: SharedGlyphs

    init(
        configuration: PtyProcess.Configuration,
        columns: Int,
        rows: Int,
        scrollbackLimit: Int,
        theme: ResolvedTheme
    ) throws {
        self.configuration = configuration
        self.columns = columns
        self.rows = rows
        self.scrollbackLimit = scrollbackLimit
        self.theme = theme
        self.glyphs = try SharedGlyphs.lookUp(
            for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
        )
    }

    func update(_ theme: ResolvedTheme) {
        guard
            let glyphs = try? SharedGlyphs.lookUp(
                for: theme, displayScale: NSScreen.main?.backingScaleFactor ?? 2
            )
        else { return }
        self.theme = theme
        self.glyphs = glyphs
    }

    /// - Parameters:
    ///   - directory: where the program starts, when it still exists; a
    ///     pane opened from another starts where that one is.
    ///   - history: drawn into the terminal before the program's first output,
    ///     as a restored pane's scrollback is.
    /// The app's control socket, told to every pane so `scry-ctl` in it
    /// reaches this app; nil when there is none.
    var controlSocket: String?
    private var nextPaneID = 1
    /// Where `scry-ctl` is: beside this executable, in the app bundle and
    /// in a build folder alike.
    private let toolFolder: String? = {
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent().path,
            FileManager.default.isExecutableFile(atPath: folder + "/scry-ctl")
        else { return nil }
        return folder
    }()

    /// - Parameter program: run instead of the configured shell -- the
    ///   command the app was launched with, for its first pane.
    func makeSession(
        directory: String? = nil, history: [UInt8]? = nil, id: String? = nil,
        program: PtyProcess.Configuration? = nil
    ) throws -> TerminalSession {
        var configuration = program ?? configuration
        if let directory, Self.isDirectory(directory) { configuration.workingDirectory = directory }
        if let controlSocket, let id {
            configuration.environment[ControlSocket.socketVariable] = controlSocket
            configuration.environment[ControlSocket.paneVariable] = id
        }
        // On the end of PATH, which a login shell's path_helper keeps: the
        // tool is there to be found, never to shadow anything.
        if let toolFolder {
            let path =
                configuration.environment["PATH"] ?? ProcessInfo.processInfo.environment["PATH"]
                ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            if !path.split(separator: ":").contains(Substring(toolFolder)) {
                configuration.environment["PATH"] = path + ":" + toolFolder
            }
        }
        let session = try TerminalSession(
            configuration,
            size: PtySize(
                columns: columns,
                rows: rows,
                // The cell as drawn, magnified for pixel art, which is the
                // unit the mouse's pixel reports use too.
                cellWidthPx: glyphs.glyphs.metrics.cellWidth * max(1, theme.pixel.scale),
                cellHeightPx: glyphs.glyphs.metrics.cellHeight * max(1, theme.pixel.scale)
            ),
            history: history,
            scrollbackLimit: scrollbackLimit,
            // Colours go on the terminal itself, so a theme changes what
            // "red" means rather than overriding what a program chose.
            configure: { [theme] in ThemeBridge.applyColors(theme, to: $0) }
        )
        return session
    }

    func makeView(_ session: TerminalSession) throws -> TerminalView {
        try TerminalView(
            session: session,
            glyphs: glyphs,
            options: ThemeBridge.rendererOptions(for: theme)
        )
    }

    /// A pane for onboarding's preview: the current theme and typography on
    /// a script. It has no number, so the control socket cannot reach it and
    /// the user's first pane is still pane 1.
    func makePreviewPane(_ program: PtyProcess.Configuration) throws -> TerminalView {
        try makeView(makeSession(program: program))
    }

    /// A pane, numbered for the control socket: ids are never reused while
    /// the app runs, so a script holding one cannot reach a different pane.
    func makePane(
        directory: String? = nil, history: [UInt8]? = nil, program: PtyProcess.Configuration? = nil
    ) throws -> TerminalView {
        let id = String(nextPaneID)
        nextPaneID += 1
        let view = try makeView(makeSession(directory: directory, history: history, id: id, program: program))
        view.controlID = id
        view.opensFilesInEditor = opensFilesInEditor
        view.showsRecaps = showsRecaps
        view.companionRules = companionRules
        return view
    }

    /// A directory that went away since it was saved -- an unmounted volume,
    /// a deleted checkout -- would fail the spawn, not just the chdir.
    private static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
