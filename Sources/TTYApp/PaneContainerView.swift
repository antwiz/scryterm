import AppKit
import TTYAttention
import TTYEditor
import TTYPanes
import TTYRender
import TTYSession
import TTYTheme

/// Hosts a tree of terminal panes in one window.
///
/// The arrangement lives in ``SplitTree``, which is pure value logic and knows
/// nothing about views; this turns a tree into frames, keeps a `TerminalView`
/// per leaf, and routes focus. Keeping the split in the model rather than in a
/// hierarchy of container views is what makes "close this pane and collapse
/// its parent" a value transform instead of a view-surgery problem.
@MainActor
public final class PaneContainerView: NSView {
    /// Identifies a pane for as long as it exists. Deliberately opaque: the
    /// tree is generic over it and must not learn anything about views.
    public struct PaneID: Hashable, Sendable {
        private let raw = UUID()
        public init() {}
    }

    /// The arrangement.
    ///
    /// Settable so a restored session, or a divider drag, can install one.
    /// Assigning re-lays out: a tree that is set but not reflected on screen
    /// is a trap, and the two would silently disagree.
    public var tree: SplitTree<PaneID> {
        didSet { layoutPanes() }
    }
    public private(set) var focused: PaneID

    private var views: [PaneID: TerminalView] = [:]
    /// Files open in the tree beside the terminals. A leaf is one or the
    /// other, never both.
    private var editors: [PaneID: EditorView] = [:]
    /// Sections of the side panel that are panes here.
    var sections: [PaneID: SectionPane] = [:]
    /// The terminal most recently focused, which is "the pane the user
    /// means" while an editor has focus: a new split starts in its folder
    /// and the window keeps its title.
    private var lastTerminal: PaneID?
    private var dividers: [DividerView] = []
    private let focusRing = FocusRingView()
    private var attentionRings: [PaneID: FocusRingView] = [:]
    private var sprites: [PaneID: SpriteView] = [:]
    private var directoryBars: [PaneID: DirectoryBarView] = [:]
    private var statusStrips: [PaneID: PaneStatusView] = [:]

    /// Where each pane's directory bar goes, if anywhere. The bar takes its
    /// height from the pane, so the grid loses a row's worth rather than
    /// having one covered.
    public var directoryBar: DirectoryBarPlacement = .off {
        didSet {
            guard directoryBar != oldValue else { return }
            layoutPanes()
            refreshDirectoryBars()
        }
    }

    /// Called when any pane's attention changes. `raised` is true for a new
    /// alert worth more than a badge.
    public var onAttentionChanged: ((_ pane: TerminalView, _ raised: Bool) -> Void)?
    private let makePane: @MainActor (_ directory: String?) throws -> TerminalView

    private(set) var theme: ResolvedTheme?
    private var dividerThickness: CGFloat = 1
    var thicknessOfDividers: CGFloat { dividerThickness }
    private var dividerOrnament: Ornament?

    /// Called when the last pane closes. There is no empty tree, so the window
    /// is what goes away.
    public var onEmpty: (() -> Void)?
    /// Called when focus moves, so a window can retitle itself.
    public var onFocusChanged: ((TerminalView) -> Void)?
    /// Called when the companion changes, is read or pauses, for the tab
    /// bar's mark.
    public var onCompanionChanged: (() -> Void)?
    /// Called after the panes are laid out, for anything placed by where a
    /// pane is: the window's sprite goes to the pane it acts out.
    public var onLayout: (() -> Void)?
    /// A pane was split, whoever asked.
    var onSplit: (() -> Void)?

    /// - Parameter makePane: builds the view for a new split, given the
    ///   directory of the pane being split, so the new one starts where the
    ///   user already is. The container installs its own exit handler on the
    ///   session afterwards.
    public convenience init(
        first: TerminalView,
        makePane: @escaping @MainActor (_ directory: String?) throws -> TerminalView
    ) {
        self.init(tree: .leaf(first), focusing: 0, makePane: makePane)
    }

    /// Panes already running, in an arrangement: a restored session's.
    /// `focusing` is the position of the focused pane among the leaves.
    public init(
        tree views: SplitTree<TerminalView>,
        focusing index: Int,
        makePane: @escaping @MainActor (_ directory: String?) throws -> TerminalView
    ) {
        var ids: [ObjectIdentifier: PaneID] = [:]
        let tree = views.map { view in
            let id = PaneID()
            ids[ObjectIdentifier(view)] = id
            return id
        }
        self.tree = tree
        let leaves = tree.leaves
        self.focused = leaves.indices.contains(index) ? leaves[index] : leaves[0]
        self.makePane = makePane
        super.init(frame: .zero)

        for view in views.leaves {
            guard let id = ids[ObjectIdentifier(view)] else { continue }
            adopt(view, as: id)
            addSubview(view)
        }
        focusRing.isHidden = true
        addSubview(focusRing)
    }

    /// The arrangement over the views themselves, and which leaf has focus:
    /// what a saved session needs.
    ///
    /// Terminals only: an editor is a view of a file that is saved on its
    /// own, a section is the panel's, and a session restores the shells they
    /// were beside. Nil when no terminal is left.
    public var arrangement: (tree: SplitTree<TerminalView>, focused: Int)? {
        var terminals = self.tree
        for id in Array(editors.keys) + Array(sections.keys) {
            guard let remaining = terminals.removing(id) else { return nil }
            terminals = remaining
        }
        let views = self.views
        let tree = terminals.map { id in
            // Every terminal leaf has a view from the moment it joins the tree.
            guard let view = views[id] else { preconditionFailure("a pane without a view") }
            return view
        }
        let current = views[focused] != nil ? focused : (lastTerminal ?? terminals.leaves[0])
        return (tree, terminals.leaves.firstIndex(of: current) ?? 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override var isFlipped: Bool { true }

    /// The view for a pane, or nil once it has closed.
    public func view(for id: PaneID) -> TerminalView? { views[id] }

    /// The focused terminal, or while an editor has focus, the terminal
    /// focused last.
    public var focusedView: TerminalView? {
        views[focused] ?? lastTerminal.flatMap { views[$0] } ?? tree.leaves.lazy.compactMap { self.views[$0] }.first
    }

    /// The focused editor, when a file has focus.
    public var focusedEditor: EditorView? { editors[focused] }

    /// What should take the keyboard when this tab comes back.
    public var focusedResponder: NSView? { editors[focused]?.textView ?? focusedView }

    /// Every terminal, in the tree's order.
    public var terminalViews: [TerminalView] { tree.leaves.compactMap { views[$0] } }

    /// Every open file, in the tree's order.
    public var editorViews: [EditorView] { tree.leaves.compactMap { editors[$0] } }

    /// Open files with edits not yet saved, for a close to ask about.
    public var unsavedEditors: [EditorView] { editorViews.filter(\.isDirty) }

    /// Whether `view` is one of these panes.
    public func contains(_ view: TerminalView) -> Bool { views.values.contains { $0 === view } }

    /// How many terminals and files are open here. Sections of the panel are
    /// beside them, not among them.
    public var paneCount: Int { tree.count - sections.count }

    /// What is running in these panes, for asking before closing them.
    public var runningPrograms: [String] {
        tree.leaves.compactMap { views[$0]?.runningProgram }
    }

    /// The ring around the focused pane, when one is showing. Exposed for
    /// capture, which composites panes itself and would otherwise leave the
    /// ring out of what it claims is the screen.
    public var visibleFocusRing: NSView? { focusRing.isHidden ? nil : focusRing }

    // MARK: - Lifecycle

    private func adopt(_ view: TerminalView, as id: PaneID) {
        views[id] = view
        view.onOpenFile = { [weak self, weak view] url, location in
            guard let self else { return false }
            return self.openFile(url, at: location, beside: view)
        }
        view.onCompanionChanged = { [weak self] pane in self?.companionMoved(pane) }
        view.onAttentionChanged = { [weak self] pane, raised in
            self?.placeAttentionRings()
            self?.placeStatusStrips()
            self?.placeSprites()
            self?.onAttentionChanged?(pane, raised)
        }
        // A program ending takes its pane with it, the way closing a shell
        // closes the pane you ran it in.
        view.session.setExitHandler { [weak self] _ in
            Task { @MainActor in self?.close(id) }
        }
    }

    // MARK: - Splitting

    /// Splits the focused pane and moves focus into the new one.
    /// - Parameter directory: where the new pane starts, instead of where
    ///   the focused one is.
    @discardableResult
    public func splitFocused(
        axis: SplitTree<PaneID>.Axis,
        before: Bool = false,
        directory: String? = nil
    ) -> Bool {
        let id = PaneID()
        let view: TerminalView
        do {
            view = try makePane(directory ?? focusedView?.currentDirectory)
        } catch {
            NSLog("could not open a pane: \(error)")
            return false
        }

        guard
            let updated = tree.splitting(
                focused, with: id, axis: axis, before: before
            )
        else { return false }

        tree = updated
        adopt(view, as: id)
        addSubview(view)
        if let theme { view.apply(theme) }

        focus(id)
        layoutPanes()
        onSplit?()
        return true
    }

    /// Closes a pane and collapses the split that held it.
    public func close(_ id: PaneID) {
        if let editor = editors[id] {
            closeEditor(editor, id: id)
            return
        }
        guard views[id] != nil else { return }
        if paneCount == 1 { putSectionsBack() }

        guard let remaining = tree.removing(id) else {
            // The last pane: there is no empty tree, so the window goes.
            views[id]?.session.terminate()
            views[id]?.removeFromSuperview()
            views.removeValue(forKey: id)
            onEmpty?()
            return
        }

        // Pick the next focus before tearing anything down, while the old
        // layout still says what was next to it.
        let successor =
            id == focused
            ? (neighbour(of: id, .right) ?? neighbour(of: id, .left) ?? remaining.leaves.first { sections[$0] == nil })
            : focused

        let view = views.removeValue(forKey: id)
        view?.session.setExitHandler(nil)
        view?.session.terminate()
        view?.removeFromSuperview()
        view?.stopWriteWatch()
        if lastTerminal == id { lastTerminal = nil }

        tree = remaining
        if let successor, successor != focused || id == focused { focus(successor) }
        layoutPanes()
    }

    public func closeFocused() { close(focused) }

    /// Takes a pane out of the tree with its program still running, for
    /// another tab to adopt. Nil when it is not here, or is the last pane:
    /// a tab cannot be left empty.
    func detach(_ view: TerminalView) -> TerminalView? {
        guard let id = views.first(where: { $0.value === view })?.key else { return nil }
        return take(id)?.terminals[id]
    }

    // MARK: - Moving

    /// Panes on their way from one tab to another, their programs still
    /// running. They keep their ids, which no two tabs share.
    struct Contents {
        let tree: SplitTree<PaneID>
        let terminals: [PaneID: TerminalView]
        let editors: [PaneID: EditorView]
        let sections: [PaneID: SectionPane]
        let focused: PaneID
    }

    /// Takes one pane out of the tree. Nil when it is not here, or is the
    /// last pane: a tab cannot be left empty, or with only the panel's
    /// sections.
    func take(_ id: PaneID) -> Contents? {
        guard tree.contains(id), let remaining = tree.removing(id), hasContent(remaining) else { return nil }
        let successor = id == focused ? remaining.leaves.first { sections[$0] == nil } : focused
        let taken = Contents(
            tree: .leaf(id), terminals: views.filter { $0.key == id }, editors: editors.filter { $0.key == id },
            sections: sections.filter { $0.key == id }, focused: id)
        letGo(of: taken)
        tree = remaining
        if let successor { focus(successor) }
        layoutPanes()
        return taken
    }

    /// Takes every pane, leaving a container to be thrown away.
    func takeAll() -> Contents {
        let taken = Contents(
            tree: tree, terminals: views, editors: editors, sections: sections, focused: focused)
        onEmpty = nil
        letGo(of: taken)
        return taken
    }

    private func letGo(of contents: Contents) {
        for (id, view) in contents.terminals {
            views.removeValue(forKey: id)
            view.session.setExitHandler(nil)
            view.onAttentionChanged = nil
            view.onCompanionChanged = nil
            view.onOpenFile = nil
            // A companion is shared with the tab it was made in. Another
            // tab's agents may not read it because a pane was dragged.
            view.isCompanion = false
            view.removeFromSuperview()
            if lastTerminal == id { lastTerminal = nil }
        }
        for (id, editor) in contents.editors {
            editors.removeValue(forKey: id)
            editor.removeFromSuperview()
        }
        for (id, section) in contents.sections {
            sections.removeValue(forKey: id)
            section.onDrag = nil
            section.removeFromSuperview()
        }
    }

    func adoptSection(_ pane: SectionPane, as id: PaneID) {
        sections[id] = pane
        pane.onDrag = { [weak self] point in self?.onDragPane?(id, point) }
        addSubview(pane, positioned: .below, relativeTo: focusRing.superview === self ? focusRing : nil)
    }

    /// Adopts panes from another tab on one side of `target`, or of
    /// everything here, and gives them focus.
    func add(_ contents: Contents, beside target: PaneID?, toward side: SplitTree<PaneID>.Direction) {
        // Sent to the tab rather than to a place in it.
        if target == nil, case .leaf(let id) = contents.tree, let pane = contents.sections[id] {
            return add(pane, as: id)
        }
        let joined =
            target.flatMap { tree.inserting(contents.tree, beside: $0, toward: side) }
            ?? tree.joining(contents.tree, toward: side)
        for (id, view) in contents.terminals {
            adopt(view, as: id)
            addSubview(view)
        }
        for (id, editor) in contents.editors { adoptEditor(editor, as: id) }
        for (id, pane) in contents.sections { adoptSection(pane, as: id) }
        tree = joined
        focus(contents.focused)
    }

    /// Moves a pane to one side of another in this tab.
    func move(_ id: PaneID, beside target: PaneID, toward side: SplitTree<PaneID>.Direction) {
        guard let moved = tree.moving(id, beside: target, toward: side) else { return }
        tree = moved
        focus(id)
    }

    /// Puts two panes in each other's places.
    func swap(_ id: PaneID, with other: PaneID) {
        tree = tree.swapping(id, other)
        focus(id)
    }

    /// Where each pane is, its directory bar included.
    var paneFrames: [(id: PaneID, frame: CGRect)] {
        tree.layout(in: bounds, dividerThickness: dividerThickness).panes.map { ($0.leaf, $0.frame) }
    }

    /// A pane has begun to be dragged by its directory bar, from a point in
    /// the window.
    var onDragPane: ((PaneID, _ from: CGPoint) -> Void)?

    /// Asks the window to give a pane a tab of its own: an agent started in
    /// a companion, sent where it can work without taking the companion.
    var onMoveToNewTab: ((TerminalView) -> Void)?

    /// Closes the pane showing `view`, if it is one of these.
    public func close(_ view: TerminalView) {
        guard let id = views.first(where: { $0.value === view })?.key else { return }
        close(id)
    }

    // MARK: - Focus

    /// Focuses the pane showing `view`. False when it is not one of these.
    @discardableResult
    public func focus(_ view: TerminalView) -> Bool {
        guard let id = views.first(where: { $0.value === view })?.key else { return false }
        focus(id)
        return true
    }

    public func focus(_ id: PaneID) {
        if let editor = editors[id] {
            focused = id
            if window?.firstResponder !== editor.textView, editor.mode == .source {
                window?.makeFirstResponder(editor.textView)
            }
            applyFocusAppearance()
            return
        }
        guard let view = views[id] else { return }
        focused = id
        lastTerminal = id
        window?.makeFirstResponder(view)
        applyFocusAppearance()
        onFocusChanged?(view)
    }

    /// Moves focus to the pane in `direction`, if there is one.
    @discardableResult
    public func moveFocus(_ direction: SplitTree<PaneID>.Direction) -> Bool {
        guard let next = neighbour(of: focused, direction) else { return false }
        focus(next)
        return true
    }

    /// Cycles focus in reading order, wrapping.
    public func cycleFocus(reversed: Bool = false) {
        var next = reversed ? tree.leaf(before: focused) : tree.leaf(after: focused)
        while let pane = next, sections[pane] != nil {
            next = reversed ? tree.leaf(before: pane) : tree.leaf(after: pane)
        }
        if let next { focus(next) }
    }

    /// Dims every pane but the focused one, so it is obvious which one the
    /// keyboard is talking to.
    func applyFocusAppearance() {
        let unfocused = theme?.unfocusedDim ?? 0
        let focusedDim = theme?.focusedDim ?? 0
        for (id, view) in views {
            view.alphaValue = id == focused ? 1 - focusedDim : 1 - unfocused
        }
        for (id, editor) in editors {
            editor.alphaValue = id == focused ? 1 - focusedDim : 1 - unfocused
        }
        placeFocusRing()
        placeAttentionRings()
        placeSprites()
        refreshDirectoryBars()
    }

    /// The status strip along a pane's top edge.
    func statusStrip(for id: PaneID) -> PaneStatusView? { statusStrips[id] }

    /// Every pane's status strip, for capture.
    public var visibleStatusStrips: [NSView] { statusStrips.values.filter { $0.state != .idle } }

    /// A strip along each pane's top edge saying what it is doing, over its
    /// grid and its rings, under its sprite.
    func placeStatusStrips() {
        let colours = PaneStatusView.Colours(theme ?? .defaults)
        var placed: [PaneID: PaneStatusView] = [:]
        for (id, view) in views {
            let strip = statusStrips[id] ?? PaneStatusView()
            strip.colours = colours
            // Inside the focus border, so the two keep their own colours.
            let inset = paneCount > 1 ? CGFloat(theme?.focusBorderWidth ?? 0) : 0
            let frame = CGRect(
                x: view.frame.minX + inset, y: view.frame.minY + inset,
                width: view.frame.width - 2 * inset, height: PaneStatusView.height)
            if strip.frame != frame { strip.frame = frame }
            // Under the focus ring, which stays the topmost overlay but for
            // sprites; the strip is inset inside it, so neither hides the other.
            if strip.superview !== self {
                addSubview(strip, positioned: .below, relativeTo: focusRing.superview === self ? focusRing : nil)
            }
            strip.show(PaneStatusView.State(view.attention), noticed: id == focused && view.isVisibleToUser)
            placed[id] = strip
        }
        for (id, strip) in statusStrips where placed[id] == nil { strip.removeFromSuperview() }
        statusStrips = placed
    }

    /// Every directory bar on screen, for capture.
    public var visibleDirectoryBars: [NSView] { Array(directoryBars.values) }

    /// Re-reads each pane's directory and branch into its bar.
    ///
    /// Polled on the title timer's beat, like a tab's details: a directory
    /// changes without telling anyone. Bars that show the same thing do
    /// not redraw.
    /// The build's state for a directory's repository, when CI is known
    /// for it; the window's host answers from its CI section.
    var ciMood: ((String) -> PaneAttention.Mood?)?
    /// The pane's dev server -- its port and where to open it -- for a
    /// link on its directory bar.
    var devLink: ((TerminalView) -> (port: Int, url: URL)?)?
    /// Asked to show a file, by its real path, in the side panel's tree.
    var onShowFile: ((String) -> Void)?
    /// Asked to bring a pane forward, in whichever window it is.
    var onRevealPane: ((TerminalView) -> Void)?

    public func refreshDirectoryBars() {
        guard !directoryBars.isEmpty else { return }
        let agents = AgentWork.shared.agents()
        for (id, bar) in directoryBars {
            guard let view = views[id] else { continue }
            let path = view.currentDirectory
            let checkout = path.flatMap { Checkouts.shared.checkout(for: $0) }
            bar.show(
                path: path,
                branch: checkout?.branch,
                theme: view.theme,
                focused: id == focused || paneCount == 1,
                ci: path.flatMap { ciMood?($0) } ?? .idle,
                link: devLink?(view),
                companion: companionMark(for: view),
                worktree: checkout?.worktree,
                overlap: overlapMark(for: view, among: agents)
            )
        }
    }

    /// With one pane there is nothing to tell apart, so the ring would only
    /// be a frame around the window.
    private func placeFocusRing() {
        guard let color = theme?.focusBorderColor, let width = theme?.focusBorderWidth,
            width > 0, paneCount > 1, let view = views[focused] ?? editors[focused]
        else {
            focusRing.isHidden = true
            return
        }
        focusRing.color = Self.nsColor(color)
        focusRing.lineWidth = CGFloat(width)
        focusRing.frame = view.frame
        focusRing.isHidden = false
        // A split adds its pane above everything, ring included.
        addSubview(focusRing, positioned: .above, relativeTo: nil)
    }

    // MARK: - Layout

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutPanes()
    }

    public override func layout() {
        super.layout()
        layoutPanes()
    }

    private func layoutPanes() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let placed = tree.layout(in: bounds, dividerThickness: dividerThickness)

        var bars: [PaneID: DirectoryBarView] = [:]
        for pane in placed.panes {
            var frame = pane.frame
            // A pane too short to spare the room keeps all of it.
            if let editor = editors[pane.leaf] {
                editor.frame = frame
                continue
            }
            if let section = sections[pane.leaf] {
                section.frame = frame
                continue
            }
            if directoryBar != .off, frame.height > DirectoryBarView.height * 3 {
                let bar = directoryBars[pane.leaf] ?? DirectoryBarView()
                if bar.onCompanionClick == nil, let view = views[pane.leaf] {
                    bar.onCompanionClick = { [weak self, weak view] in
                        guard let self, let view else { return }
                        self.explainCompanion(view)
                    }
                    bar.onOverlapClick = { [weak self, weak view] in
                        guard let self, let view else { return }
                        self.followOverlap(of: view)
                    }
                    bar.onSplit = { [weak self, weak view] axis in
                        guard let self, let view else { return }
                        // The pane whose button it is, not the one in use.
                        self.focus(view)
                        self.splitFocused(axis: axis)
                    }
                    let id = pane.leaf
                    bar.onDrag = { [weak self] point in self?.onDragPane?(id, point) }
                }
                let height = DirectoryBarView.height
                let barFrame: CGRect
                if directoryBar == .top {
                    barFrame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: height)
                    frame = CGRect(
                        x: frame.minX, y: frame.minY + height, width: frame.width, height: frame.height - height)
                } else {
                    barFrame = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
                    frame.size.height -= height
                }
                bar.frame = barFrame.integral
                bar.placement = directoryBar
                if bar.superview !== self { addSubview(bar) }
                bars[pane.leaf] = bar
            }
            views[pane.leaf]?.frame = frame
        }
        for (id, bar) in directoryBars where bars[id] == nil { bar.removeFromSuperview() }
        let added = bars.keys.contains { directoryBars[$0] == nil }
        directoryBars = bars
        if added { refreshDirectoryBars() }

        // Dividers are rebuilt rather than reused: there are at most a handful
        // and their count changes with every split.
        for divider in dividers { divider.removeFromSuperview() }
        dividers = placed.dividers.map { spec in
            let view = DividerView(
                frame: spec.frame,
                axis: spec.axis,
                splitIndex: spec.splitIndex,
                bounds: spec.bounds,
                color: theme?.dividerColor.map(Self.nsColor)
                    ?? NSColor.separatorColor,
                ornament: dividerOrnament
            ) { [weak self] index, ratio in
                self?.resize(splitAt: index, to: ratio)
            }
            addSubview(view)
            return view
        }
        placeFocusRing()
        placeAttentionRings()
        placeStatusStrips()
        // Sprites cover their panes; left out, a pane that shrank kept a
        // sprite sized for the old frame, its corner sprite past the edge.
        placeSprites()
        onLayout?()
    }

    private func resize(splitAt index: Int, to ratio: Double) {
        tree = tree.resizing(splitAt: index, to: ratio)
        layoutPanes()
    }

    // MARK: - Theme

    public func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        dividerOrnament = Ornament(theme.ornaments[.divider])
        // A divider grows to fit its ornament rather than cutting it off.
        // Both directions are asked, since one tree has both.
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let ornamentThickness =
            dividerOrnament.map { ornament in
                let pixel = ornament.pixel(backing: backing)
                return max(ornament.thickness(.horizontal, pixel: pixel), ornament.thickness(.vertical, pixel: pixel))
            } ?? 0
        dividerThickness = max(CGFloat(theme.dividerThickness), ornamentThickness)
        for view in views.values { view.apply(theme) }
        for editor in editors.values { editor.apply(theme) }
        applyFocusAppearance()
        layoutPanes()
    }

    static func nsColor(_ color: ThemeColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255,
            green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255,
            alpha: 1
        )
    }
}

// MARK: - Attention

extension PaneContainerView {
    /// The most urgent level among this container's panes.
    public var attentionLevel: PaneAttention.Level {
        views.values.map(\.attention.level).max() ?? .none
    }

    /// The pane whose alert arrived most recently, and when.
    public var latestAlert: (pane: PaneID, at: Double)? {
        views.compactMap { id, view -> (PaneID, Double)? in
            guard view.attention.level == .alert, let at = view.attention.lastAlert else {
                return nil
            }
            return (id, at)
        }.max { $0.1 < $1.1 }
    }

    /// Why the most recent alert wants the user, in one line.
    public var attentionSummary: String? {
        latestAlert.flatMap { views[$0.pane]?.attention.summary }
    }

    /// Progress to show for the container: the focused pane's, or else the
    /// first pane reporting any.
    public var attentionProgress: PaneAttention.Progress? {
        if let progress = focusedView?.attention.progress { return progress }
        return tree.leaves.lazy.compactMap { self.views[$0]?.attention.progress }.first
    }

    /// What this container's panes are doing together: the most pressing.
    public var mood: PaneAttention.Mood {
        .mostPressing(views.values.map(\.attention.mood))
    }

    /// Every divider, for capture: they draw ornaments, and capture has no
    /// other way to see a layer's colour.
    public var visibleDividers: [NSView] { dividers }

    /// Every pane's sprite, for capture.
    public var visibleSprites: [NSView] { Array(sprites.values) }

    /// The focused pane's sprite, or any, for capture.
    var firstSprite: SpriteView? { sprites[focused] ?? sprites.values.first }

    /// A sprite over each pane, when the theme has one, acting out that
    /// pane's mood. Over everything, rings included: it is the pane's.
    func placeSprites() {
        guard let style = theme?.sprites[.pane] else {
            for sprite in sprites.values { sprite.removeFromSuperview() }
            sprites.removeAll()
            return
        }
        var placed: [PaneID: SpriteView] = [:]
        for (id, view) in views {
            let sprite = sprites[id] ?? SpriteView()
            sprite.frame = view.frame
            sprite.style = style
            sprite.mood = SpriteMood(view.attention.mood)
            sprite.facts = { [weak self, weak view] in
                guard let self else { return [:] }
                return TabDetails.facts(for: view, in: self)
            }
            sprite.progress = view.attention.progress?.fraction
            if sprite.superview == nil || subviews.last !== sprite {
                addSubview(sprite, positioned: .above, relativeTo: nil)
            }
            placed[id] = sprite
        }
        for (id, sprite) in sprites where placed[id] == nil { sprite.removeFromSuperview() }
        sprites = placed
    }

    /// The ring around a pane that needs the user, when one is showing.
    public func attentionRing(for id: PaneID) -> NSView? { attentionRings[id] }

    /// Every attention ring on screen, for capture.
    public var visibleAttentionRings: [NSView] { Array(attentionRings.values) }

    /// Panes that need the user get a ring, except the one with focus: that
    /// one they are already looking at, or will be the moment they return.
    func placeAttentionRings() {
        let look = theme ?? .defaults
        let color =
            (look.attentionBorderColor ?? ResolvedTheme.defaults.attentionBorderColor)
            .map(Self.nsColor) ?? .clear
        let width = CGFloat(look.attentionBorderWidth)
        var placed: [PaneID: FocusRingView] = [:]
        // A width of zero is how a theme turns the ring off.
        for (id, view) in views
        where width > 0 && id != focused && view.attention.level == .alert {
            let ring = attentionRings[id] ?? FocusRingView()
            ring.color = color
            ring.lineWidth = width
            ring.frame = view.frame
            addSubview(ring, positioned: .above, relativeTo: nil)
            placed[id] = ring
        }
        for (id, ring) in attentionRings where placed[id] == nil {
            ring.removeFromSuperview()
        }
        attentionRings = placed
    }
}

// MARK: - Focus ring

/// A line around the focused pane. Drawn rather than a layer border so a
/// capture can cache it like the rest of the chrome.
@MainActor
final class FocusRingView: NSView {
    var color: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }
    var lineWidth: CGFloat = 1 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Inside the pane's frame, over its padding, so it never pushes a
        // neighbour or covers a divider.
        let inset = lineWidth / 2
        let path = NSBezierPath(rect: bounds.insetBy(dx: inset, dy: inset))
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()
    }

    // Decoration only: a click lands on the pane beneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Divider

/// The line between two panes, and the handle that resizes them.
@MainActor
private final class DividerView: NSView {
    private let axis: SplitTree<PaneContainerView.PaneID>.Axis
    private let splitIndex: Int
    private let splitBounds: CGRect
    private let onDrag: (Int, Double) -> Void
    private let color: NSColor
    private let ornament: Ornament?

    init(
        frame: CGRect,
        axis: SplitTree<PaneContainerView.PaneID>.Axis,
        splitIndex: Int,
        bounds: CGRect,
        color: NSColor,
        ornament: Ornament?,
        onDrag: @escaping (Int, Double) -> Void
    ) {
        self.axis = axis
        self.splitIndex = splitIndex
        self.splitBounds = bounds
        self.onDrag = onDrag
        self.color = color
        self.ornament = ornament
        super.init(frame: frame)
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(color.cgColor)
        context.fill(bounds)
        guard let ornament else { return }
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        // A horizontal split puts panes side by side: its divider runs down.
        ornament.drawRule(
            in: bounds, axis == .horizontal ? .vertical : .horizontal,
            pixel: ornament.pixel(backing: backing), context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    /// A one-pixel line is almost impossible to grab, so the tracking area is
    /// deliberately larger than the view it belongs to.
    private var grabInset: CGFloat { -3 }

    override func resetCursorRects() {
        let cursor: NSCursor =
            axis == .horizontal
            ? .resizeLeftRight
            : .resizeUpDown
        addCursorRect(bounds.insetBy(dx: grabInset, dy: grabInset), cursor: cursor)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let grabbable = frame.insetBy(dx: grabInset, dy: grabInset)
        return grabbable.contains(point) ? self : nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let container = superview else { return }
        let point = container.convert(event.locationInWindow, from: nil)

        // The ratio is where the pointer sits within the split's own rect,
        // not the window's -- a nested split occupies a fraction of it.
        let ratio: Double
        switch axis {
        case .horizontal:
            guard splitBounds.width > 0 else { return }
            ratio = Double((point.x - splitBounds.minX) / splitBounds.width)
        case .vertical:
            guard splitBounds.height > 0 else { return }
            ratio = Double((point.y - splitBounds.minY) / splitBounds.height)
        }
        onDrag(splitIndex, ratio)
    }
}

// MARK: - Editors

extension PaneContainerView {
    /// Opens a file in an editor pane beside `view`, or the focused pane,
    /// and moves the caret to `location`. False when it is not a text file
    /// the editor can show, so the caller can hand it to another app.
    ///
    /// A file already open is shown where it is. Otherwise an editor with
    /// no unsaved edits takes the new file in place, so following an agent
    /// from file to file keeps one editor beside it rather than a growing
    /// row of them.
    @discardableResult
    public func openFile(_ url: URL, at location: FileLocation? = nil, beside view: TerminalView? = nil) -> Bool {
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        if let (id, editor) = editors.first(where: { $0.value.url.resolvingSymlinksInPath() == target }) {
            focus(id)
            editor.reveal(location)
            return true
        }
        let editor: EditorView
        do {
            editor = try EditorView(url: url)
        } catch {
            return false
        }
        if let theme { editor.apply(theme) }
        let id: PaneID
        if let reusable = editorViews.first(where: { !$0.isDirty }),
            let old = editors.first(where: { $0.value === reusable })?.key
        {
            id = old
            reusable.removeFromSuperview()
            adoptEditor(editor, as: id)
            layoutPanes()
        } else {
            let anchor = view.flatMap { v in views.first(where: { $0.value === v })?.key } ?? focused
            id = PaneID()
            guard let updated = tree.splitting(anchor, with: id, axis: .horizontal, before: false) else { return false }
            adoptEditor(editor, as: id)
            tree = updated
        }
        focus(id)
        editor.reveal(location)
        return true
    }

    private func adoptEditor(_ editor: EditorView, as id: PaneID) {
        editors[id] = editor
        addSubview(editor, positioned: .below, relativeTo: focusRing.superview === self ? focusRing : nil)
        editor.onFocus = { [weak self] _ in
            guard let self, self.focused != id else { return }
            self.focused = id
            self.applyFocusAppearance()
        }
        editor.onClose = { [weak self] _ in self?.close(id) }
        editor.onOpenFile = { [weak self] _, url, location in
            guard let self else { return }
            if !self.openFile(url, at: location) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    /// Closes an editor, asking first when it holds unsaved edits.
    func closeEditor(_ editor: EditorView, id: PaneID) {
        guard editor.isDirty else {
            removeEditor(id)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save the changes to \(editor.title)?"
        alert.informativeText = "Your edits are lost if you close it without saving."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        let decide: (NSApplication.ModalResponse) -> Void = { [weak self, weak editor] response in
            guard let self, let editor else { return }
            switch response {
            case .alertFirstButtonReturn: if editor.save() { self.removeEditor(id) }
            case .alertSecondButtonReturn: self.removeEditor(id)
            default: break
            }
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { decide(response) } }
        } else {
            decide(alert.runModal())
        }
    }

    private func removeEditor(_ id: PaneID) {
        guard editors[id] != nil else { return }
        if paneCount == 1 { putSectionsBack() }
        editors.removeValue(forKey: id)?.removeFromSuperview()
        guard let remaining = tree.removing(id) else {
            onEmpty?()
            return
        }
        let successor = id == focused ? (lastTerminal ?? remaining.leaves.first { sections[$0] == nil }) : focused
        tree = remaining
        if let successor { focus(successor) }
    }
}
