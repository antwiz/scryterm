import AppKit
import TTYAttention
import TTYChanges
import TTYPanes
import TTYSchedule
import TTYTheme

/// A window's tabs: a bar, and one pane tree per tab.
///
/// Each tab keeps its own ``PaneContainerView`` alive while hidden, so
/// switching back finds the splits, scrollback and running programs exactly as
/// they were. Tearing a tab's views down and rebuilding them would be cheaper
/// in memory and wrong in every way that matters.
@MainActor
public final class TabbedPaneHost: NSView {
    public struct TabID: Hashable, Sendable {
        private let raw = UUID()
        public init() {}
    }

    private struct Tab {
        let id: TabID
        /// The tab's panes; nil for the dashboard, which shows the side
        /// panel's sections laid out wide instead of terminals.
        let panes: PaneContainerView?
        /// What the program last called itself, if anything.
        var title: String?
        /// The tab whose program opened this one through the control
        /// socket, drawn above it with this one indented beneath. Weak, so
        /// a closed opener leaves a plain tab.
        weak var opener: PaneContainerView?
        /// Whether its details are open under its name in a sidebar.
        var isExpanded = false
        var isDashboard: Bool { panes == nil }
    }

    private var tabs: [Tab] = []
    private var activeIndex = 0
    public var activeTabIndex: Int { activeIndex }
    var tabIDs: [TabID] { tabs.map(\.id) }
    func tabID(at index: Int) -> TabID? { tabs.indices.contains(index) ? tabs[index].id : nil }
    /// Branches for the activity card, kept apart from the bar's so the two
    /// never race each other's cache lifetimes.
    var activityBranches = BranchCache()
    /// Exposed so a window capture can include it.
    public let tabBar = TabBarView()
    private(set) var theme: ResolvedTheme?

    private let makePane: @MainActor (_ directory: String?) throws -> TerminalView

    /// Called when the last tab closes.
    public var onEmpty: (() -> Void)?
    /// A pane in some tab was split, by a menu, a button or a program.
    var onSplit: (() -> Void)?
    /// Called when the active tab or its title changes, so a window can
    /// retitle itself.
    public var onActiveChanged: ((String?) -> Void)?

    /// Called when attention changes anywhere in any tab. `raised` is true
    /// for a new alert worth more than a badge.
    public var onAttentionChanged: ((_ pane: TerminalView, _ raised: Bool) -> Void)?

    /// Where the user wants the tabs, instead of where the theme puts them.
    public var tabBarPosition: TabBarStyle.Position? {
        didSet {
            guard tabBarPosition != oldValue else { return }
            tabBar.style = tabStyle
            dismissHoveredActivity()
            needsLayout = true
            layoutContents()
            tabBar.needsLayout = true
        }
    }

    /// The theme's tab bar, where the user wants it. Everything that lays
    /// the bar out reads this, never the theme's own.
    var tabStyle: TabBarStyle {
        let style = theme?.tabs ?? .init()
        return tabBarPosition.map(style.placed(at:)) ?? style
    }

    /// The bar's size as the user set it, instead of the theme's: by axis,
    /// because a theme can move the bar, and a sidebar's width means nothing
    /// as a height. Nil leaves it to the theme.
    public var tabBarWidth: Int? {
        didSet { needsLayout = true }
    }
    public var tabBarHeight: Int? {
        didSet { needsLayout = true }
    }

    /// Where every tab's panes show their directory bar, if anywhere.
    public var directoryBar: DirectoryBarPlacement = .off {
        didSet { for tab in tabs { tab.panes?.directoryBar = directoryBar } }
    }

    /// Called on the title timer's beat, for what else polls on it: a
    /// directory changes without telling anyone.
    public var onBeat: (() -> Void)?
    /// Asked to show a job in the side panel's Scheduled section, or the
    /// section alone for nil: a click on a job under the tabs with no run
    /// open.
    var onShowJob: ((String?) -> Void)?

    /// The panel beside the panes: the focused pane's repository -- or its
    /// folder, outside one -- as a tree with each change lit where it
    /// happened, or as a map of what changed.
    public let changesPanel = ChangesView()

    /// Whether the panel is open. It takes its width from the panes, which
    /// reflow; it is the user's to open, so that is expected.
    public var showsChanges = false {
        didSet {
            guard showsChanges != oldValue else { return }
            changesPanel.isActive = showsChanges
            if showsChanges { followFocusedPane() }
            layoutContents()
        }
    }

    /// The panel's CI section. It follows the focused pane's repository on
    /// the beat even while the panel is closed -- a few small reads of
    /// `.git` -- so the directory bar's mark and a failure notice arrive.
    let ciPanel = CIView()
    /// The panel's Running section: every pane's servers and connections.
    let runningPanel = RunningView()
    /// The panel's Containers section: the engine's containers and images.
    let containersPanel = ContainersView()
    /// The panel's Scheduled section: the app's jobs and their runs.
    let jobsPanel = JobsView()
    /// The panel's History section: the repository's commits.
    let historyPanel = HistoryView()
    /// The panel's Worktrees section: the repository's checkouts and who is
    /// in each.
    let worktreesPanel = WorktreesView()
    /// Repository roots by directory, for following CI with the panel shut.
    var repositoryRoots: [String: String?] = [:]

    /// Repository roots as FSEvents and the panel's tree spell them.
    var realRoots: [String: String] = [:]

    /// The terminal tab the dashboard was opened from and goes back to.
    private var homeTabStorage: TabID?

    /// Asked to open the side panel, as its button does.
    var onOpenPanel: (() -> Void)?
    /// Called when a section of the side panel becomes a pane, or stops
    /// being one.
    var onSectionsMoved: (() -> Void)?

    /// Shows a file in the panel's tree, opening the panel if it is shut.
    func showFile(_ path: String) {
        if !showsChanges, !showsDashboard, changesPanel.separated[.files] == nil { onOpenPanel?() }
        followFocusedPane()
        changesPanel.expand(.files)
        changesPanel.files.show(path)
    }

    /// Points the panel at the focused pane's directory.
    func followFocusedPane() {
        // The dashboard has no pane of its own: it follows the tab it was
        // opened from.
        let directory = homePanes?.focusedView?.currentDirectory
        followIntegrations(directory: directory)
        guard showsChanges || showsDashboard || !changesPanel.separated.isEmpty else { return }
        changesPanel.follow(directory: directory)
    }
    /// Called when a drag of the bar's edge ends, or a double click resets it:
    /// whether the size is a width, and the size. The drag itself moves the
    /// bar; this is so the result can go where settings live.
    public var onTabBarResized: ((_ isWidth: Bool, _ size: Int?) -> Void)?

    /// The grab along the bar's edge, which is invisible: the seam is already
    /// drawn there, and the cursor says the rest.
    private let barEdge = TabBarEdgeView()

    /// - Parameter makePane: builds a terminal for a new tab or split, given
    ///   the directory of the pane it comes from.
    public init(
        first: PaneContainerView,
        makePane: @escaping @MainActor (_ directory: String?) throws -> TerminalView
    ) {
        self.makePane = makePane
        super.init(frame: .zero)

        addSubview(tabBar)
        adopt(first)

        barEdge.onDrag = { [weak self] point in self?.dragTabBarEdge(to: point) }
        barEdge.onEnd = { [weak self] in self?.reportTabBarSize() }
        barEdge.onReset = { [weak self] in self?.resetTabBarSize() }

        tabBar.onSelect = { [weak self] index in
            self?.dismissHoveredActivity()
            self?.frontBeforePress = self?.tabID(at: self?.activeIndex ?? 0)
            self?.select(index)
        }
        tabBar.onDrag = { [weak self] index, point in self?.dragTab(index, from: point) }
        tabBar.onHover = { [weak self] index in self?.hoverTab(index) }
        activityCard.onHover = { [weak self] inside in self?.hoverActivityCard(inside) }
        activityCard.onPick = { [weak self] index in self?.pickActivityPane(index) }
        activityCard.isHidden = true
        tabBar.onClose = { [weak self] index in self?.requestClose(tabAt: index) }
        tabBar.onToggleExpanded = { [weak self] index in self?.toggleExpanded(tabAt: index) }
        tabBar.onSelectJob = { [weak self] name in self?.selectJob(name) }
        wireFooter()
        tabBar.spriteFacts = { [weak self] index in
            guard let self, self.tabs.indices.contains(index), let panes = self.tabs[index].panes else { return [:] }
            return TabDetails.facts(for: panes.focusedView, in: panes)
        }
        windowSprite.facts = { [weak self] in
            guard let panes = self?.activePanes else { return [:] }
            return TabDetails.facts(for: panes.focusedView, in: panes)
        }
        speechBubble.isHidden = true
        changesPanel.controller.onChanged = { [weak self] root, paths, at in
            guard let self else { return }
            AgentWork.shared.record(paths, in: self.realRoot(root), at: at)
        }
        changesPanel.onChanges = { [weak self] in self?.refreshFilesLight() }
        changesPanel.onSeparate = { [weak self] pane, start, picture in
            self?.place(pane, from: start, picture: picture)
        }
        changesPanel.onReveal = { [weak self] pane in self?.reveal(pane) }
        changesPanel.onPutBack = { [weak self] in self?.sectionsMoved() }
        changesPanel.onDragSection = { [weak self] section, point in self?.dragSection(section, from: point) }
        changesPanel.install(ciPanel, as: .ci)
        changesPanel.install(runningPanel, as: .running)
        changesPanel.install(containersPanel, as: .containers)
        changesPanel.install(jobsPanel, as: .jobs)
        changesPanel.install(historyPanel, as: .history)
        changesPanel.install(worktreesPanel, as: .worktrees)
        worktreesPanel.occupants = { [weak self] in self?.occupants() ?? [:] }
        worktreesPanel.onReveal = { TerminalWindow.reveal(anywhere: $0) }
        worktreesPanel.onOpenTab = { [weak self] root in _ = self?.openTab(directory: root) }
        runningPanel.containerForPort = { [weak self] port in self?.containersPanel.container(publishing: port) }
        runningPanel.panes = { [weak self] in self?.runningPanes() ?? [] }
        ciPanel.agentForPush = { [weak self] root in self?.agentWorking(in: root) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override var isFlipped: Bool { true }

    public var tabCount: Int { tabs.count }
    public var activePanes: PaneContainerView? {
        tabs.indices.contains(activeIndex) ? tabs[activeIndex].panes : nil
    }
    public var activeTitle: String? {
        tabs.indices.contains(activeIndex) ? tabs[activeIndex].title : nil
    }
    /// Every tab's panes, for a window that needs to shut them all down.
    public var allPanes: [PaneContainerView] { tabs.compactMap(\.panes) }

    /// The panes of the tab at a position in the bar; nil for the dashboard.
    func panes(atTab index: Int) -> PaneContainerView? {
        tabs.indices.contains(index) ? tabs[index].panes : nil
    }

    /// The terminal tab the user was last in: what pane commands act on
    /// and what the dashboard follows while it is in front.
    public var homePanes: PaneContainerView? {
        if let active = activePanes { return active }
        if let home = homeTab, let tab = tabs.first(where: { $0.id == home }) { return tab.panes }
        return tabs.lazy.compactMap(\.panes).first
    }
    private var homeTab: TabID? {
        get { homeTabStorage }
        set { homeTabStorage = newValue }
    }

    /// Whether the dashboard tab is the one in front.
    public var showsDashboard: Bool { tabs.indices.contains(activeIndex) && tabs[activeIndex].isDashboard }

    /// What is running in any tab, for asking before closing the window.
    public var runningPrograms: [String] { tabs.compactMap(\.panes).flatMap(\.runningPrograms) }

    /// Opens the dashboard as a tab beside the one in front, or brings it
    /// forward if the window has one already: one per window, since it
    /// shows the window's own panel.
    public func openDashboard() {
        if let index = tabs.firstIndex(where: \.isDashboard) { return select(index) }
        let at = min(activeIndex + 1, tabs.count)
        tabs.insert(Tab(id: TabID(), panes: nil, title: nil), at: at)
        select(at)
    }

    /// The dashboard in front closes back to the tab it was opened from;
    /// otherwise it opens.
    public func toggleDashboard() {
        guard showsDashboard else { return openDashboard() }
        if let home = homeTab, let index = tabs.firstIndex(where: { $0.id == home }) {
            select(index)
        } else if let index = tabs.firstIndex(where: { !$0.isDashboard }) {
            select(index)
        }
    }

    // MARK: - Tabs

    private func adopt(_ panes: PaneContainerView, openedFrom opener: PaneContainerView? = nil) {
        let id = TabID()
        // A child goes after its opener and any children it has already,
        // so a tab's children read as a group under it.
        var at = tabs.count
        if let opener, let parent = tabs.firstIndex(where: { $0.panes === opener }) {
            at = parent + 1
            while at < tabs.count, tabs[at].opener === opener { at += 1 }
        }
        tabs.insert(Tab(id: id, panes: panes, title: nil, opener: opener), at: at)
        // Inserted before the tab in front, which must stay in front.
        if at <= activeIndex, tabs.count > 1 { activeIndex += 1 }
        addSubview(panes)

        panes.onEmpty = { [weak self] in
            guard let self, let index = self.tabs.firstIndex(where: { $0.id == id })
            else { return }
            self.closeTab(at: index)
        }
        panes.onFocusChanged = { [weak self] _ in
            self?.refreshTitles()
            self?.homeWindowSprite()
            self?.refreshActivity()
        }
        panes.onSplit = { [weak self] in self?.onSplit?() }
        panes.onDragPane = { [weak self, weak panes] pane, point in
            guard let self, let panes else { return }
            self.dragPane(pane, in: panes, from: point)
        }
        panes.onLayout = { [weak self] in
            self?.homeWindowSprite()
            self?.refreshDrag()
            // A split or a closed pane changes the card's list.
            self?.refreshActivity()
        }
        panes.ciMood = { [weak self] directory in self?.ciPanel.mood(forDirectory: directory) }
        panes.devLink = { [weak self] view in
            guard let server = self?.runningPanel.primary(for: view), let url = server.url, !server.starting else {
                return nil
            }
            return (server.port, url)
        }
        panes.onShowFile = { [weak self] path in self?.showFile(path) }
        panes.onRevealPane = { TerminalWindow.reveal(anywhere: $0) }
        panes.onCompanionChanged = { [weak self] in self?.updateBar() }
        panes.onMoveToNewTab = { [weak self, weak panes] view in
            guard let self, let panes else { return }
            self.move(view, from: panes)
        }
        panes.onAttentionChanged = { [weak self] pane, raised in
            NotificationCenter.default.post(name: TerminalView.attentionDidChange, object: pane)
            self?.updateBar()
            self?.onAttentionChanged?(pane, raised)
        }
    }

    /// Opens a tab where the focused pane is, and selects it.
    @discardableResult
    public func newTab() -> Bool { openTab() != nil }

    /// Opens a tab, in `directory` or where the focused pane is, and returns
    /// its pane. Unselected, it opens behind the tab in front: what a script
    /// starting work in the background wants.
    ///
    /// `opener` is the pane whose program asked for the tab; the new tab
    /// goes under that pane's tab in the bar.
    @discardableResult
    public func openTab(
        directory: String? = nil, select selecting: Bool = true, openedBy opener: TerminalView? = nil
    ) -> TerminalView? {
        do {
            let first = try makePane(directory ?? homePanes?.focusedView?.currentDirectory)
            let parent = opener.flatMap { opener in tabs.compactMap(\.panes).first { $0.contains(opener) } }
            addTab(PaneContainerView(first: first, makePane: makePane), select: selecting, openedFrom: parent)
            return first
        } catch {
            NSLog("could not open a tab: \(error)")
            return nil
        }
    }

    /// Adds a tab of panes already running, as a restored session does.
    /// Gives `view` a tab of its own, after the one it leaves and behind it,
    /// with its program still running.
    func move(_ view: TerminalView, from panes: PaneContainerView) {
        guard let moved = panes.detach(view) else { return }
        addTab(
            PaneContainerView(tree: .leaf(moved), focusing: 0, makePane: makePane), select: false,
            openedFrom: panes)
        updateBar()
    }

    // MARK: - Combining tabs

    /// The drag in progress, and the tab that was in front before the press
    /// that may become one.
    var drag: PaneDrag?
    var frontBeforePress: TabID?

    func tabID(of panes: PaneContainerView) -> TabID? { tabs.first { $0.panes === panes }?.id }
    func index(of tab: TabID) -> Int? { tabs.firstIndex { $0.id == tab } }
    func panes(of tab: TabID) -> PaneContainerView? { tabs.first { $0.id == tab }?.panes }

    /// Moves every pane of one tab into another, on one side of `pane` or of
    /// everything in it, and brings that tab forward. The first tab goes.
    @discardableResult
    func combine(
        _ source: TabID, into target: TabID, beside pane: PaneContainerView.PaneID? = nil,
        toward side: SplitTree<PaneContainerView.PaneID>.Direction = .right
    ) -> Bool {
        guard source != target, let from = panes(of: source), let into = panes(of: target),
            let index = index(of: source)
        else { return false }
        let contents = from.takeAll()
        // What the tab opened goes on under the one it is now part of.
        for index in tabs.indices where tabs[index].opener === from {
            tabs[index].opener = tabs[index].id == target ? nil : into
        }
        _ = remove(at: index)
        from.removeFromSuperview()
        return receive(contents, in: target, beside: pane, toward: side)
    }

    /// Moves one pane to another tab, or elsewhere in its own.
    @discardableResult
    func move(
        _ pane: PaneContainerView.PaneID, from source: TabID, to target: TabID,
        beside other: PaneContainerView.PaneID? = nil,
        toward side: SplitTree<PaneContainerView.PaneID>.Direction = .right
    ) -> Bool {
        guard let from = panes(of: source) else { return false }
        if source == target {
            guard let other else { return false }
            from.move(pane, beside: other, toward: side)
            return true
        }
        guard panes(of: target) != nil else { return false }
        // The last pane takes its tab with it.
        guard let contents = from.take(pane) else {
            return combine(source, into: target, beside: other, toward: side)
        }
        return receive(contents, in: target, beside: other, toward: side)
    }

    private func receive(
        _ contents: PaneContainerView.Contents, in target: TabID, beside pane: PaneContainerView.PaneID?,
        toward side: SplitTree<PaneContainerView.PaneID>.Direction
    ) -> Bool {
        guard let index = index(of: target), let into = tabs[index].panes else { return false }
        into.add(contents, beside: pane, toward: side)
        select(index)
        onSplit?()
        return true
    }

    /// Gives a pane a tab of its own, in front, at the end of the bar.
    @discardableResult
    func moveToNewTab(_ pane: PaneContainerView.PaneID, from source: TabID) -> Bool {
        guard let from = panes(of: source), let view = from.view(for: pane), from.detach(view) != nil else {
            return false
        }
        addTab(PaneContainerView(tree: .leaf(view), focusing: 0, makePane: makePane))
        onSplit?()
        return true
    }

    public func addTab(tree: SplitTree<TerminalView>, focusing index: Int, select selecting: Bool = true) {
        addTab(PaneContainerView(tree: tree, focusing: index, makePane: makePane), select: selecting)
    }

    private func addTab(
        _ panes: PaneContainerView, select selecting: Bool = true, openedFrom opener: PaneContainerView? = nil
    ) {
        if let theme { panes.apply(theme) }
        panes.directoryBar = directoryBar
        adopt(panes, openedFrom: opener)
        if selecting, let index = tabs.firstIndex(where: { $0.panes === panes }) {
            select(index)
        } else {
            panes.isHidden = true
            needsLayout = true
        }
    }

    /// Every tab's arrangement, and which tab is active: what a saved
    /// session needs.
    public var arrangement: (tabs: [PaneContainerView], active: Int) {
        // The dashboard holds nothing to restore: a session is its terminals.
        let terminals = tabs.compactMap(\.panes)
        let home = homePanes.flatMap { home in terminals.firstIndex { $0 === home } } ?? 0
        return (
            terminals, showsDashboard ? home : tabs[..<min(activeIndex, tabs.count)].filter { !$0.isDashboard }.count
        )
    }

    public func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }

        let wasInFront = index == activeIndex
        let tab = remove(at: index)
        if let panes = tab.panes {
            // Detach first: the container reports emptiness as it tears
            // down, and that callback would otherwise close this tab twice.
            panes.onEmpty = nil
            panes.putSectionsBack()
            for leaf in panes.tree.leaves {
                panes.view(for: leaf)?.session.terminate()
            }
            panes.removeFromSuperview()
        }
        carryOn(without: tab, at: index, wasInFront: wasInFront)
    }

    /// Lets a tab go as it is, splits, open files and running programs, for
    /// a window of its own. The panel's sections stay: they are this
    /// window's. Nil for the only one: it has its window already.
    func release(_ id: TabID) -> PaneContainerView? {
        guard allPanes.count > 1, let index = index(of: id), let panes = tabs[index].panes, panes.focusedView != nil
        else { return nil }
        panes.putSectionsBack()
        let wasInFront = index == activeIndex
        let tab = remove(at: index)
        panes.onEmpty = nil
        panes.removeFromSuperview()
        panes.isHidden = false
        carryOn(without: tab, at: index, wasInFront: wasInFront)
        return panes
    }

    private func remove(at index: Int) -> Tab {
        let tab = tabs.remove(at: index)
        // Before anything else is told: the tab in front stays in front.
        if index < activeIndex { activeIndex -= 1 }
        return tab
    }

    private func carryOn(without tab: Tab, at index: Int, wasInFront: Bool) {
        // A window of only a dashboard has nothing left to show.
        guard tabs.contains(where: { !$0.isDashboard }) else {
            tabs.removeAll()
            onEmpty?()
            return
        }
        // Closing a tab behind the one in front -- its shell exited, a job's
        // run was tidied away, its button was clicked -- must not move the
        // keyboard: what is being typed would land in another shell.
        guard wasInFront else {
            refreshTitles()
            updateBar()
            needsLayout = true
            layoutContents()
            refreshActivity()
            return
        }
        if tab.isDashboard, let home = homeTab, let back = tabs.firstIndex(where: { $0.id == home }) {
            return select(back)
        }
        guard !tabs.isEmpty else {
            onEmpty?()
            return
        }
        select(min(index, tabs.count - 1))
    }

    public func closeActiveTab() { closeTab(at: activeIndex) }

    /// Asked before a tab closes at the user's request, with what is running
    /// in it; calls `close` to go ahead. Nil closes without asking.
    public var confirmClose: ((_ programs: [String], _ close: @escaping @MainActor () -> Void) -> Void)?

    /// Closes a tab the user asked to close -- from the menu or the tab's own
    /// button -- once `confirmClose` agrees.
    public func requestClose(tabAt index: Int) {
        guard tabs.indices.contains(index) else { return }
        guard let confirmClose else { return closeTab(at: index) }
        // By identity: other tabs can close while the question is open.
        let id = tabs[index].id
        guard let panes = tabs[index].panes else { return closeTab(at: index) }
        guard UnsavedEdits.resolve(panes.unsavedEditors) else { return }
        confirmClose(panes.runningPrograms) { [weak self] in
            guard let self, let current = self.tabs.firstIndex(where: { $0.id == id }) else { return }
            self.closeTab(at: current)
        }
    }

    public func requestCloseActiveTab() { requestClose(tabAt: activeIndex) }

    public func select(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeIndex = index
        for (position, tab) in tabs.enumerated() {
            tab.panes?.isHidden = position != index
        }
        if let panes = tabs[index].panes {
            homeTab = tabs[index].id
            if let focused = panes.focusedResponder { window?.makeFirstResponder(focused) }
        } else {
            // The dashboard takes no keys of its own; menus still reach it.
            window?.makeFirstResponder(nil)
        }
        refreshTitles()
        // Even when no title changed, the *active* one did.
        onActiveChanged?(activeTitle)
        needsLayout = true
        layoutContents()
        // A pinned card follows the tab in front, so stepping through tabs
        // with it open reads each one in turn.
        refreshActivity()
    }

    public func selectNext() {
        guard !tabs.isEmpty else { return }
        select((activeIndex + 1) % tabs.count)
    }

    public func selectPrevious() {
        guard !tabs.isEmpty else { return }
        select((activeIndex - 1 + tabs.count) % tabs.count)
    }

    /// Selects by position, as Cmd-1 through Cmd-9 do. Out of range is
    /// ignored rather than clamped: Cmd-5 with three tabs means nothing.
    public func selectOrdinal(_ ordinal: Int) {
        guard tabs.indices.contains(ordinal - 1) else { return }
        select(ordinal - 1)
    }

    // MARK: - Titles

    /// Re-reads each tab's title from its focused terminal.
    ///
    /// Polled rather than pushed: a title arrives as an OSC the terminal
    /// absorbs silently, and a callback per change would fire on every prompt
    /// redraw in every pane. Reading a handful of strings once a second costs
    /// nothing by comparison.
    @discardableResult
    public func refreshTitles() -> Bool {
        var changed = false
        for index in tabs.indices {
            let title = tabs[index].panes?.focusedView?.session.withTerminal { $0.title }
            if tabs[index].title != title {
                tabs[index].title = title
                changed = true
            }
        }
        if changed {
            updateBar()
            onActiveChanged?(activeTitle)
        }
        return changed
    }

    /// Starts polling titles. Stopped automatically when the view goes away.
    private var titleTimer: Timer?

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        titleTimer?.invalidate()
        guard window != nil else {
            titleTimer = nil
            return
        }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshTitles()
                self?.pollActivity()
                AgentWork.shared.tick()
                // Directories and branches change without telling anyone.
                self?.updateBar()
                self?.activePanes?.refreshDirectoryBars()
                self?.followFocusedPane()
                self?.runningPanel.tick(linksWanted: self?.directoryBar != .off)
                self?.onBeat?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        titleTimer = timer
    }

    // No deinit: a Timer is not Sendable so a nonisolated deinit cannot touch
    // it. The timer holds only a weak reference and is invalidated when the
    // view leaves its window, which is the moment that actually matters.

    private var branches = BranchCache()

    func updateBar() {
        let lines = tabStyle.lines
        let palette = ChangesView.Palette(theme ?? .defaults)
        let now = ProcessInfo.processInfo.systemUptime
        let updated = tabs.enumerated().map { index, tab in
            guard let panes = tab.panes else { return dashboardTab(isActive: index == activeIndex) }
            let details = TabDetails.gather(lines, panes: panes, branches: &branches)
            let agents = tabAgents(in: panes, palette)
            let directory = panes.focusedView?.currentDirectory.map(TabDetails.abbreviate)
            let title = TabDetails.title(tab.title, directory: details[.directory] ?? directory) ?? "Tab \(index + 1)"
            let folder = directory.map { $0 == "~" || $0 == "/" ? $0 : ($0 as NSString).lastPathComponent }
            return TabBarView.Tab(
                title: title,
                isActive: index == activeIndex,
                attention: panes.attentionLevel,
                progress: panes.attentionProgress,
                details: details,
                mood: SpriteMood(panes.mood),
                agents: agents,
                companion: panes.companion.map { companion in
                    TabBarView.CompanionSwatch(
                        colour: panes.companionColour, paused: companion.agentInCompanion != nil,
                        lit: companion.companionJustRead)
                },
                folder: showsTabFolder ? folder.map { Untrusted.text($0, limit: 60) } : nil,
                depth: tab.opener.map { opener in tabs.contains { $0.panes === opener } } == true ? 1 : 0,
                rows: Self.rows(in: panes),
                canExpand: canExpand(tabAt: index),
                expansion: canExpand(tabAt: index) && tab.isExpanded
                    ? TabActivity.gather(title: title, panes: panes, branches: &activityBranches)
                        .details(now: now, marks: palette, trails: tabTrail != .off) : nil,
                trail: tabTrail == .always && !agents.isEmpty
                    ? ActivityTrail.bars(panes.terminalViews.map(\.trail), now: now) : [],
                isLit: lightsTabs
            )
        }
        windowSprite.mood = SpriteMood(.mostPressing(tabs.compactMap(\.panes).map(\.mood)))
        windowSprite.progress = activePanes?.attentionProgress?.fraction
        homeWindowSprite()
        // Assigning redraws the bar; on the one-second beat nothing has
        // usually changed, and an unchanged bar should cost nothing.
        if updated != tabBar.tabs { tabBar.tabs = updated }
        // On the beat as well, so a countdown moves and a paused job dims
        // within a second; the bar redraws only when a line changed.
        tabBar.jobs = Self.scheduledJobs(jobsPanel.scheduler, at: Date())
        refreshActivity()
        // An agent starting or ending its turn shows or hides its mark.
        refreshFilesLight()
    }

    /// What a tab's programs started beneath themselves: each pane's
    /// subagents while they run, then each pane another pane's program
    /// opened, named for what runs in it. All of it is program text.
    static func rows(in panes: PaneContainerView) -> [TabBarView.Row] {
        var rows: [TabBarView.Row] = []
        var opened: [TabBarView.Row] = []
        for leaf in panes.tree.leaves {
            guard let view = panes.view(for: leaf) else { continue }
            for task in view.attention.subtasks {
                let name = Untrusted.text(task.name, limit: 60)
                rows.append(
                    .init(
                        .subagent, name: name.isEmpty ? "subagent" : name,
                        mood: task.state == .blocked ? .waiting : .working))
            }
            if view.openedBy != nil {
                // The command the shell reported, never the foreground
                // process: that is a system call per pane per beat.
                let what = view.attention.runningCommand.flatMap { $0.isEmpty ? nil : $0 } ?? view.attention.lastCommand
                opened.append(
                    .init(.pane, name: Untrusted.text(what ?? "shell", limit: 60), mood: view.attention.mood))
            }
        }
        return rows + opened
    }

    /// Whether a tab has details to open: only down a side, where there is
    /// room under a name, and not the dashboard, which has no panes.
    public func canExpand(tabAt index: Int) -> Bool {
        tabStyle.isVertical && tabs.indices.contains(index) && !tabs[index].isDashboard
    }

    /// Whether a tab's details are open. Kept while the bar runs across,
    /// where they are not shown, so turning it back finds them as they were.
    public func isExpanded(tabAt index: Int) -> Bool {
        tabs.indices.contains(index) && tabs[index].isExpanded
    }

    func isExpanded(_ panes: PaneContainerView) -> Bool {
        tabs.first { $0.panes === panes }?.isExpanded == true
    }

    /// Opens a tab's details under its name, or closes them.
    public func toggleExpanded(tabAt index: Int) {
        guard tabs.indices.contains(index), !tabs[index].isDashboard else { return }
        tabs[index].isExpanded.toggle()
        // The card says what the tab now shows.
        dismissHoveredActivity()
        updateBar()
    }

    /// Whether a tab with an agent is lit by how the agent stands.
    public var lightsTabs = true {
        didSet { if lightsTabs != oldValue { updateBar() } }
    }

    /// Where a sidebar shows how an agent's last minutes went.
    public enum Trail: String, Sendable { case expanded, always, off }
    public var tabTrail = Trail.expanded {
        didSet { if tabTrail != oldValue { updateBar() } }
    }

    /// Whether each tab names its folder after its name, dimmed.
    public var showsTabFolder = false {
        didSet { if showsTabFolder != oldValue { updateBar() } }
    }

    /// The dashboard's entry in the bar: named for the repository it shows,
    /// carrying the build's state as a tab carries its panes'.
    private func dashboardTab(isActive: Bool) -> TabBarView.Tab {
        let repository = ciPanel.repository.map { ($0.root as NSString).lastPathComponent }
        let mood = ciPanel.mark.state
        return TabBarView.Tab(
            title: repository.map { "Dashboard · \(Untrusted.text($0, limit: 40))" } ?? "Dashboard", isActive: isActive,
            mood: SpriteMood(mood))
    }

    /// Homes the window's sprite on the pane whose state it is acting out,
    /// so where it stands says which pane that is: the active tab's most
    /// pressing pane, the focused one among equals, or the focused one when
    /// all is quiet. A mood from a background tab has no pane on screen to
    /// go to, and the sprite has the whole edge.
    func homeWindowSprite() {
        guard windowSprite.style != nil, let panes = activePanes else {
            windowSprite.home = nil
            return
        }
        let mood = PaneAttention.Mood.mostPressing(tabs.compactMap(\.panes).map(\.mood))
        let views = panes.tree.leaves.compactMap { panes.view(for: $0) }
        let pane: TerminalView? =
            if mood == .idle {
                panes.focusedView
            } else if panes.focusedView?.attention.mood == mood {
                panes.focusedView
            } else {
                views.first { $0.attention.mood == mood }
            }
        guard let pane else {
            windowSprite.home = nil
            return
        }
        let frame = windowSprite.convert(pane.bounds, from: pane)
        windowSprite.home =
            switch windowSprite.style?.position {
            case .left?, .right?: frame.minY...frame.maxY
            default: frame.minX...frame.maxX
            }
    }

    // MARK: - Attention

    /// Panes, in every tab, that need the user.
    public var alertCount: Int {
        tabs.compactMap(\.panes).reduce(0) { count, panes in
            count + panes.tree.leaves.filter { panes.view(for: $0)?.attention.level == .alert }.count
        }
    }

    /// Why the most recent alert anywhere wants the user, in one line.
    public var latestAlertSummary: String? {
        tabs.compactMap(\.panes).compactMap { panes in panes.latestAlert.map { (panes, $0.at) } }
            .max { $0.1 < $1.1 }?.0.attentionSummary
    }

    /// Moves to the pane whose alert arrived most recently, switching tabs
    /// if it has to. Returns false when nothing needs the user.
    @discardableResult
    public func jumpToLatestAlert() -> Bool {
        let candidates = tabs.enumerated().compactMap { index, tab in
            tab.panes?.latestAlert.map { (index, $0.pane, $0.at) }
        }
        guard let (index, pane, _) = candidates.max(by: { $0.2 < $1.2 }) else { return false }
        if index != activeIndex { select(index) }
        tabs[index].panes?.focus(pane)
        return true
    }

    /// Brings the tab holding `pane` forward and focuses it. False when the
    /// pane is not in this window.
    @discardableResult
    public func reveal(_ pane: TerminalView) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.panes?.contains(pane) == true }) else { return false }
        if index != activeIndex { select(index) }
        return tabs[index].panes?.focus(pane) ?? false
    }

    /// Notes which panes printed something since the last beat, and where
    /// any agent in them has got to.
    func pollActivity() {
        for panes in tabs.compactMap(\.panes) {
            for leaf in panes.tree.leaves {
                guard let view = panes.view(for: leaf) else { continue }
                view.pollActivity()
                view.pollTitle()
            }
        }
    }

    // MARK: - Layout

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutContents()
    }

    public override func layout() {
        super.layout()
        layoutContents()
    }

    private func layoutContents() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        updateBar()

        let style = tabStyle
        let visible = tabBar.isVisible(tabCount: tabs.count)
        tabBar.isHidden = !visible
        // An ornamental frame keeps everything inside its edges.
        let inner = innerArea
        // Clamped here as well as in the drag: the window can shrink under a
        // size that fit, and the config file can say anything.
        tabBar.sizeOverride = (style.isVertical ? tabBarWidth : tabBarHeight).map {
            clampedBarSize(CGFloat($0), in: inner, style: style)
        }
        let thickness = visible ? tabBar.thickness : 0

        let barFrame: CGRect
        let contentFrame: CGRect
        switch style.position {
        case .top:
            barFrame = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: thickness)
            contentFrame = CGRect(
                x: inner.minX, y: inner.minY + thickness, width: inner.width, height: inner.height - thickness
            )
        case .bottom:
            barFrame = CGRect(
                x: inner.minX, y: inner.maxY - thickness, width: inner.width, height: thickness
            )
            contentFrame = CGRect(
                x: inner.minX, y: inner.minY, width: inner.width, height: inner.height - thickness
            )
        case .left:
            barFrame = CGRect(x: inner.minX, y: inner.minY, width: thickness, height: inner.height)
            contentFrame = CGRect(
                x: inner.minX + thickness, y: inner.minY, width: inner.width - thickness, height: inner.height
            )
        case .hidden:
            barFrame = .zero
            contentFrame = inner
        }

        // The panel takes the right of the content, while that leaves the
        // panes room to be worth having.
        var panesFrame = contentFrame
        func place(_ panel: NSView, width: CGFloat, minimum: CGFloat, if shown: Bool) {
            let width = min(width, panesFrame.width - 320)
            guard shown, width >= minimum else {
                panel.isHidden = true
                return
            }
            panesFrame.size.width -= width
            panel.frame = CGRect(x: panesFrame.maxX, y: contentFrame.minY, width: width, height: contentFrame.height)
            panel.isHidden = false
            if panel.superview == nil { addSubview(panel) }
        }
        changesPanel.isDashboard = showsDashboard
        if showsDashboard {
            // The dashboard tab's content is the panel itself, laid out
            // wide: one set of sections and sources, never two.
            changesPanel.frame = contentFrame
            changesPanel.isHidden = false
            if changesPanel.superview == nil { addSubview(changesPanel) }
            addSubview(changesPanel, positioned: .above, relativeTo: nil)
            changesPanel.isActive = true
        } else {
            place(changesPanel, width: ChangesView.width, minimum: 220, if: showsChanges)
            changesPanel.isActive = showsChanges && !changesPanel.isHidden
        }
        refreshFilesLight()

        tabBar.frame = barFrame
        for tab in tabs { tab.panes?.frame = panesFrame }
        placeBarEdge(bar: barFrame, position: style.position, visible: visible)
        // The frame goes round everything, bar included: it is the window's
        // edge, not the terminal's, and it decorates the band kept for it.
        ornamentFrame.frame = bounds
        ornamentFrame.isHidden = ornamentFrame.ornament == nil
        addSubview(ornamentFrame, positioned: .above, relativeTo: nil)
        // The window's sprite walks the content's edge, above every pane.
        windowSprite.frame = panesFrame
        windowSprite.style = theme?.sprites[.window]
        windowSprite.isHidden = windowSprite.style == nil
        if subviews.last !== windowSprite { addSubview(windowSprite, positioned: .above, relativeTo: nil) }
        homeWindowSprite()
        // The cloud over everything, the window's sprite included.
        addSubview(speechBubble, positioned: .above, relativeTo: nil)
        placeActivityCard()
        placeChangelogCard()
        placePalette()
        refreshDrag()
    }

    // MARK: - Command palette

    /// The palette, while it is open.
    public private(set) var palette: CommandPaletteView?

    /// Opens the palette over this window's panes, or closes it if open.
    /// Focus goes back to the pane that had it, and a command runs after
    /// that, so one that travels the responder chain -- Copy, Find --
    /// reaches the pane rather than the palette's field.
    public func togglePalette(_ commands: [PaletteCommand]) {
        if palette != nil { return closePalette() }
        let palette = CommandPaletteView(commands: commands)
        palette.onDismiss = { [weak self] in self?.closePalette() }
        palette.onRun = { [weak self] command in
            self?.closePalette()
            Task { @MainActor in command.run() }
        }
        palette.onHeightChange = { [weak self] in self?.placePalette() }
        self.palette = palette
        addSubview(palette, positioned: .above, relativeTo: nil)
        placePalette()
        window?.makeFirstResponder(palette.field)
    }

    public func closePalette() {
        guard let palette else { return }
        self.palette = nil
        palette.removeFromSuperview()
        if let pane = activePanes?.focusedResponder { window?.makeFirstResponder(pane) }
    }

    /// Centred over the panes, a little below their top, above everything.
    private func placePalette() {
        guard let palette else { return }
        let content = activePanes?.frame ?? bounds
        let width = min(CommandPaletteView.width, content.width - 32)
        palette.frame = CGRect(
            x: content.midX - width / 2, y: content.minY + 24,
            width: width, height: min(palette.fittingHeight, content.height - 48))
        if subviews.last !== palette { addSubview(palette, positioned: .above, relativeTo: nil) }
    }

    // MARK: - Resizing the bar

    /// Inside the window's ornamental frame, if it has one.
    private var innerArea: CGRect {
        let edges = ornamentFrame.insets
        return CGRect(
            x: edges.left, y: edges.top,
            width: max(0, bounds.width - edges.left - edges.right),
            height: max(0, bounds.height - edges.top - edges.bottom)
        )
    }

    /// A sidebar narrower than this cannot show a title; panes narrower than
    /// this cannot show a line.
    private static let smallestSidebar: CGFloat = 80
    private static let smallestContent: CGFloat = 200

    private func clampedBarSize(_ size: CGFloat, in inner: CGRect, style: TabBarStyle) -> CGFloat {
        let lowest = style.isVertical ? Self.smallestSidebar : tabBar.contentHeight
        let room = (style.isVertical ? inner.width : inner.height) - Self.smallestContent
        return min(max(size, lowest), max(lowest, room))
    }

    private func placeBarEdge(bar: CGRect, position: TabBarStyle.Position, visible: Bool) {
        let inner = innerArea
        let grab = TabBarEdgeView.grab
        switch position {
        case .top:
            barEdge.frame = CGRect(x: inner.minX, y: bar.maxY - grab, width: inner.width, height: grab * 2)
        case .bottom:
            barEdge.frame = CGRect(x: inner.minX, y: bar.minY - grab, width: inner.width, height: grab * 2)
        case .left:
            barEdge.frame = CGRect(x: bar.maxX - grab, y: inner.minY, width: grab * 2, height: inner.height)
        case .hidden:
            barEdge.frame = .zero
        }
        barEdge.isHidden = !visible || position == .hidden
        barEdge.resizesWidth = position == .left
        // Over the panes, and under the frame and the window's sprite, which
        // pass through anything that is not drawn on them.
        addSubview(barEdge, positioned: .above, relativeTo: nil)
    }

    func dragTabBarEdge(to point: CGPoint) {
        let style = tabStyle
        let inner = innerArea
        let wanted: CGFloat
        switch style.position {
        case .top: wanted = point.y - inner.minY
        case .bottom: wanted = inner.maxY - point.y
        case .left: wanted = point.x - inner.minX
        case .hidden: return
        }
        let size = Int(clampedBarSize(wanted, in: inner, style: style).rounded())
        if style.isVertical { tabBarWidth = size } else { tabBarHeight = size }
        layoutContents()
        // The bar's tabs are laid out by what it is given, and a change along
        // its length alone would not otherwise reach its sprites.
        tabBar.needsLayout = true
    }

    private func reportTabBarSize() {
        let isWidth = tabStyle.isVertical
        onTabBarResized?(isWidth, isWidth ? tabBarWidth : tabBarHeight)
    }

    func resetTabBarSize() {
        let isWidth = tabStyle.isVertical
        if isWidth { tabBarWidth = nil } else { tabBarHeight = nil }
        layoutContents()
        tabBar.needsLayout = true
        onTabBarResized?(isWidth, nil)
    }

    /// What a tab is doing, on request: hovering its tab, or the menu.
    public let activityCard = TabActivityView()
    var activityState = ActivityState()
    let changelogCard = ChangelogCard()
    var changelogState = ChangelogState()

    /// The cloud sprites speak in: one for the window, so a tab's sprite can
    /// speak past its tab.
    public let speechBubble = SpeechBubbleView()

    /// Shows `line` in the cloud, from a sprite at `sprite` in this view.
    func say(_ line: String, from sprite: CGRect) {
        speechBubble.style = theme?.bubble ?? BubbleStyle()
        if subviews.last !== speechBubble { addSubview(speechBubble, positioned: .above, relativeTo: nil) }
        let inset = ornamentFrame.isHidden ? NSEdgeInsets() : ornamentFrame.insets
        let room = CGRect(
            x: inset.left, y: inset.top, width: bounds.width - inset.left - inset.right,
            height: bounds.height - inset.top - inset.bottom)
        speechBubble.show(line, from: sprite, within: room)
    }

    /// Makes the first sprite at `anchor` speak, for a capture that wants to
    /// show the cloud. Returns what it said.
    public func speakForCapture(_ anchor: SpriteAnchor) -> String? {
        switch anchor {
        case .window: return windowSprite.speak()
        case .tab: return tabBar.firstSprite?.speak()
        case .pane: return activePanes?.firstSprite?.speak()
        }
    }

    /// The sprite for the whole window, when the theme has one: the most
    /// pressing mood of every pane in every tab, since a background tab is
    /// what it is most useful for.
    public let windowSprite = SpriteView()

    /// The window's ornamental frame, when the theme has one.
    public let ornamentFrame = OrnamentFrameView()

    // MARK: - Theme

    public func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        tabBar.style = tabStyle
        tabBar.spriteStyle = theme.sprites[.tab]
        tabBar.separator = Ornament(theme.ornaments[.tab])
        tabBar.seam = Ornament(theme.ornaments[.tabbar])
        tabBar.icons = ThemeIcons(theme)
        ornamentFrame.ornament = Ornament(theme.ornaments[.window])
        // A theme that says nothing about tabs still gets a bar that belongs
        // to it, taken from the terminal palette rather than the system's.
        tabBar.fallbackBackground = Self.color(theme.background)
        tabBar.fallbackForeground = Self.color(theme.foreground)
        if theme.ansi.indices.contains(9) { tabBar.failureColour = Self.color(theme.ansi[9]) }
        if let cursor = theme.cursor { tabBar.fallbackAccent = Self.color(cursor) }

        for tab in tabs { tab.panes?.apply(theme) }
        changesPanel.apply(theme)
        activityCard.apply(theme)
        changelogCard.apply(theme)
        layoutContents()
        needsDisplay = true
    }

    private static func color(_ color: ThemeColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255,
            green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255,
            alpha: 1
        )
    }
}

/// The strip along the tab bar's edge that drags it. Like a pane's divider, it
/// is wider than the seam it follows, because a seam is hard to land on.
final class TabBarEdgeView: NSView {
    /// How far either side of the seam it reaches.
    static let grab: CGFloat = 3

    var onDrag: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    var onReset: (() -> Void)?

    var resizesWidth = false {
        didSet {
            if resizesWidth != oldValue { window?.invalidateCursorRects(for: self) }
        }
    }

    private var dragged = false

    override var isFlipped: Bool { true }
    // It sits on the panes' edge, so the first click in an inactive window
    // should act on it as it would on them.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // In a titlebar-less window this strip would otherwise drag the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: resizesWidth ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {
        dragged = false
        if event.clickCount == 2 { onReset?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        dragged = true
        onDrag?(superview.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onEnd?() }
        dragged = false
    }
}
