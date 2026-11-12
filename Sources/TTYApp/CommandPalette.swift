import AppKit

/// One thing the command palette can do.
public struct PaletteCommand {
    public let title: String
    /// Shown dimmed on the right: a shortcut, or what kind of command it is.
    public let detail: String
    public let run: @MainActor () -> Void

    public init(title: String, detail: String = "", run: @escaping @MainActor () -> Void) {
        self.title = title
        self.detail = detail
        self.run = run
    }
}

/// Ranks titles against what was typed, the way every palette does: the
/// letters in order, not necessarily together, so "spr" finds "Split Right".
public enum PaletteMatcher {
    public struct Match: Equatable {
        public let score: Int
        /// Where in the title each typed character landed, for bolding.
        public let positions: [Int]
    }

    /// Nil when `query`'s characters do not all appear in `title`, in order.
    ///
    /// Greedy from the left, which is not always the best alignment, but a
    /// palette of a hundred short titles does not need an optimal one: a
    /// letter that starts a word wins over the same letter mid-word, a run
    /// of letters wins over scattered ones, and an earlier match wins.
    public static func match(_ query: String, in title: String) -> Match? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return Match(score: 0, positions: []) }
        let haystack = Array(title.lowercased())
        let original = Array(title)

        var positions: [Int] = []
        var score = 0
        var next = 0
        for character in needle {
            // Prefer this character where a word starts, if one is ahead.
            let ahead = haystack.indices.dropFirst(next)
            guard let any = ahead.first(where: { haystack[$0] == character }) else { return nil }
            let start = ahead.first { haystack[$0] == character && startsWord(original, at: $0) }
            let at = (positions.last.map { $0 + 1 } == any) ? any : (start ?? any)

            score += 1
            if startsWord(original, at: at) { score += 8 }
            if let last = positions.last, last + 1 == at { score += 5 }
            score -= min(at - next, 3)
            positions.append(at)
            next = at + 1
        }
        // Shorter titles are closer to what was typed.
        score -= (haystack.count - positions.count) / 8
        return Match(score: score, positions: positions)
    }

    /// The commands that match, best first; ties keep their given order.
    public static func rank(_ commands: [PaletteCommand], by query: String) -> [(PaletteCommand, Match)] {
        commands.enumerated()
            .compactMap { index, command in match(query, in: command.title).map { (index, command, $0) } }
            .sorted { $0.2.score != $1.2.score ? $0.2.score > $1.2.score : $0.0 < $1.0 }
            .map { ($0.1, $0.2) }
    }

    private static func startsWord(_ title: [Character], at index: Int) -> Bool {
        guard index > 0 else { return true }
        let before = title[index - 1]
        return !before.isLetter && !before.isNumber || (before.isLowercase && title[index].isUppercase)
    }
}

/// The palette itself: a field over a list, floated over the window.
///
/// It only reports what the user picked; whoever opened it decides what
/// running a command means and where focus goes afterwards.
@MainActor
public final class CommandPaletteView: NSVisualEffectView, NSTextFieldDelegate,
    NSTableViewDataSource, NSTableViewDelegate
{
    /// Called with the chosen command, after the palette has closed.
    public var onRun: ((PaletteCommand) -> Void)?
    public var onDismiss: (() -> Void)?

    let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private var commands: [PaletteCommand] = []
    private(set) var shown: [(PaletteCommand, PaletteMatcher.Match)] = []

    static let width: CGFloat = 520
    static let rowHeight: CGFloat = 26
    static let visibleRows = 10
    private static let fieldHeight: CGFloat = 40

    public init(commands: [PaletteCommand]) {
        self.commands = commands
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        field.placeholderString = "Type a command"
        field.font = .systemFont(ofSize: 16)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self

        let column = NSTableColumn(identifier: .init("command"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.refusesFirstResponder = true

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        addSubview(field)
        addSubview(scroll)
        filter("")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override var isFlipped: Bool { true }

    /// The height for as many rows as are showing, up to a page.
    var fittingHeight: CGFloat {
        let rows = min(max(shown.count, 1), Self.visibleRows)
        return Self.fieldHeight + CGFloat(rows) * Self.rowHeight + 8
    }

    public override func layout() {
        super.layout()
        field.frame = CGRect(x: 14, y: 10, width: bounds.width - 28, height: 22)
        scroll.frame = CGRect(
            x: 0, y: Self.fieldHeight, width: bounds.width,
            height: bounds.height - Self.fieldHeight - 4)
        table.tableColumns.first?.width = scroll.contentSize.width
    }

    // MARK: - Filtering

    func filter(_ query: String) {
        shown = PaletteMatcher.rank(commands, by: query)
        table.reloadData()
        if !shown.isEmpty {
            table.selectRowIndexes([0], byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        onHeightChange?()
    }

    /// Called when the list grows or shrinks, so the palette can be resized.
    var onHeightChange: (() -> Void)?

    public func controlTextDidChange(_ notification: Notification) { filter(field.stringValue) }

    // Focus leaving the field -- a click on a pane, another tab -- closes it,
    // as a menu closes when you click away.
    public func controlTextDidEndEditing(_ notification: Notification) { onDismiss?() }

    /// Puts `text` in the field as if typed.
    public func type(_ text: String) {
        field.stringValue = text
        filter(text)
    }

    func moveSelection(by step: Int) {
        guard !shown.isEmpty else { return }
        let row = min(max(table.selectedRow + step, 0), shown.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func runSelected() {
        guard shown.indices.contains(table.selectedRow) else { return }
        let command = shown[table.selectedRow].0
        onRun?(command)
    }

    @objc private func clicked() {
        guard table.clickedRow >= 0 else { return }
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        runSelected()
    }

    // The field keeps the keyboard; arrows move through the list, Return
    // runs, Escape closes.
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): moveSelection(by: -1)
        case #selector(NSResponder.moveDown(_:)): moveSelection(by: 1)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            moveSelection(by: -Self.visibleRows)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            moveSelection(by: Self.visibleRows)
        case #selector(NSResponder.insertNewline(_:)): runSelected()
        case #selector(NSResponder.cancelOperation(_:)): onDismiss?()
        default: return false
        }
        return true
    }

    // MARK: - Rows

    public func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let (command, match) = shown[row]
        let cell = (tableView.makeView(withIdentifier: .init("row"), owner: nil) as? PaletteRow) ?? PaletteRow()
        cell.identifier = .init("row")
        cell.show(command, bolding: match.positions)
        return cell
    }
}

/// A command's title, with the letters that matched in bold, and its
/// shortcut or kind on the right.
final class PaletteRow: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .right
        title.lineBreakMode = .byTruncatingTail
        addSubview(title)
        addSubview(detail)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ command: PaletteCommand, bolding positions: [Int]) {
        let size = NSFont.systemFontSize
        let text = NSMutableAttributedString(
            string: command.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
            ])
        let characters = Array(command.title)
        var offset = 0
        var utf16: [Int] = []
        for character in characters {
            utf16.append(offset)
            offset += String(character).utf16.count
        }
        for position in positions where utf16.indices.contains(position) {
            let length = String(characters[position]).utf16.count
            text.addAttribute(
                .font, value: NSFont.boldSystemFont(ofSize: size),
                range: NSRange(location: utf16[position], length: length))
        }
        title.attributedStringValue = text
        detail.stringValue = command.detail
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = title.intrinsicContentSize.height
        let y = (bounds.height - height) / 2
        // A label's intrinsic width rounds down, and clips its last glyph.
        let detailWidth = min(detail.intrinsicContentSize.width.rounded(.up) + 2, bounds.width / 2)
        detail.frame = CGRect(x: bounds.width - detailWidth - 14, y: y, width: detailWidth, height: height)
        title.frame = CGRect(x: 14, y: y, width: detail.frame.minX - 22, height: height)
    }
}
