import AppKit
import CoreGraphics
import ImageIO
import TTYAttention
import TTYChanges
import TTYEditor
import TTYPanes
import TTYPty
import TTYRender
import TTYSchedule
import TTYSession
import TTYTheme
import UniformTypeIdentifiers

/// A window of tabs, each a tree of panes.
///
/// Still thin: it owns the window and routes commands. How tabs are arranged
/// lives in ``TabbedPaneHost``, how panes are arranged in ``PaneContainerView``
/// and the tree beneath it.
@MainActor
public final class TerminalWindow: NSObject, NSWindowDelegate {
    public let window: NSWindow
    public let host: TabbedPaneHost

    /// The active tab's panes.
    /// The terminal tab in front, or with the dashboard in front, the tab
    /// it was opened from: what pane commands act on.
    public var panes: PaneContainerView { host.homePanes ?? firstPanes }

    /// The pane the keyboard is talking to.
    public var view: TerminalView {
        panes.focusedView ?? firstView
    }

    private let firstView: TerminalView
    private let firstPanes: PaneContainerView
    private var themeName: String

    /// Called when the window closes or the program exits, whichever is first.
    public var onClose: (() -> Void)?

    /// Whether closing a pane, tab or window with a program running in it
    /// asks first.
    public var confirmsClose = true

    /// Posts desktop notifications for this window's panes, when the app can.
    public var notifier: DesktopNotifier?

    /// Whether the title bar carries the focused pane's folder, as a proxy
    /// icon to drag or Command-click for its parents, with the path under
    /// the title. Experimental: the `window-directory` setting.
    public var showsDirectory = false {
        didSet { if showsDirectory != oldValue { updateDirectory() } }
    }

    /// Brings `pane` to the front: its window, its tab, its focus.
    @discardableResult
    public func reveal(_ pane: TerminalView) -> Bool {
        guard host.reveal(pane) else { return false }
        updateResizeIncrements()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Brings a pane forward in whichever window has it.
    static func reveal(anywhere pane: TerminalView) {
        _ = open.allObjects.contains { $0.reveal(pane) }
    }

    /// What is running anywhere in the window.
    public var runningPrograms: [String] { host.runningPrograms }

    /// - Parameter makePane: builds a terminal for a new split or tab, given
    ///   the directory of the pane it comes from, so the caller decides what a
    ///   new pane runs and where.
    public convenience init(
        title: String,
        session: TerminalSession,
        glyphs: SharedGlyphs,
        options: TerminalRenderer.Options,
        makePane: @escaping @MainActor (_ directory: String?) throws -> TerminalView
    ) throws {
        let first = try TerminalView(session: session, glyphs: glyphs, options: options)
        self.init(title: title, tree: .leaf(first), focusing: 0, makePane: makePane)
    }

    /// What kind of window holds the panes.
    public enum Kind: Sendable {
        /// A titled window like any other.
        case standard
        /// The quick terminal's: borderless, over other apps' windows, on
        /// every Space, placed and shown by ``QuickTerminal``.
        case quick
    }

    public let kind: Kind

    /// A window whose first tab is panes already running, in an arrangement:
    /// a restored session's.
    public init(
        title: String,
        tree: SplitTree<TerminalView>,
        focusing index: Int,
        kind: Kind = .standard,
        makePane: @escaping @MainActor (_ directory: String?) throws -> TerminalView
    ) {
        self.kind = kind
        // Tabs and splits share one notion of what a terminal is.
        let panes = PaneContainerView(tree: tree, focusing: index, makePane: makePane)
        let first = panes.focusedView ?? tree.leaves[0]
        self.firstView = first
        self.firstPanes = panes
        self.themeName = title
        self.host = TabbedPaneHost(first: panes, makePane: makePane)

        let size = first.fittingSize(
            columns: first.session.size.columns, rows: first.session.size.rows
        )
        switch kind {
        case .standard:
            window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
        case .quick:
            window = QuickTerminalPanel(contentRect: NSRect(origin: .zero, size: size))
        }
        window.title = title
        window.contentView = host
        host.frame = NSRect(origin: .zero, size: size)
        window.center()
        // The grid is whole cells, so a window that can be dragged to any size
        // just leaves a sliver of unused surface. Snapping to the cell size
        // keeps the padding even.
        // Only meaningful with one pane: once the window is split, a whole
        // cell in one pane is not a whole cell in another.
        window.contentResizeIncrements = first.cellSizeInPoints

        super.init()
        window.delegate = self
        window.makeFirstResponder(first)

        host.onEmpty = { [weak self] in self?.window.close() }
        host.tabBar.onNewTab = { [weak self] in self?.newTab() }
        host.onActiveChanged = { [weak self] title in
            guard let self else { return }
            // A program's own title wins; the theme's name is the fallback,
            // which is what a shell with no title integration leaves you.
            self.window.title = title ?? self.themeName
            self.updateDirectory()
        }
        host.onBeat = { [weak self] in
            self?.updateDirectory()
            self?.followAgents()
        }
        host.changesPanel.onOpen = { [weak self] root, file in self?.openChange(root: root, file: file) }
        host.historyPanel.onOpenFile = { [weak self] root, commit, file in
            self?.openCommitFile(root: root, commit: commit, file: file)
        }
        host.historyPanel.onShowCommit = { [weak self] root, commit in self?.showCommit(root: root, commit: commit) }
        host.changesPanel.files.onInsert = { [weak self] path in self?.insert(path: path) }
        host.changesPanel.files.onOpenFile = { [weak self] url in
            guard let self, self.view.opensFilesInEditor else { return false }
            return self.openFile(url)
        }
        host.ciPanel.onRunCommand = { [weak self] command, directory in self?.run(command, in: directory) }
        host.containersPanel.onRunCommand = { [weak self] command, directory in self?.run(command, in: directory) }
        host.ciPanel.onAnnounce = { [weak self] id, title, subtitle in
            self?.notifier?.announce(id: id, title: title, subtitle: subtitle)
        }
        host.onOpenPanel = { [weak self] in
            guard let self, !self.host.showsChanges else { return }
            self.togglePanel(.tree)
        }
        if kind == .standard { addFilesButton() }
        host.onAttentionChanged = { [weak self] pane, raised in
            self?.attentionChanged(raised: raised)
            self?.notifier?.attentionChanged(in: pane, raised: raised)
        }
        host.confirmClose = { [weak self] programs, close in
            self?.confirm(.tab, programs: programs, then: close)
        }
        Self.open.add(self)

        // Coming back to the window, or to the app, is looking at the pane
        // that has focus there.
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSApplication.didBecomeActiveNotification] {
            center.addObserver(
                forName: name, object: name == NSWindow.didBecomeKeyNotification ? window : nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.userReturned() }
            }
        }
        // Leaving either one is what a program with focus reporting waits for:
        // Codex keeps its notifications back until it hears the user has gone.
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            center.addObserver(
                forName: name, object: name == NSWindow.didResignKeyNotification ? window : nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.userLeft() }
            }
        }
    }

    // MARK: - Attention

    /// Moves to the pane whose alert arrived most recently.
    @discardableResult
    public func jumpToLatestAlert() -> Bool {
        let jumped = host.jumpToLatestAlert()
        if jumped { updateResizeIncrements() }
        return jumped
    }

    private func userReturned() {
        guard window.isKeyWindow, NSApp.isActive,
            let pane = window.firstResponder as? TerminalView
        else { return }
        pane.markAttentionSeen()
        pane.reportFocus(true)
    }

    private func userLeft() {
        (window.firstResponder as? TerminalView)?.reportFocus(false)
    }

    /// Every open window, for the dock's count: it is the app's, not one
    /// window's, and a window that set it alone would hide the others'.
    private static let open = NSHashTable<TerminalWindow>.weakObjects()

    private static func updateDockBadge() {
        let count = open.allObjects.reduce(0) { $0 + $1.host.alertCount }
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }

    /// The dock carries a count of panes that need the user, and bounces once
    /// for a new alert while the app is in the background. The window's
    /// subtitle says why, so the reason is readable without hunting.
    private func attentionChanged(raised: Bool) {
        Self.updateDockBadge()
        updateSubtitle()
        if raised, !NSApp.isActive {
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// What the subtitle says: an alert is worth more than where the pane
    /// is, and the path is left out when the title already says it.
    private func updateSubtitle() {
        let subtitle: String
        if let alert = host.latestAlertSummary {
            subtitle = alert
        } else if showsDirectory, let path = view.currentDirectory.map(TabDetails.abbreviate),
            path != window.title
        {
            subtitle = Untrusted.text(path, limit: 200)
        } else {
            subtitle = ""
        }
        if window.subtitle != subtitle { window.subtitle = subtitle }
    }

    /// Points the title bar's proxy icon at the focused pane's folder.
    ///
    /// The path is program text (OSC 7), but a proxy icon only shows and
    /// drags a file; nothing here opens it.
    private func updateDirectory() {
        let url = showsDirectory ? view.currentDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) } : nil
        if window.representedURL != url { window.representedURL = url }
        updateSubtitle()
    }

    // MARK: - Tabs

    public func newTab() {
        host.newTab()
        updateResizeIncrements()
    }

    public func closeTab() { host.requestCloseActiveTab() }
    public func nextTab() { host.selectNext() }
    public func previousTab() { host.selectPrevious() }
    public func selectTab(ordinal: Int) { host.selectOrdinal(ordinal) }

    // MARK: - Panes

    public func splitRight() { split(axis: .horizontal) }
    public func splitDown() { split(axis: .vertical) }

    private func split(axis: SplitTree<PaneContainerView.PaneID>.Axis) {
        panes.splitFocused(axis: axis)
        updateResizeIncrements()
    }

    /// Cell snapping only makes sense for a single pane in a single tab: a
    /// whole cell in one pane is not a whole cell in another, and a tab bar
    /// takes a non-cell slice of the window besides.
    private func updateResizeIncrements() {
        let single = host.tabCount == 1 && panes.paneCount == 1 && !host.showsChanges
        window.contentResizeIncrements =
            single
            ? view.cellSizeInPoints
            : NSSize(width: 1, height: 1)
    }

    // MARK: - Changes

    /// The panel is open with its Changes section showing.
    public var showsChanges: Bool { host.showsChanges && host.changesPanel.expanded.contains(.changes) }
    /// The panel is open with its Files section showing.
    public var showsFiles: Bool { host.showsChanges && host.changesPanel.expanded.contains(.files) }

    /// Whether the panel opens by itself while an agent runs in the
    /// window's tab, and closes when it leaves: the `changes-panel`
    /// setting.
    public var changesFollowAgents = false {
        didSet { if changesFollowAgents != oldValue { followAgents() } }
    }
    /// How much the window grew for the panel, to give back on closing. An
    /// agent's panel takes its room from the panes instead: a window that
    /// jumps wider whenever an agent starts is not the user's window.
    private var grownForChanges: CGFloat = 0
    /// The panel was opened for an agent, not by the user, so it closes
    /// when the agent goes.
    private var openedForAgent = false
    /// The user closed the panel while an agent ran; it stays closed until
    /// that agent has gone.
    private var closedDuringAgent = false

    /// Opens the panel on its map, switches it there, or closes it.
    public func toggleChanges() { togglePanel(.map) }

    /// Opens the panel on its tree, switches it there, or closes it.
    public func toggleFiles() { togglePanel(.tree) }

    public var showsDashboard: Bool { host.showsDashboard }

    /// The app's job scheduler, for the panel's Scheduled section and the
    /// New job sheet. Nil where jobs do not run, as in a test or a capture.
    public var scheduler: JobScheduler? {
        get { host.jobsPanel.scheduler }
        set {
            host.jobsPanel.scheduler = newValue
            host.jobsPanel.onEdit = { [weak self] job in self?.presentJobSheet(editing: job) }
            host.onShowJob = { [weak self] name in self?.showScheduledJobs(selecting: name) }
        }
    }

    /// Opens the New job sheet, starting in the focused pane's folder.
    public func newScheduledJob() { presentJobSheet(editing: nil) }

    /// Opens the side panel with its Scheduled section open, and a job in
    /// it selected when one is named.
    public func showScheduledJobs(selecting name: String? = nil) {
        if !showsChanges { toggleFiles() }
        host.changesPanel.expand(.jobs)
        if let name { host.jobsPanel.select(name) }
    }

    private func presentJobSheet(editing job: Job?) {
        guard let scheduler, window.attachedSheet == nil else { return }
        JobSheet.present(
            on: window, scheduler: scheduler, editing: job, folder: view.currentDirectory ?? NSHomeDirectory())
    }

    /// What the side panel knows about a pane, as JSON for `scry-ctl`: its
    /// repository's CI, its programs' ports, the container engine's
    /// containers. Nil when nothing is known yet.
    public func report(_ kind: String, for view: TerminalView) -> String? {
        var object: Any
        switch kind {
        case "ports":
            let network =
                host.runningPanel.networks.first { $0.pane.key == ObjectIdentifier(view) }?.network
                ?? PaneNetwork.read(root: view.session.process.pid, output: view.recentText())
            object = [
                "servers": network.servers.map { server in
                    [
                        "label": server.label, "port": server.port, "url": server.url?.absoluteString as Any,
                        "connections": server.connections, "starting": server.starting, "devServer": server.isDevServer,
                    ] as [String: Any]
                },
                "localhost": network.localPeers.map { ["port": $0.port, "count": $0.count] },
                "conflict": network.conflict as Any,
            ]
        case "ci":
            guard let status = host.ciPanel.status, let repository = host.ciPanel.repository,
                let directory = view.currentDirectory, host.ciPanel.mood(forDirectory: directory) != nil
            else { return nil }
            object = [
                "repository": repository.root, "branch": repository.branch as Any, "commit": status.commit,
                "state": status.state?.rawValue as Any,
                "problem": status.problem.map { CIView.describe($0) } as Any,
                "pipelines": status.pipelines.map { pipeline in
                    [
                        "name": pipeline.name, "state": pipeline.state.rawValue,
                        "url": pipeline.url?.absoluteString as Any,
                        "jobs": pipeline.jobs.map { ["name": $0.name, "state": $0.state.rawValue] },
                    ] as [String: Any]
                },
                "review": status.review.map { ["number": $0.number, "title": $0.title] } as Any,
            ]
        case "containers":
            guard let snapshot = host.containersPanel.snapshot else { return nil }
            object = [
                "engine": snapshot.engine.name,
                "containers": snapshot.containers.map { container in
                    [
                        "name": container.name, "service": container.service as Any,
                        "project": container.project as Any,
                        "state": container.state.rawValue, "health": container.health?.rawValue as Any,
                        "ports": container.ports.map(\.host),
                    ] as [String: Any]
                },
            ]
        default:
            return nil
        }
        object = Self.withoutNulls(object)
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Optionals that were nil arrive as `Optional<Any>.none`, which JSON
    /// cannot hold; they are left out instead.
    private static func withoutNulls(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.compactMapValues { item -> Any? in
                if case Optional<Any>.none = item as Any? { return nil }
                let mirror = Mirror(reflecting: item)
                if mirror.displayStyle == .optional, mirror.children.isEmpty { return nil }
                return withoutNulls(mirror.displayStyle == .optional ? mirror.children.first!.value : item)
            }
        }
        if let array = value as? [Any] { return array.map(withoutNulls) }
        return value
    }

    /// Which of the side panel's integrations run: the `ci`, `ports` and
    /// `containers` settings.
    public func setIntegrations(ci: Bool, ports: Bool, containers: Bool) {
        host.ciPanel.isEnabled = ci
        host.runningPanel.isEnabled = ports
        host.containersPanel.isEnabled = containers
    }

    /// Opens the dashboard tab, or brings it forward; from the dashboard,
    /// goes back to the tab it was opened from.
    public func toggleDashboard() {
        host.toggleDashboard()
        updateResizeIncrements()
    }

    /// Opens the focused pane's dev server, or the tab's only one, in the
    /// browser. False when there is none to open.
    @discardableResult
    public func openDevServer() -> Bool {
        guard let view = panes.focusedView else { return false }
        let tab = panes.tree.leaves.compactMap { panes.view(for: $0) }
        guard let url = host.runningPanel.devServerURL(for: view, among: tab), case .open = Links.opening(url) else {
            return false
        }
        NSWorkspace.shared.open(url)
        return true
    }

    /// One panel of sections: a command whose section is collapsed, or
    /// that last asked for the other one, opens its section; asked again,
    /// it closes the panel. The window grows to make room where the screen
    /// has it, so opening the panel does not cost the panes their width,
    /// and gives it back on closing.
    private func togglePanel(_ mode: ChangesView.Mode) {
        let section: ChangesView.Section = mode == .tree ? .files : .changes
        if host.showsChanges, host.changesPanel.mode != mode || !host.changesPanel.expanded.contains(section) {
            host.changesPanel.mode = mode
            host.changesPanel.expand(section)
            return
        }
        let opening = !host.showsChanges
        if opening { host.changesPanel.mode = mode }
        openedForAgent = false
        if !opening, agentRunning { closedDuringAgent = true }
        grownForChanges = resize(opening: opening, width: ChangesView.width, grown: grownForChanges) {
            host.showsChanges = opening
        }
        panelButton?.state = host.showsChanges ? .on : .off
    }

    /// Grows the window by up to `width` for a panel opening, or gives back
    /// what it grew for one closing; returns what it grew by now.
    private func resize(opening: Bool, width: CGFloat, grown: CGFloat, apply: () -> Void) -> CGFloat {
        var frame = window.frame
        var nowGrown: CGFloat = 0
        if let screen = window.screen?.visibleFrame, !window.styleMask.contains(.fullScreen) {
            if opening {
                let room = screen.maxX - frame.maxX
                let grow = min(width, max(0, room) + max(0, frame.minX - screen.minX))
                frame.size.width += grow
                nowGrown = grow
                if frame.maxX > screen.maxX { frame.origin.x = screen.maxX - frame.width }
            } else {
                frame.size.width = max(window.minSize.width, frame.width - grown)
            }
        }
        apply()
        window.setFrame(frame, display: true, animate: false)
        updateResizeIncrements()
        return nowGrown
    }

    // MARK: - Files

    private var panelButton: NSButton?

    /// The panel's button, at the right of the title bar: a titlebar
    /// accessory, so it sits where the system puts a window's own controls
    /// and costs the panes nothing.
    private func addFilesButton() {
        let image =
            NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Files")
            ?? NSImage(named: NSImage.folderName)!
        let button = NSButton(image: image, target: self, action: #selector(filesButtonPressed(_:)))
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.setButtonType(.pushOnPushOff)
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = "Show or hide files (⌘B)"
        button.setAccessibilityLabel("Files")
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: 28))
        button.frame = NSRect(x: 4, y: 2, width: 24, height: 24)
        button.autoresizingMask = [.minYMargin, .maxYMargin]
        holder.addSubview(button)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
        panelButton = button
    }

    @objc private func filesButtonPressed(_ sender: NSButton) {
        // The button opens and closes the panel in whichever view it was.
        togglePanel(host.showsChanges ? host.changesPanel.mode : .tree)
    }

    /// Types a path from the viewer into the focused pane, quoted, with a
    /// space after it and no return: it lands on the command line for the
    /// user to finish, as a file dropped on Terminal does. A path with a
    /// control character is not typed at all.
    func insert(path: String) {
        guard !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return }
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "' "
        _ = try? view.session.paste(quoted)
        window.makeFirstResponder(view)
    }

    /// Whether a coding agent has shown itself in any pane of the tab on
    /// screen -- any, not the focused one, or opening its diff in a split
    /// would close the panel the diff was opened from.
    private var agentRunning: Bool {
        panes.terminalViews.contains { $0.attention.agent != nil }
    }

    /// Opens the panel when an agent appears and closes it when the agent
    /// goes, if it was opened for one. Called on the beat.
    func followAgents() {
        let running = changesFollowAgents && agentRunning
        if running {
            guard !host.showsChanges, !closedDuringAgent else { return }
            host.showsChanges = true
            openedForAgent = true
            panelButton?.state = .on
            updateResizeIncrements()
        } else {
            closedDuringAgent = false
            guard openedForAgent else { return }
            openedForAgent = false
            if host.showsChanges {
                host.showsChanges = false
                panelButton?.state = .off
                updateResizeIncrements()
            }
        }
    }

    /// Shows a changed file's diff in a new split beside the focused pane,
    /// typed into its shell so it is plain what ran and the pager is the
    /// user's own. A name with a control character is not typed at all:
    /// a newline in it would run whatever followed.
    /// Opens a changed file from the panel in the editor, at its first
    /// change, with the changed lines tinted: the change read in the file
    /// it belongs to. A file that is gone, or not text, has nothing to open,
    /// and its diff runs in a split instead.
    func openChange(root: String, file: FileChange) {
        let url = URL(fileURLWithPath: root).appendingPathComponent(file.path)
        if file.status != .deleted, !file.isBinary {
            let line = file.hunks.map { max(1, $0.newStart) }.min()
            if openFile(url, at: line.map { FileLocation(path: url.path, line: $0) }) { return }
        }
        openDiff(root: root, file: file)
    }

    /// Opens a file from a commit in the editor, with the lines that commit
    /// wrote picked out in the file as it is now. A file the commit deleted,
    /// or one gone since, has nothing to open: the commit's change to it is
    /// shown in a split.
    func openCommitFile(root: String, commit: Commit, file: FileChange) {
        let url = URL(fileURLWithPath: root).appendingPathComponent(file.path)
        if file.status != .deleted, !file.isBinary, FileManager.default.fileExists(atPath: url.path),
            openFile(url), let editor = panes.focusedEditor
        {
            editor.pick(commit)
            return
        }
        guard GitChanges.isCommitHash(commit.hash) else { return }
        let unsafe = { (text: String) in text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f } }
        guard !unsafe(root), !unsafe(file.path) else { return }
        run("git -C \(Self.quoted(root)) show \(commit.hash) -- \(Self.quoted(file.path))", in: root)
    }

    /// A whole commit, as a diff typed into a split.
    func showCommit(root: String, commit: Commit) {
        guard GitChanges.isCommitHash(commit.hash) else { return }
        guard !root.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return }
        run("git -C \(Self.quoted(root)) show --stat --patch \(commit.hash)", in: root)
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func openDiff(root: String, file: FileChange) {
        let unsafe = { (text: String) in text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f } }
        guard !unsafe(root), !unsafe(file.path) else { return }
        func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let command =
            file.status == .untracked
            ? "git -C \(quoted(root)) diff --no-index -- /dev/null \(quoted(file.path))"
            : "git -C \(quoted(root)) diff HEAD -- \(quoted(file.path))"
        guard panes.splitFocused(axis: .horizontal, directory: root), let view = panes.focusedView else { return }
        updateResizeIncrements()
        view.send(afterPrompt: command)
    }

    /// Runs a command the side panel built -- a CI log, a container's logs
    /// -- in a new split at a directory, typed into its shell so it is
    /// plain what ran. The panel quotes what it puts in; a directory with a
    /// control character is refused here, as the diff's is.
    func run(_ command: String, in directory: String) {
        guard !directory.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }),
            !command.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        else { return }
        guard panes.splitFocused(axis: .horizontal, directory: directory), let view = panes.focusedView else { return }
        updateResizeIncrements()
        view.send(afterPrompt: command)
    }

    /// Every open file in the window with edits not yet saved.
    public var unsavedEditors: [EditorView] { host.allPanes.flatMap(\.unsavedEditors) }

    /// Opens a file in an editor beside the focused pane. False when it is
    /// not a text file the editor can show.
    @discardableResult
    public func openFile(_ url: URL, at location: FileLocation? = nil) -> Bool {
        let opened = panes.openFile(url, at: location, beside: panes.focusedView)
        if opened { updateResizeIncrements() }
        return opened
    }

    /// Closes the focused pane, and the tab with it when it was the last one.
    public func closeFocusedPane() {
        // An editor asks about its own unsaved edits; no program runs in it.
        if panes.focusedEditor != nil {
            panes.closeFocused()
            return
        }
        let running = view.runningProgram.map { [$0] } ?? []
        confirm(.pane, programs: running) { [weak self] in self?.panes.closeFocused() }
    }

    private func confirm(
        _ target: CloseConfirmation.Target,
        programs: [String],
        then close: @escaping @MainActor () -> Void
    ) {
        CloseConfirmation.ask(closing: target, programs: confirmsClose ? programs : [], in: window, then: close)
    }

    public func moveFocus(_ direction: SplitTree<PaneContainerView.PaneID>.Direction) {
        panes.moveFocus(direction)
    }

    public func cycleFocus(reversed: Bool = false) { panes.cycleFocus(reversed: reversed) }

    /// Writes a PNG of the window's panes, laid out as they are on screen.
    ///
    /// Each pane draws itself through the renderer and is composited at its
    /// own frame, so this needs no screen-recording permission and shows the
    /// arrangement rather than one surface.
    public func capturePNG(to path: String) throws {
        let scale = window.backingScaleFactor
        let size = CGSize(
            width: host.bounds.width * scale, height: host.bounds.height * scale
        )
        guard size.width > 0, size.height > 0,
            let context = CGContext(
                data: nil,
                width: Int(size.width), height: Int(size.height),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
            )
        else { throw TerminalView.CaptureError.couldNotWrite(path) }

        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))

        /// The host is flipped and CGContext is not, so a subview's y is
        /// measured from the bottom here.
        func flipped(_ frame: CGRect) -> CGRect {
            CGRect(
                x: frame.minX * scale,
                y: (host.bounds.height - frame.maxY) * scale,
                width: frame.width * scale,
                height: frame.height * scale
            )
        }

        // The tab bar draws with CoreGraphics, so it can be cached into a
        // bitmap. The panes cannot: they are Metal-backed, and only the
        // renderer knows how to produce their pixels.
        let panes = self.panes
        if !host.tabBar.isHidden, host.tabBar.bounds.width > 0,
            let rep = host.tabBar.bitmapImageRepForCachingDisplay(in: host.tabBar.bounds)
        {
            host.tabBar.cacheDisplay(in: host.tabBar.bounds, to: rep)
            if let image = rep.cgImage {
                context.draw(image, in: flipped(host.tabBar.frame))
            }
        }

        for leaf in panes.tree.leaves {
            guard let view = panes.view(for: leaf) else { continue }
            let image = try view.captureImage()
            // Unfocused panes are dimmed with the view's alpha, which the
            // renderer never sees -- so the capture has to apply it, or it
            // would show every pane equally lit and disagree with the screen.
            context.setAlpha(view.alphaValue)
            // A pane's frame is relative to its container, which itself sits
            // below or beside the bar.
            let frame = view.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
            context.draw(image, in: flipped(frame))
        }
        // An editor is AppKit through and through; it draws itself.
        for editor in panes.editorViews {
            guard let rep = editor.bitmapImageRepForCachingDisplay(in: editor.bounds) else { continue }
            editor.cacheDisplay(in: editor.bounds, to: rep)
            guard let image = rep.cgImage else { continue }
            context.setAlpha(editor.alphaValue)
            context.draw(image, in: flipped(editor.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)))
        }
        context.setAlpha(1)

        // Attention rings, like the focus ring, are AppKit overlays the
        // renderer never sees.
        for ring in panes.visibleAttentionRings {
            guard let rep = ring.bitmapImageRepForCachingDisplay(in: ring.bounds) else { continue }
            ring.cacheDisplay(in: ring.bounds, to: rep)
            if let image = rep.cgImage {
                let frame = ring.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
                context.draw(image, in: flipped(frame))
            }
        }

        if let ring = panes.visibleFocusRing,
            let rep = ring.bitmapImageRepForCachingDisplay(in: ring.bounds)
        {
            ring.cacheDisplay(in: ring.bounds, to: rep)
            if let image = rep.cgImage {
                let frame = ring.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY)
                context.draw(image, in: flipped(frame))
            }
        }

        // Sprites are overlays too: each pane's, then the window's. A tab's
        // live inside the bar and were cached with it. Dividers draw their
        // own colour and ornament, and the window's frame goes over all of
        // it but the window's sprite.
        var overlays =
            (panes.visibleDividers + panes.visibleDirectoryBars + panes.visibleStatusStrips
            + panes.visibleSprites).map {
                ($0, $0.frame.offsetBy(dx: panes.frame.minX, dy: panes.frame.minY))
            }
        // A find bar lives inside its pane, which the renderer drew without it.
        for leaf in panes.tree.leaves {
            guard let pane = panes.view(for: leaf) else { continue }
            if let bar = pane.findBar { overlays.append((bar, host.convert(bar.frame, from: pane))) }
            // So is a recap card, for the moment it is up.
            if let card = pane.recapCard { overlays.append((card, host.convert(card.frame, from: pane))) }
        }
        for panel in [host.changesPanel] as [NSView] where !panel.isHidden && panel.superview != nil {
            overlays.append((panel, panel.frame))
        }
        if !host.ornamentFrame.isHidden { overlays.append((host.ornamentFrame, host.ornamentFrame.frame)) }
        if !host.windowSprite.isHidden { overlays.append((host.windowSprite, host.windowSprite.frame)) }
        if !host.speechBubble.isHidden { overlays.append((host.speechBubble, host.speechBubble.frame)) }
        if let palette = host.palette { overlays.append((palette, palette.frame)) }
        if !host.activityCard.isHidden { overlays.append((host.activityCard, host.activityCard.frame)) }
        for (overlay, frame) in overlays where overlay.bounds.width > 0 {
            guard let rep = overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds) else { continue }
            overlay.cacheDisplay(in: overlay.bounds, to: rep)
            if let image = rep.cgImage { context.draw(image, in: flipped(frame)) }
        }

        guard let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: path) as CFURL,
                UTType.png.identifier as CFString, 1, nil
            )
        else { throw TerminalView.CaptureError.couldNotWrite(path) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TerminalView.CaptureError.couldNotWrite(path)
        }
    }

    public func apply(_ theme: ResolvedTheme) {
        themeName = theme.name
        host.apply(theme)
        window.title = host.activeTitle ?? theme.name
        updateResizeIncrements()
    }

    public func show() {
        window.makeKeyAndOrderFront(nil)
    }

    /// The close button and Cmd-W on the last pane both arrive here; a
    /// confirmed close goes round again with nothing left to ask about.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard closeConfirmed || UnsavedEdits.resolve(unsavedEditors) else { return false }
        guard confirmsClose, !closeConfirmed, !runningPrograms.isEmpty else { return true }
        confirm(.window, programs: runningPrograms) { [weak self] in
            self?.closeConfirmed = true
            self?.window.performClose(nil)
        }
        return false
    }

    private var closeConfirmed = false

    public func windowWillClose(_ notification: Notification) {
        for panes in host.allPanes {
            for leaf in panes.tree.leaves {
                panes.view(for: leaf)?.session.terminate()
            }
        }
        Self.open.remove(self)
        Self.updateDockBadge()
        onClose?()
    }
}
