import AppKit
import TTYAttention
import TTYIntegrations
import TTYTheme

/// The Worktrees section: the checkouts of the repository, and which panes
/// stand in each -- two agents in one tree side by side on its row, two in
/// trees of their own on a row each.
///
/// It shows and it goes there; it makes and removes nothing. Trees come and
/// go through git, by the user or by an agent, and the list follows, read
/// from git's own files with no git run.
@MainActor
final class WorktreesView: NSView, PanelBody {
    /// A pane standing in a checkout.
    struct Occupant: Equatable {
        weak var view: TerminalView?
        /// Its agent's mark; nil for a pane with no agent.
        var mark: AgentMark?
        var mood: PaneAttention.Mood
        /// Who it is, already safe to show.
        var name: String
        var isFocused: Bool

        static func == (a: Occupant, b: Occupant) -> Bool {
            a.view === b.view && a.mark == b.mark && a.mood == b.mood && a.name == b.name
                && a.isFocused == b.isFocused
        }
    }

    struct Tree: Equatable {
        var checkout: Checkout
        var occupants: [Occupant]
        /// How many files two agents have both changed there.
        var contested: Int
        /// Whether the focused pane is in it.
        var isCurrent: Bool
    }

    var view: NSView { self }
    let title = "Worktrees"
    var onChange: (() -> Void)?
    var isActive = false
    var isExpanded = false { didSet { if isExpanded != oldValue { needsDisplay = true } } }

    /// Every pane there is, by the root of the checkout it is in.
    var occupants: () -> [String: [Occupant]] = { [:] }
    var onReveal: ((TerminalView) -> Void)?
    var onOpenTab: ((_ root: String) -> Void)?

    private(set) var trees: [Tree] = []
    /// Whether the trees nobody is in are listed too.
    private(set) var showsAll = false
    private var theme: ResolvedTheme?
    private var hovered: Int?
    private var tracking: NSTrackingArea?
    private var targets: [(rect: CGRect, action: Action)] = []

    private enum Action {
        case tree(Tree)
        case occupant(Occupant, Tree)
        case fold
    }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: - PanelBody

    var badge: String? { hasContent ? "\(trees.count)" : nil }
    /// A repository with one checkout has nothing to tell apart.
    var hasContent: Bool { trees.contains { $0.checkout.worktree != nil } }
    var mark: SectionMark { SectionMark(state: trees.contains { $0.contested > 0 } ? .waiting : .idle) }
    var preferredHeight: CGFloat {
        CGFloat(shown.count + (folded == 0 ? 0 : 1)) * rowHeight + 10
    }

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        needsDisplay = true
    }

    func follow(directory: String?, repository: String?) {
        guard isActive else { return }
        let current = directory.flatMap { Checkouts.shared.checkout(for: $0) }
        let standing = current == nil ? [:] : occupants()
        let found = (current.map { Checkouts.shared.all(of: $0) } ?? []).map { checkout in
            Tree(
                checkout: checkout, occupants: standing[checkout.root] ?? [],
                contested: AgentWork.shared.trails(in: checkout.root).contested.count,
                isCurrent: checkout.root == current?.root)
        }
        guard found != trees else { return }
        if found.first?.checkout.common != trees.first?.checkout.common { showsAll = false }
        trees = found
        hovered = nil
        needsDisplay = true
        onChange?()
    }

    /// The trees somebody is in, and the main one; the rest behind a line
    /// that says how many, since a repository collects them.
    var shown: [Tree] { showsAll ? trees : trees.filter(Self.matters) }
    private var folded: Int { trees.count { !Self.matters($0) } }

    private static func matters(_ tree: Tree) -> Bool {
        tree.checkout.worktree == nil || tree.isCurrent || !tree.occupants.isEmpty
    }

    // MARK: - Drawing

    private let pad: CGFloat = 14
    private let rowHeight: CGFloat = 26
    private let square: CGFloat = 9

    override func draw(_ dirtyRect: NSRect) {
        let p = ChangesView.Palette(theme ?? .defaults)
        (p.paper.blended(withFraction: 0.035, of: p.ink) ?? p.paper).setFill()
        bounds.fill()
        targets = []
        var y: CGFloat = 5
        for (index, tree) in shown.enumerated() {
            let row = CGRect(x: 6, y: y, width: bounds.width - 12, height: rowHeight - 2)
            targets.append((row, .tree(tree)))
            drawTree(tree, in: row, hovered: hovered == index, p)
            y += rowHeight
        }
        if folded > 0 {
            let row = CGRect(x: 6, y: y, width: bounds.width - 12, height: rowHeight - 2)
            targets.append((row, .fold))
            text(
                showsAll ? "Show fewer" : "\(folded) more, nobody in them", at: CGPoint(x: pad + 19, y: row.midY),
                size: 11, colour: p.ink(hovered == shown.count ? 0.7 : 0.4), width: row.width)
        }
    }

    private func drawTree(_ tree: Tree, in row: CGRect, hovered: Bool, _ p: ChangesView.Palette) {
        if tree.isCurrent || hovered {
            p.ink(tree.isCurrent ? 0.08 : 0.05).setFill()
            NSBezierPath(roundedRect: row, xRadius: 6, yRadius: 6).fill()
        }
        let lively = tree.isCurrent || !tree.occupants.isEmpty
        let glyph = CGRect(x: pad, y: row.midY - 5, width: 10, height: 10)
        if tree.checkout.worktree == nil {
            // The main checkout: one sheet, where a worktree is two.
            p.ink(lively ? 0.6 : 0.3).setStroke()
            let sheet = NSBezierPath(roundedRect: glyph.insetBy(dx: 1.2, dy: 1.2), xRadius: 1.2, yRadius: 1.2)
            sheet.lineWidth = 1.2
            sheet.stroke()
        } else {
            DirectoryBarView.drawWorktreeGlyph(
                in: glyph, colour: lively ? p.accent : p.ink(0.35))
        }

        // Right to left: who is in it, then whether they have collided.
        var x = row.maxX - 8
        for occupant in tree.occupants.prefix(6).reversed() {
            let size = occupant.mark?.art == nil ? CGSize(width: square, height: square) : occupant.mark!.size
            x -= size.width
            let box = CGRect(
                x: x, y: (row.midY - size.height / 2).rounded(), width: size.width, height: size.height)
            draw(occupant, in: box, p)
            targets.append((box.insetBy(dx: -2.5, dy: -7), .occupant(occupant, tree)))
            x -= 5
        }
        if tree.contested > 0 {
            x -= 9
            p.mixed.setFill()
            NSBezierPath(ovalIn: CGRect(x: x, y: row.midY - 4, width: 8, height: 8)).fill()
            x -= 5
        }

        let left = pad + 19
        let label: (name: String, branch: String?) =
            tree.checkout.worktree.map { DirectoryBarView.label(worktree: $0, branch: tree.checkout.branch) }
            ?? (tree.checkout.repository, tree.checkout.branch)
        let name = Untrusted.text(label.name, limit: 80)
        let used = text(
            name, at: CGPoint(x: left, y: row.midY), size: 12, colour: p.ink(lively ? 0.92 : 0.6),
            weight: tree.isCurrent ? .semibold : .regular, width: max(0, x - left))
        if let branch = label.branch {
            text(
                Untrusted.text(branch, limit: 80), at: CGPoint(x: left + used + 8, y: row.midY), size: 10.5,
                colour: p.ink(0.45), width: max(0, x - left - used - 8))
        }
    }

    /// An agent as its own mark, as on its tab: full while it works, faded
    /// at rest, with the state's colour round it when it wants something. A
    /// pane with no agent is an empty square.
    private func draw(_ occupant: Occupant, in box: CGRect, _ p: ChangesView.Palette) {
        guard let mark = occupant.mark else {
            p.ink(0.4).setStroke()
            let outline = NSBezierPath(roundedRect: box.insetBy(dx: 0.6, dy: 0.6), xRadius: 1.5, yRadius: 1.5)
            outline.lineWidth = 1.2
            outline.stroke()
            return
        }
        mark.draw(x: box.minX, midY: box.midY, alpha: occupant.mood == .idle ? 0.5 : 1, square: box.width)
        let ring: NSColor? =
            switch occupant.mood {
            case .waiting: p.mixed
            case .failed: p.removed
            case .done: p.added
            case .working, .idle: nil
            }
        guard let ring else { return }
        ring.setStroke()
        let edge = NSBezierPath(roundedRect: box.insetBy(dx: -2, dy: -2), xRadius: 3.5, yRadius: 3.5)
        edge.lineWidth = 1.3
        edge.stroke()
    }

    /// Text centred on `point.y`; returns the width it took.
    @discardableResult
    private func text(
        _ string: String, at point: CGPoint, size: CGFloat, colour: NSColor, weight: NSFont.Weight = .regular,
        width: CGFloat
    ) -> CGFloat {
        let attributed = NSAttributedString(
            string: string,
            attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour])
        let measured = attributed.size()
        let shown = min(ceil(measured.width), width)
        guard shown > 0 else { return 0 }
        attributed.draw(
            with: CGRect(x: point.x, y: point.y - measured.height / 2, width: shown, height: ceil(measured.height)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        return shown
    }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    private func target(at event: NSEvent) -> Action? {
        let point = convert(event.locationInWindow, from: nil)
        return targets.last { $0.rect.contains(point) }?.action
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = Int((point.y - 5) / rowHeight)
        let found = point.y >= 5 && row < shown.count + (folded > 0 ? 1 : 0) ? row : nil
        if found != hovered {
            hovered = found
            needsDisplay = true
        }
        switch target(at: event) {
        case .occupant(let occupant, _): toolTip = "\(occupant.name) · \(occupant.mood.rawValue)"
        case .tree(let tree): toolTip = Self.describe(tree)
        case .fold, nil: toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        toolTip = nil
        needsDisplay = true
    }

    static func describe(_ tree: Tree) -> String {
        var parts = [Untrusted.text(TabDetails.abbreviate(tree.checkout.root), limit: 200)]
        if let branch = tree.checkout.branch { parts.append(Untrusted.text(branch, limit: 80)) }
        if tree.contested > 0 {
            parts.append(
                tree.contested == 1 ? "1 file changed by two agents" : "\(tree.contested) files changed by two agents")
        }
        return parts.joined(separator: " · ")
    }

    override func mouseUp(with event: NSEvent) {
        switch target(at: event) {
        case .occupant(let occupant, _): occupant.view.map { onReveal?($0) }
        case .tree(let tree): next(in: tree).map { onReveal?($0) }
        case .fold:
            showsAll.toggle()
            needsDisplay = true
            onChange?()
        case nil: break
        }
    }

    /// The pane a click on a tree's row goes to: the first in it, or the
    /// one after the focused pane, so clicking again goes round them.
    func next(in tree: Tree) -> TerminalView? {
        guard !tree.occupants.isEmpty else { return nil }
        let focused = tree.occupants.firstIndex(where: \.isFocused)
        return tree.occupants[focused.map { ($0 + 1) % tree.occupants.count } ?? 0].view
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let tree: Tree
        switch target(at: event) {
        case .tree(let found), .occupant(_, let found): tree = found
        case .fold, nil: return nil
        }
        let root = tree.checkout.root
        let menu = NSMenu()
        menu.addItem(MenuAction.item("New Tab Here") { [weak self] in self?.onOpenTab?(root) })
        menu.addItem(
            MenuAction.item("Show in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: root)
            })
        menu.addItem(
            MenuAction.item("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(root, forType: .string)
            })
        return menu
    }
}
