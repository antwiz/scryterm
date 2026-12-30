import AppKit
import TTYAttention
import TTYTheme

/// The tab bar.
///
/// Drawn rather than assembled from controls, because the point is that a
/// theme decides its shape: where it sits, how big a tab is, whether the
/// active one is marked with a line, a pill or a halo. A stack of NSButtons
/// would make each of those a fight with a control's own idea of how it looks.
@MainActor
public final class TabBarView: NSView {
    public struct Tab: Equatable {
        public let title: String
        public let isActive: Bool
        /// The most urgent attention among the tab's panes.
        public let attention: PaneAttention.Level
        public let progress: PaneAttention.Progress?
        /// Text for each line under the title the theme asks for. A line
        /// with no text is left out.
        public let details: [TabLine: String]
        /// What the tab's panes are doing together, for its sprite.
        public let mood: SpriteMood
        /// Each agent in the tab's panes: a mark each, the
        /// same colour its writes light in the changes panel's tree.
        public let agents: [Agent]
        /// The tab's companion pane, drawn after the agents' swatches as a
        /// hollow square in the colour of the agent it serves.
        public let companion: CompanionSwatch?
        /// The folder's name, dimmed after the title, when the settings ask
        /// for it and it says something the title does not.
        public let folder: String?
        /// 1 for a tab a program in another tab opened, drawn indented under
        /// it; 0 otherwise.
        public let depth: Int
        /// What the tab's programs started beneath themselves: subagents
        /// while they run, and panes an agent opened. A row each, under the
        /// tab's name, in a bar down the side.
        public let rows: [Row]
        /// Whether the tab offers to open its details under its name.
        public let canExpand: Bool
        /// Those details while they are open; nil while the tab is one line.
        public let expansion: [Detail]?
        /// The agents' last minutes, shown under the name of a tab that is
        /// not expanded; empty for none.
        public let trail: [ActivityTrail.Bar]
        /// Whether the tab is lit by how its agents stand.
        public let isLit: Bool

        /// What its light says, when it has one: the most pressing of its
        /// agents, and whose colour to say it in.
        var light: Agent? {
            guard isLit, !agents.isEmpty else { return nil }
            let mood = PaneAttention.Mood.mostPressing(agents.map(\.mood))
            return agents.first { $0.mood == mood }
        }

        public init(
            title: String, isActive: Bool,
            attention: PaneAttention.Level = .none, progress: PaneAttention.Progress? = nil,
            details: [TabLine: String] = [:], mood: SpriteMood = .idle, agents: [Agent] = [],
            companion: CompanionSwatch? = nil, folder: String? = nil, depth: Int = 0, rows: [Row] = [],
            canExpand: Bool = false, expansion: [Detail]? = nil, trail: [ActivityTrail.Bar] = [], isLit: Bool = false
        ) {
            self.title = title
            self.isActive = isActive
            self.attention = attention
            self.progress = progress
            self.details = details
            self.mood = mood
            self.agents = agents
            self.companion = companion
            self.folder = folder
            self.depth = depth
            self.rows = rows
            self.canExpand = canExpand
            self.expansion = expansion
            self.trail = trail
            self.isLit = isLit
        }
    }

    /// A tab's companion: its colour, whether an agent running in it has
    /// paused it, and whether an agent read it a moment ago.
    public struct CompanionSwatch: Equatable {
        public let colour: NSColor
        public let paused: Bool
        public let lit: Bool

        public init(colour: NSColor, paused: Bool, lit: Bool) {
            self.colour = colour
            self.paused = paused
            self.lit = lit
        }
    }

    /// An agent on a tab: whose mark, and how it stands.
    public struct Agent: Equatable {
        public let mark: AgentMark
        public let mood: PaneAttention.Mood

        public init(mark: AgentMark, mood: PaneAttention.Mood = .idle) {
            self.mark = mark
            self.mood = mood
        }
    }

    /// One line of an expanded tab.
    public struct Detail: Equatable {
        public enum Kind: Equatable {
            /// The folder and branch.
            case place
            /// A pane: who is in it, and how it stands.
            case pane
            /// Why the pane above wants the user.
            case reason
            /// A subagent of the pane above.
            case subagent
            /// How the pane's agent spent the last minutes.
            case trail
            /// Something quieter: the last turn, or how many lines are left out.
            case note
        }
        public let kind: Kind
        public let text: String
        /// At the line's end: the state and for how long.
        public let trailing: String
        public let mood: PaneAttention.Mood

        /// The mark of the agent in a pane, after its name: which of the
        /// tab's creatures this one is.
        let mark: AgentMark?
        let bars: [ActivityTrail.Bar]

        public init(
            _ kind: Kind, _ text: String, trailing: String = "", mood: PaneAttention.Mood = .idle,
            mark: AgentMark? = nil
        ) {
            self.kind = kind
            self.text = text
            self.trailing = trailing
            self.mood = mood
            self.mark = mark
            bars = []
        }

        /// `mark` is whose, for the colour of the time it worked.
        init(trail bars: [ActivityTrail.Bar], mark: AgentMark? = nil) {
            kind = .trail
            text = ""
            trailing = ""
            mood = .idle
            self.mark = mark
            self.bars = bars
        }
    }

    /// One line under a tab: a subagent, or a pane an agent opened.
    public struct Row: Equatable {
        public enum Kind: Equatable { case subagent, pane }
        public let kind: Kind
        public let name: String
        public let mood: PaneAttention.Mood

        public init(_ kind: Kind, name: String, mood: PaneAttention.Mood) {
            self.kind = kind
            self.name = name
            self.mood = mood
        }
    }

    /// A scheduled job, listed under the tabs down a side. Its runs are tabs
    /// of their own, above; this says when it next runs, or why it will not.
    public struct ScheduledJob: Equatable {
        public let name: String
        /// "in 2h", "paused", "running": a word or two, never a sentence.
        public let label: String
        /// Its latest run's state, or waiting while its file needs approval.
        public let mood: PaneAttention.Mood
        /// How far it is from its last due time to its next, for the clock's
        /// hand.
        public let progress: Double
        public let paused: Bool

        public init(
            name: String, label: String, mood: PaneAttention.Mood = .idle, progress: Double = 0, paused: Bool = false
        ) {
            self.name = name
            self.label = label
            self.mood = mood
            self.progress = progress
            self.paused = paused
        }
    }

    /// The app's scheduled jobs, drawn under the tabs when the bar runs down
    /// a side; across the top there is no room, and the side panel has them.
    public var jobs: [ScheduledJob] = [] {
        didSet { if jobs != oldValue { needsDisplay = true } }
    }
    /// A job's line was clicked, with its name; nil for the line counting
    /// the ones not listed.
    var onSelectJob: ((String?) -> Void)?
    /// Where each job's line landed, by name (nil for the count), from the
    /// last draw.
    private var jobFrames: [(rect: CGRect, name: String?)] = []
    private var hoveredJob: CGRect?

    /// The buttons at the foot of a sidebar.
    enum FooterButton { case changelog, help, settings }
    /// The version the changelog's newest section is for, shown beside
    /// "What's new"; nil when the app has no changelog to show.
    var version: String? {
        didSet { if version != oldValue { needsDisplay = true } }
    }
    /// The pointer came onto "What's new", or left it; it opens the
    /// changelog's card, as resting on a tab opens its activity.
    var onHoverChangelog: ((Bool) -> Void)?
    /// "What's new" was clicked, which opens its card at once.
    var onShowChangelog: (() -> Void)?
    /// The question mark was clicked.
    var onOpenHelp: (() -> Void)?
    /// The gear was clicked.
    var onOpenSettings: (() -> Void)?
    private(set) var hoveredFooter: FooterButton?

    /// The plus was clicked.
    var onNewTab: (() -> Void)?
    private(set) var hoveringNewTab = false

    public var tabs: [Tab] = [] {
        didSet {
            needsDisplay = true
            placeSprites()
            updateSpinner()
        }
    }

    /// The tab under the pointer, and whether the pointer is on its close
    /// button: what the bar lights up so a click is never a guess.
    private(set) var hovered: Int?
    /// The clock everything that moves is a function of, for a test to hold.
    var now: () -> TimeInterval = { Date().timeIntervalSinceReferenceDate }
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// How often the bar is redrawn while something on it moves; nil when
    /// nothing does.
    var motionInterval: TimeInterval? { spinnerTimer?.timeInterval }
    private var hoveringClose = false
    private(set) var hoveringExpand = false
    private var tracking: NSTrackingArea?

    /// Which of a working tab's spinner dots is brightest. Ticks only while
    /// something on it moves; a still bar runs no timer.
    private var spinnerPhase = 0
    private var spinnerTimer: Timer?

    /// A sprite inside each tab, tracking that tab's panes. Its own view per
    /// tab, over the drawn bar, so it animates without redrawing the bar.
    public var spriteStyle: SpriteStyle? {
        didSet { if spriteStyle != oldValue { placeSprites() } }
    }
    private var sprites: [SpriteView] = []
    /// What the tab at an index can tell its sprite, asked on a click.
    var spriteFacts: ((Int) -> SpriteSpeech.Facts)?
    var firstSprite: SpriteView? { sprites.first }

    /// Pixel art between neighbouring tabs; the gap grows to fit it.
    var separator: Ornament? {
        didSet {
            needsDisplay = true
            placeSprites()
        }
    }
    /// Pixel art along the edge the bar meets the panes.
    var seam: Ornament? {
        didSet { needsDisplay = true }
    }
    /// The theme's own marks, drawn in place of the built-in pixel marks.
    var icons: ThemeIcons? {
        didSet { needsDisplay = true }
    }

    /// Points per ornament pixel. A pixel-art bar paints at a point per
    /// bitmap pixel, so there an ornament pixel is whole points; elsewhere,
    /// whole device pixels, as a sprite's is.
    private func ornamentPixel(_ ornament: Ornament) -> CGFloat {
        guard style.pixel > 0 else {
            return ornament.pixel(backing: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
        }
        return ornament.pixel(backing: 1)
    }

    /// The separator runs across the bar: along a column of tabs it is
    /// horizontal, along a row of them vertical.
    private var separatorDirection: Ornament.Direction { style.isVertical ? .horizontal : .vertical }

    private var gap: CGFloat {
        let ornament = separator.map { $0.thickness(separatorDirection, pixel: ornamentPixel($0)) } ?? 0
        return max(CGFloat(style.gap), ornament)
    }

    public var style: TabBarStyle = .init() {
        didSet { needsDisplay = true }
    }

    /// Fallback colours, taken from the terminal palette so a theme that says
    /// nothing about tabs still gets a bar that belongs to it.
    public var fallbackBackground: NSColor = .windowBackgroundColor {
        didSet { needsDisplay = true }
    }
    public var fallbackForeground: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }
    public var fallbackAccent: NSColor = .controlAccentColor {
        didSet { needsDisplay = true }
    }

    /// Called when a tab is clicked, with its index.
    public var onSelect: ((Int) -> Void)?
    /// Called when a tab's close affordance is clicked.
    public var onClose: ((Int) -> Void)?
    /// A tab's chevron was clicked: open its details, or close them.
    var onToggleExpanded: ((Int) -> Void)?
    /// The pointer moved onto a tab, or off the last one.
    var onHover: ((Int?) -> Void)?

    public override var isFlipped: Bool { true }

    /// Where each tab landed, recomputed on every draw so hit testing and
    /// drawing can never disagree about which tab is where.
    private var tabFrames: [CGRect] = []

    // MARK: - Geometry

    /// How thick the bar is: height when horizontal, width when vertical.
    public var thickness: CGFloat {
        guard isVisible(tabCount: tabs.count) else { return 0 }
        // Across the top or bottom, the bar grows to hold every line a tab
        // shows; the size is a minimum. Down a side, its width is the size
        // and long lines truncate.
        let size = sizeOverride ?? CGFloat(style.size)
        return style.isVertical ? size : max(size, contentHeight + 2 * CGFloat(style.barPadding))
    }

    /// The size someone dragged the bar to, instead of the theme's.
    public var sizeOverride: CGFloat? {
        didSet { if sizeOverride != oldValue { needsDisplay = true } }
    }

    /// The height a tab needs for every line the theme configures, whether
    /// or not each has text now -- so the bar holds still as a directory or
    /// a status comes and goes.
    var contentHeight: CGFloat { height(of: style.lines) }

    /// The height a tab needs for these lines, with a margin above and below
    /// the block so they never touch its edge.
    private func height(of lines: [TabLine]) -> CGFloat {
        let heights = lines.map { line in
            ceil(Self.font(for: line, style: style, bold: false).boundingRectForFont.height)
                + 2 * bannerPadding(line).height
        }
        let spacing = CGFloat(style.lineSpacing) * CGFloat(max(0, heights.count - 1))
        return heights.reduce(0, +) + spacing + 12
    }

    /// The part of a vertical tab that holds its name and lines, above any
    /// rows.
    private func headHeight(of tab: Tab) -> CGFloat {
        max(CGFloat(style.tabSize), height(of: shownLines(tab)))
    }

    /// The rows a tab shows: as many as fit the limit, the last saying how
    /// many more there are when there are more.
    func shownRows(_ tab: Tab) -> [Row] {
        // An expanded tab lists its subagents among its details.
        guard style.isVertical, tab.expansion == nil, !tab.rows.isEmpty else { return [] }
        guard tab.rows.count > Self.rowLimit else { return tab.rows }
        let more = tab.rows.count - (Self.rowLimit - 1)
        return Array(tab.rows.prefix(Self.rowLimit - 1)) + [Row(.subagent, name: "\(more) more", mood: .idle)]
    }

    private var rowHeight: CGFloat {
        ceil(Self.font(for: .directory, style: style, bold: false).boundingRectForFont.height) + 3
    }

    private func rowsHeight(of tab: Tab) -> CGFloat {
        let rows = shownRows(tab)
        return rows.isEmpty ? 0 : CGFloat(rows.count) * rowHeight + 6
    }

    /// The lines each expanded tab shows: all it has, up to the limit, or
    /// as many as the sidebar has room for above its foot. The tab in front
    /// is served first. A tab that must leave lines out says how many.
    private func shownDetails(in area: CGRect) -> [[Detail]] {
        var shown: [[Detail]] = Array(repeating: [], count: tabs.count)
        guard style.isVertical, tabs.contains(where: { !lines(under: $0).isEmpty }) else { return shown }
        let line = rowHeight
        let names = tabs.reduce(0) { $0 + headHeight(of: $1) + rowsHeight(of: $1) + gap }
        // The plus keeps its place under the last tab.
        var room = area.height - names - jobRowHeight
        let front = tabs.firstIndex(where: \.isActive)
        let order = (front.map { [$0] } ?? []) + tabs.indices.filter { $0 != front }
        for index in order {
            let all = lines(under: tabs[index])
            guard !all.isEmpty else { continue }
            let tab = CGRect(x: area.minX, y: 0, width: area.width, height: line)
            let details = all.flatMap { wrapped($0, to: detailSpan(in: indented(tab, tabs[index]))) }
            var fits = 0
            var used = Self.detailMargin
            while fits < min(details.count, Self.detailLimit), used + height(of: details[fits]) <= room {
                used += height(of: details[fits])
                fits += 1
            }
            guard fits > 0 else { continue }
            if details.count <= fits {
                shown[index] = details
            } else {
                // The last line that fits says how much did not. What it
                // stands in for, a trail's height aside, is as tall.
                let kept = details.prefix(fits - 1)
                let left = details.dropFirst(kept.count).filter { $0.kind != .trail }.count
                shown[index] = left == 0 ? Array(kept) : kept + [Detail(.note, "\(left) more")]
            }
            room -= detailsHeight(shown[index])
        }
        return shown
    }

    private func height(of detail: Detail) -> CGFloat {
        detail.kind == .trail ? CGFloat(ActivityTrail.steps + 1) * artPixel + 6 : rowHeight
    }

    private func detailsHeight(_ details: [Detail]) -> CGFloat {
        details.isEmpty ? 0 : details.reduce(Self.detailMargin) { $0 + height(of: $1) }
    }

    /// What a tab lists under its name: its details while it is expanded,
    /// else its trail, when it keeps one.
    private func lines(under tab: Tab) -> [Detail] {
        tab.expansion ?? (tab.trail.isEmpty ? [] : [Detail(trail: tab.trail, mark: tab.agents.first?.mark)])
    }

    /// What a pane wants of the user is worth reading whole, so it may take
    /// a second line; everything else is cut to one.
    private func wrapped(_ detail: Detail, to span: (left: CGFloat, right: CGFloat)) -> [Detail] {
        guard detail.kind == .reason else { return [detail] }
        let font = Self.font(for: .directory, style: style, bold: false)
        func fits(_ text: String) -> Bool {
            NSAttributedString(string: text, attributes: [.font: font]).size().width <= span.right - span.left
        }
        guard !fits(detail.text) else { return [detail] }
        let words = detail.text.split(separator: " ")
        var count = 0
        while count < words.count, fits(words[...count].joined(separator: " ")) { count += 1 }
        guard count > 0, count < words.count else { return [detail] }
        return [words[..<count], words[count...]].map {
            Detail(.reason, $0.joined(separator: " "), mood: detail.mood)
        }
    }

    /// Where an expanded tab's words start and end: under its name, and at
    /// its padding.
    private func detailSpan(in tab: CGRect) -> (left: CGFloat, right: CGFloat) {
        let inset = max(6, CGFloat(style.padding) / 2)
        let column = inset + labelColumn + marksWidth(squareColumns)
        return (tab.minX + max(inset + Self.spinnerSize + 8, column), tab.maxX - inset - 2)
    }

    /// The most lines an expanded tab lists, however many panes it has.
    static let detailLimit = 9
    private static let detailMargin: CGFloat = 8

    /// More rows than this under one tab and the rest are counted, not
    /// listed: a tab is a line in a list, not the list.
    static let rowLimit = 4
    /// How far a child tab sits in from the tab that opened it.
    static let childIndent: CGFloat = 14

    /// The lines a tab draws: the title, and each detail that has text now.
    private func shownLines(_ tab: Tab) -> [TabLine] {
        style.lines.filter { $0 == .title || !(tab.details[$0] ?? "").isEmpty }
    }

    /// The font a line is drawn in: the title's own, or a detail's, which
    /// defaults to the title's family two points smaller.
    static func font(for line: TabLine, style: TabBarStyle, bold: Bool) -> NSFont {
        guard line != .title else {
            return font(family: style.fontFamily, size: CGFloat(style.fontSize), bold: bold)
        }
        let detail = style.details[line] ?? TabDetailStyle()
        return font(
            family: detail.fontFamily ?? style.fontFamily,
            size: CGFloat(detail.fontSize ?? max(7, style.fontSize - 2)),
            bold: detail.bold
        )
    }

    public func isVisible(tabCount: Int) -> Bool {
        guard style.position != .hidden else { return false }
        return tabCount > 1 || style.showWithSingleTab
    }

    /// Where a sidebar lists its tabs: inside its padding, above its foot.
    private var tabArea: CGRect {
        let padding = CGFloat(style.barPadding)
        var area = bounds.insetBy(dx: padding, dy: padding)
        area.size.height = max(1, area.height - footerHeight)
        return area
    }

    /// A tab's strip of the list: a child is set in under its opener.
    private func indented(_ row: CGRect, _ tab: Tab) -> CGRect {
        let indent = tab.depth > 0 ? Self.childIndent : 0
        return CGRect(x: row.minX + indent, y: row.minY, width: max(1, row.width - indent), height: row.height)
    }

    private func layoutTabs() -> [CGRect] {
        guard !tabs.isEmpty else { return [] }
        let gap = self.gap
        if style.isVertical {
            let area = tabArea
            // Down a side: a list, each tab as tall as the lines it has to
            // show and at least `tab-size`. The bar's width does not change
            // with them, so nothing reflows; a status appearing only moves
            // the tabs below. The height is never derived from the bar's
            // width, which would make a wide sidebar give enormously tall tabs.
            // A child tab is indented under the tab that opened it, and its
            // rows add to its height below the name, which keeps its place.
            var y = area.minY
            let details = shownDetails(in: area)
            return zip(tabs, details).map { tab, details in
                let opened = detailsHeight(details)
                let height = headHeight(of: tab) + rowsHeight(of: tab) + opened
                defer { y += height + gap }
                return indented(CGRect(x: area.minX, y: y, width: area.width, height: height), tab)
            }
        }

        let padding = CGFloat(style.barPadding)
        let area = bounds.insetBy(dx: padding, dy: padding)

        // Across: share the width evenly, which keeps the bar stable as tabs
        // come and go rather than having labels shift under the pointer.
        // The plus has the trailing end.
        let total = area.width - Self.newTabWidth - gap * CGFloat(tabs.count)
        let width = max(1, total / CGFloat(tabs.count))
        return tabs.indices.map { index in
            CGRect(
                x: area.minX + CGFloat(index) * (width + gap),
                y: area.minY,
                width: width,
                height: max(1, area.height)
            )
        }
    }

    /// How wide the plus is in a bar across the top or bottom.
    private static let newTabWidth: CGFloat = 28

    /// The plus, where the next tab will go: a line under the last tab of a
    /// sidebar, the trailing end of a bar across. Nil when a sidebar's tabs
    /// leave no room above its foot, rather than lie over either.
    func layoutNewTab(after tabs: [CGRect]) -> CGRect? {
        guard let last = tabs.last else { return nil }
        let padding = CGFloat(style.barPadding)
        let area = bounds.insetBy(dx: padding, dy: padding)
        guard style.isVertical else {
            return CGRect(
                x: area.maxX - Self.newTabWidth, y: area.minY, width: Self.newTabWidth, height: max(1, area.height))
        }
        let rect = CGRect(x: area.minX, y: last.maxY + gap, width: area.width, height: jobRowHeight)
        return rect.maxY <= area.maxY - footerHeight ? rect : nil
    }

    /// More jobs than this and the last line counts the rest, which the side
    /// panel lists: the tabs come first.
    static let jobLimit = 6

    private var jobRowHeight: CGFloat { max(20, rowHeight + 6) }

    /// Room the footer takes at the foot of a sidebar, its rule included.
    private var footerHeight: CGFloat { style.isVertical ? jobRowHeight + 10 : 0 }

    /// "What's new", the question mark and the gear, along the foot of a
    /// sidebar; nothing across the top or bottom, where Help and Settings
    /// are in the menu.
    func layoutFooter() -> (changelog: CGRect?, help: CGRect, settings: CGRect)? {
        guard style.isVertical else { return nil }
        let area = bounds.insetBy(dx: CGFloat(style.barPadding), dy: CGFloat(style.barPadding))
        let height = jobRowHeight
        let y = area.maxY - height
        // Held in from the edge as far as the labels are from theirs.
        let settings = CGRect(x: area.maxX - height - 4, y: y, width: height, height: height)
        let help = settings.offsetBy(dx: -height, dy: 0)
        let changelog =
            version == nil
            ? nil : CGRect(x: area.minX, y: y, width: max(1, help.minX - 4 - area.minX), height: height)
        return (changelog, help, settings)
    }

    /// As many agent squares as any tab has: every tab keeps room for them,
    /// so names line up whether or not a tab has an agent in it.
    private var squareColumns: Int {
        guard style.isVertical else { return 0 }
        return tabs.map { min($0.agents.count, Self.swatchLimit) + ($0.companion == nil ? 0 : 1) }.max() ?? 0
    }

    /// How wide each agent's mark is: a creature's width once any is one,
    /// so the marks of every tab stand in the same columns.
    private var markWidth: CGFloat {
        tabs.contains { $0.agents.contains { $0.mark.art != nil } } ? emblemWidth : Self.swatchSize
    }

    /// A creature's pixel, which on a pixel-art bar is the bar's own.
    private var emblemCell: CGFloat { style.pixel > 0 ? CGFloat(style.pixel) : AgentMark.cell }
    private var emblemWidth: CGFloat { CGFloat(AgentMark.columns) * emblemCell }

    /// The pixel the light and the trail are drawn in.
    private var artPixel: CGFloat { style.pixel > 0 ? CGFloat(style.pixel) : RowWave.pixel }

    /// A colour on the tab it is drawn on, moved toward white or black until
    /// it can be made out there. A theme can keep a dark bar by day, when an
    /// agent's colour is one chosen for its pale page.
    private func standing(_ colour: NSColor, on ground: NSColor, by ratio: Double) -> NSColor {
        func flat(_ colour: NSColor, over ground: ThemeColor) -> ThemeColor {
            guard let c = colour.usingColorSpace(.sRGB) else { return ground }
            func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
            return ground.mixed(
                with: ThemeColor(red: byte(c.redComponent), green: byte(c.greenComponent), blue: byte(c.blueComponent)),
                Double(c.alphaComponent))
        }
        let bar = flat(fallbackBackground, over: ThemeColor(red: 0, green: 0, blue: 0))
        let ground = flat(ground, over: flat(style.background.map(Self.color) ?? fallbackBackground, over: bar))
        let found = flat(colour, over: ground)
        guard found.contrast(with: ground) < ratio else { return colour }
        let (white, black) = (
            ThemeColor(red: 255, green: 255, blue: 255), ThemeColor(red: 0, green: 0, blue: 0)
        )
        let toward = ground.contrast(with: white) >= ground.contrast(with: black) ? white : black
        for step in 1...10 {
            let moved = found.mixed(with: toward, Double(step) / 10)
            if moved.contrast(with: ground) >= ratio { return Self.color(moved) }
        }
        return Self.color(toward)
    }

    /// The room `count` marks take, and the air after them.
    private func marksWidth(_ count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * (markWidth + 3) + 4
    }

    /// Where "What's new" and the version go. The words line up with the
    /// tabs' names while there is room, and move towards their mark when
    /// the squares leave too little; the version goes before a word is cut.
    func layoutFooterText() -> (label: CGRect, version: CGRect?)? {
        guard let rect = layoutFooter()?.changelog, let version else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.font(for: .directory, style: style, bold: false)]
        let label = NSAttributedString(string: Self.changelogLabel, attributes: attributes).size()
        let height = ceil(label.height)
        let y = (rect.midY - height / 2).rounded()
        let padding = CGFloat(style.padding)
        let first = rect.minX + padding + max(0, labelColumn - padding / 2)
        let aligned = rect.minX + padding + max(0, labelColumn + marksWidth(squareColumns) - padding / 2)
        let end = rect.maxX - max(6, padding / 2)
        let numberX = end - ceil(NSAttributedString(string: version, attributes: attributes).size().width)
        let showsVersion = first + ceil(label.width) <= numberX - 8
        let limit = showsVersion ? numberX - 8 : end
        let x = max(first, min(aligned, limit - ceil(label.width)))
        return (
            CGRect(x: x, y: y, width: max(0, min(ceil(label.width), limit - x)), height: height),
            showsVersion ? CGRect(x: numberX, y: y, width: end - numberX, height: height) : nil
        )
    }

    /// The heading and a line per job, below the tabs and the plus; nothing across
    /// the top or bottom, or with no jobs.
    private func layoutJobs(below tabs: [CGRect]) -> (heading: CGRect, rows: [(rect: CGRect, name: String?)])? {
        guard style.isVertical, !jobs.isEmpty else { return nil }
        let area = bounds.insetBy(dx: CGFloat(style.barPadding), dy: CGFloat(style.barPadding))
        var y = (layoutNewTab(after: tabs)?.maxY ?? tabs.last?.maxY ?? area.minY) + 14
        let heading = CGRect(x: area.minX, y: y, width: area.width, height: rowHeight + 4)
        y = heading.maxY
        let listed: [String?] =
            jobs.count > Self.jobLimit ? jobs.prefix(Self.jobLimit - 1).map(\.name) + [nil] : jobs.map(\.name)
        let rows = listed.map { name in
            defer { y += jobRowHeight }
            return (rect: CGRect(x: area.minX, y: y, width: area.width, height: jobRowHeight), name: name)
        }
        return (heading, rows)
    }

    // MARK: - Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let pixel = CGFloat(max(0, style.pixel))
        guard pixel > 0 else {
            paint(ChromePainter(context: context, pixel: 0))
            return
        }

        // Pixel art: the bar is drawn at one bitmap pixel per point with
        // antialiasing off, then enlarged with nearest sampling. On a Retina
        // display every point is a crisp block. Shapes use a coarser lattice
        // of `pixel` points, which the painter enforces. Text is held back
        // and drawn over the result at full resolution, unless the theme
        // asks for `pixel-text`: aliased at 1x it has the look of a pixel
        // font, and at label sizes it is barely legible.
        let width = Int(ceil(bounds.width))
        let height = Int(ceil(bounds.height))
        guard width > 0, height > 0,
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return }
        // Flipped to match the view, so one drawing path serves both.
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: 1, y: -1)
        bitmap.setShouldAntialias(false)
        bitmap.setAllowsAntialiasing(false)
        bitmap.setShouldSmoothFonts(false)
        bitmap.interpolationQuality = .none

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        let text = style.pixelText ? nil : ChromePainter.DeferredText()
        paint(ChromePainter(context: bitmap, pixel: pixel, deferredText: text))
        NSGraphicsContext.current = previous

        guard let image = bitmap.makeImage() else { return }
        context.saveGState()
        context.interpolationQuality = .none
        // An image draws top-up; the view is flipped, so flip it back.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.restoreGState()
        text?.replay(through: ChromePainter(context: context, pixel: 0))
    }

    private func paint(_ painter: ChromePainter) {
        let background = style.background.map(Self.color) ?? fallbackBackground
        painter.fill(.rect(bounds), background)

        tabFrames = layoutTabs()
        let details = shownDetails(in: tabArea)
        let accent = style.indicatorColor.map(Self.color) ?? fallbackAccent
        let activeBackground = style.activeBackground.map(Self.color)
        let inactiveBackground = style.inactiveBackground.map(Self.color)
        let activeForeground = style.activeForeground.map(Self.color) ?? fallbackForeground
        let inactiveForeground =
            style.inactiveForeground.map(Self.color)
            ?? fallbackForeground.withAlphaComponent(0.55)
        let radius = CGFloat(style.cornerRadius)
        // Down a side the labels are a column, so every tab keeps room for
        // the widest leading mark any of them might show; otherwise a title
        // jumps sideways as its badge comes and goes.
        let column = style.isVertical ? labelColumn : 0
        let squares = squareColumns

        for (index, tab) in tabs.enumerated() where index < tabFrames.count {
            let frame = tabFrames[index]
            // Within a vertical tab, the name and its lines keep the tab's
            // own height and its rows go below.
            let head =
                style.isVertical
                ? CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: headHeight(of: tab)) : frame
            if style.isVertical, tab.depth > 0 {
                drawBranch(to: head, color: inactiveForeground.withAlphaComponent(0.35), painter: painter)
            }

            if tab.isActive {
                drawActiveBackground(
                    in: frame, radius: radius, fill: activeBackground, accent: accent, painter: painter
                )
            } else if let fill = stateColors(tab.attention)?.background.map(Self.color)
                ?? inactiveBackground
            {
                // Unset means the bar shows through, which is how a theme
                // gets tabs that are only labels.
                painter.fill(.rect(frame, radius: radius), fill)
            }

            let ground =
                (tab.isActive
                    ? activeBackground
                    : stateColors(tab.attention)?.background.map(Self.color) ?? inactiveBackground) ?? background
            var color =
                tab.isActive
                ? activeForeground
                : stateColors(tab.attention)?.foreground.map(Self.color) ?? inactiveForeground
            if index == hovered, !tab.isActive {
                // Under the pointer: a wash of the tab's own text colour.
                painter.fill(.rect(frame, radius: radius), color.withAlphaComponent(0.08))
            }
            let working = tab.mood == .working
            let inset = max(6, CGFloat(style.padding) / 2)
            let badge = badgeStyle(tab.attention)
            let showsClose = index == hovered && tabs.count > 1
            // A working tab shows a spinner where its badge would go: the
            // badge's quieter states say less than "this is running".
            let marks: CGFloat = max(
                column,
                working
                    ? Self.spinnerSize + 9
                    : badge?.position == .leading ? badge.map { CGFloat($0.size + $0.glow * 4) + 7 } ?? 0 : 0)
            // Each agent's swatch after the mark: who, beside how it is.
            let swatches = Array(tab.agents.prefix(Self.swatchLimit))
            // Beside its name rather than at the tab's edge, a mark on its
            // own needs the air a square would have given it.
            let air: CGFloat = style.groupsMarks && marks > 0 && swatches.isEmpty && tab.companion == nil ? 4 : 0
            let leading =
                marks + air + marksWidth(max(swatches.count + (tab.companion == nil ? 0 : 1), squares))
            var trailing: CGFloat =
                !working && badge?.position == .trailing
                ? badge.map { CGFloat($0.size + $0.glow * 4) + 7 } ?? 0 : 0
            let showsChevron = index == hovered && tab.canExpand
            let buttons = (showsClose ? 1 : 0) + (showsChevron ? 1 : 0)
            if buttons > 0 { trailing = max(trailing, CGFloat(buttons) * (Self.closeSize + 2) + 8) }
            let bold = tab.isActive ? style.activeBold : style.bold
            // Across, a tab of one line is centred with its marks as one
            // group: at the tab's edge, they read as the last tab's.
            let shift = groupShift(tab, in: frame, bold: bold, leading: leading, trailing: trailing)
            let marked = CGRect(
                x: frame.minX + shift, y: frame.minY, width: frame.width - shift, height: frame.height)
            if let light = tab.light {
                let words = marked.minX + inset + leading + (style.isVertical ? 0 : inset)
                let lit = drawLight(light, of: tab, in: head, to: words, on: ground, radius: radius, painter: painter)
                // A tab that wants the user is not one to read in a faded
                // colour, nor over a light it cannot be read on.
                if light.mood == .waiting { color = color.withAlphaComponent(1) }
                color = standing(color, on: lit, by: 4.5)
            }
            let title = drawLabel(
                tab, in: style.groupsMarks ? marked : head, color: color,
                bold: bold,
                leadingReserve: leading,
                trailingReserve: trailing,
                painter: painter
            )
            // Down a side a mark belongs to its title, as a list's bullet
            // does; across, to the tab, whose lines are centred under it.
            let markY = style.isVertical ? title ?? head.midY : frame.midY
            if working {
                drawSpinner(
                    in: marked, centreY: markY, color: style.indicatorColor.map(Self.color) ?? color,
                    painter: painter)
            } else if let badge {
                drawBadge(
                    badge, in: marked, centreY: markY, fade: tab.mood == .failed ? failureColour : color,
                    painter: painter, failed: tab.mood == .failed,
                    part: tab.mood == .failed
                        ? .markFailed
                        : tab.attention == .alert
                            ? .markWaiting : tab.attention == .finished ? .markDone : .markActivity)
            }
            for (i, swatch) in swatches.enumerated() {
                let x = marked.minX + inset + marks + CGFloat(i) * (markWidth + 3)
                draw(swatch, x: x, midY: markY, on: ground, painter: painter)
            }
            if let companion = tab.companion {
                let x = marked.minX + inset + marks + CGFloat(swatches.count) * (markWidth + 3)
                drawCompanion(
                    companion, at: CGPoint(x: x.rounded(), y: (markY - Self.swatchSize / 2).rounded()),
                    painter: painter)
            }
            drawRows(shownRows(tab), of: tab, below: head, column: inset + marks, color: color, painter: painter)
            drawDetails(
                details[index], of: tab,
                below: CGRect(x: head.minX, y: head.minY, width: head.width, height: head.height + rowsHeight(of: tab)),
                color: color, on: ground, painter: painter)
            if showsClose {
                drawClose(in: head, color: color, lit: hoveringClose, painter: painter)
            }
            if showsChevron {
                drawChevron(up: tab.expansion != nil, in: head, color: color, lit: hoveringExpand, painter: painter)
            }
            if let progress = tab.progress {
                drawProgress(progress, in: frame, accent: accent, painter: painter)
            }
        }
        drawNewTab(
            color: inactiveForeground, radius: radius, leading: column + marksWidth(squares),
            painter: painter)
        drawJobs(
            color: inactiveForeground, accent: accent, radius: radius,
            leading: column + marksWidth(squares), painter: painter)
        drawFooter(color: inactiveForeground, accent: accent, radius: radius, painter: painter)

        if let border = style.borderColor.map(Self.color), style.borderWidth > 0 {
            let width = CGFloat(style.borderWidth)
            // Along the edge the bar meets the terminal, so it reads as a
            // seam between the two rather than an outline around the bar.
            let seam: CGRect? =
                switch style.position {
                case .top: CGRect(x: 0, y: bounds.maxY - width, width: bounds.width, height: width)
                case .bottom: CGRect(x: 0, y: 0, width: bounds.width, height: width)
                case .left: CGRect(x: bounds.maxX - width, y: 0, width: width, height: bounds.height)
                case .hidden: nil
                }
            if let seam { painter.fill(.rect(seam), border) }
        }
        paintOrnaments(painter)
    }

    private func paintOrnaments(_ painter: ChromePainter) {
        if let separator {
            let pixel = ornamentPixel(separator)
            // In each gap, and after the last tab of a column, where the bar
            // carries on below and the last entry would otherwise float.
            for (index, frame) in tabFrames.enumerated() {
                let last = index == tabFrames.count - 1
                if last && !style.isVertical { continue }
                let band =
                    style.isVertical
                    ? CGRect(x: frame.minX, y: frame.maxY, width: frame.width, height: gap)
                    : CGRect(x: frame.maxX, y: frame.minY, width: gap, height: frame.height)
                painter.ornament(separator) { context in
                    separator.drawRule(in: band, separatorDirection, pixel: pixel, context: context)
                }
            }
        }
        if let seam {
            let pixel = ornamentPixel(seam)
            let direction: Ornament.Direction = style.position == .left ? .vertical : .horizontal
            let thickness = seam.thickness(direction, pixel: pixel)
            let band: CGRect? =
                switch style.position {
                case .top: CGRect(x: 0, y: bounds.maxY - thickness, width: bounds.width, height: thickness)
                case .bottom: CGRect(x: 0, y: 0, width: bounds.width, height: thickness)
                case .left: CGRect(x: bounds.maxX - thickness, y: 0, width: thickness, height: bounds.height)
                case .hidden: nil
                }
            if let band {
                painter.ornament(seam) { context in
                    seam.drawRule(in: band, direction, pixel: pixel, context: context)
                }
            }
        }
    }

    private func drawActiveBackground(
        in frame: CGRect,
        radius: CGFloat,
        fill: NSColor?,
        accent: NSColor,
        painter: ChromePainter
    ) {
        let thickness = CGFloat(style.indicatorThickness)

        switch style.indicator {
        case .none:
            if let fill { painter.fill(.rect(frame, radius: radius), fill) }

        case .underline:
            if let fill { painter.fill(.rect(frame), fill) }
            // The line sits on the edge nearest the terminal, so it reads as
            // the tab reaching into the content it owns.
            let line: CGRect =
                switch style.position {
                case .bottom: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
                case .left: CGRect(x: frame.maxX - thickness, y: frame.minY, width: thickness, height: frame.height)
                default: CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
                }
            painter.fill(.rect(line), accent)

        case .pill, .glow:
            let margin = CGFloat(style.indicatorInset)
            let inset = frame.insetBy(dx: margin, dy: margin)
            let shape = ChromeShape.rect(inset, radius: radius > 0 ? radius : inset.height / 2)
            if style.indicator == .glow {
                // Drawn before the fill so the halo sits behind it.
                let halo = style.indicatorGlowColor.map(Self.color) ?? accent
                painter.glow(
                    shape,
                    radius: style.indicatorGlow.map { CGFloat($0) } ?? max(4, thickness * 4),
                    halo.withAlphaComponent(style.indicatorGlowOpacity)
                )
            }
            painter.fill(shape, fill ?? accent)
        }
    }

    private func stateColors(_ level: PaneAttention.Level) -> TabColors? {
        switch level {
        case .alert: style.attention
        case .finished: style.finished
        case .activity: style.activity
        case .none: nil
        }
    }

    /// The theme's badge for a level, or nil when there is nothing to draw.
    private func badgeStyle(_ level: PaneAttention.Level) -> BadgeStyle? {
        let badge: BadgeStyle
        switch level {
        case .alert: badge = style.badges.attention
        case .finished: badge = style.badges.finished
        case .activity: badge = style.badges.activity
        case .none: return nil
        }
        return badge.shape == .none || badge.size <= 0 ? nil : badge
    }

    /// A mark at one end of the tab saying what its panes are up to. Drawn
    /// on the active tab too: a split beside the one you are typing in can
    /// need you as much as a tab you cannot see.
    ///
    /// A badge with no colour of its own takes the tab's text colour, faded,
    /// so a theme that styles only the loud state still gets quiet ones that
    /// belong to it.
    private func drawBadge(
        _ badge: BadgeStyle, in frame: CGRect, centreY: CGFloat, fade: NSColor, painter: ChromePainter,
        failed: Bool = false, part: IconPart
    ) {
        // A failure overrides the theme's colour: whatever shape a theme
        // gives "finished", red is what says it went wrong.
        let color = failed ? fade : badge.color.map(Self.color) ?? fade.withAlphaComponent(0.6)
        let size = CGFloat(badge.size)
        let inset = max(6, CGFloat(style.padding) / 2) + CGFloat(badge.glow) * 2
        let x = badge.position == .leading ? frame.minX + inset : frame.maxX - inset - size
        let rect = CGRect(x: x, y: centreY - size / 2, width: size, height: size)
        if style.pixelMarks {
            // Centred where a spinner's would be, so a tab's mark does not
            // move as it goes from working to done.
            let centre =
                badge.position == .leading
                ? CGPoint(x: frame.minX + max(6, CGFloat(style.padding) / 2) + Self.spinnerSize / 2, y: centreY)
                : CGPoint(x: rect.midX, y: centreY)
            if let icons, let rows = icons.rows(part) {
                return drawPixels(
                    rows, centre: centre, cell: markCell(painter), colours: ThemeIcons.tones(color), painter: painter)
            }
            let glyph = failed ? Self.pixelCross : Self.pixelGlyph(for: badge)
            return drawPixels(glyph, centre: centre, cell: markCell(painter), color: color, painter: painter)
        }

        let shape: ChromeShape? =
            switch badge.shape {
            case .dot, .ring: .ellipse(rect)
            case .square: .rect(rect)
            case .diamond: .diamond(rect)
            case .none: nil
            }
        guard let shape else { return }
        if badge.glow > 0 { painter.glow(shape, radius: CGFloat(badge.glow) * 4, color) }
        if badge.shape == .ring {
            painter.stroke(shape, width: max(CGFloat(badge.borderWidth), painter.pixel), color)
        } else {
            painter.fill(shape, color)
        }
    }

    /// Room before a vertical tab's label for the widest leading mark: a
    /// spinner, or any badge the theme puts there.
    private var labelColumn: CGFloat {
        let badges = [style.badges.attention, style.badges.finished, style.badges.activity]
        var widest = Self.spinnerSize + 9
        for badge in badges where badge.position == .leading && badge.shape != .none && badge.size > 0 {
            widest = max(widest, CGFloat(badge.size + badge.glow * 4) + 7)
        }
        return widest
    }

    static let spinnerSize: CGFloat = 10
    /// The companion's square: hollow at rest, filled for a moment when an
    /// agent reads it, and in the waiting colour while an agent running in
    /// it pauses it.
    private func drawCompanion(_ companion: CompanionSwatch, at origin: CGPoint, painter: ChromePainter) {
        let square = CGRect(origin: origin, size: CGSize(width: Self.swatchSize, height: Self.swatchSize))
        let shape = ChromeShape.rect(style.pixelMarks ? snap(square) : square, radius: style.pixelMarks ? 0 : 2)
        let colour =
            companion.paused ? style.badges.attention.color.map(Self.color) ?? .systemOrange : companion.colour
        if companion.lit {
            painter.fill(shape, colour)
        } else {
            painter.stroke(shape, width: style.pixelMarks ? 2 : 1.5, colour)
        }
    }

    static let swatchSize: CGFloat = 8
    /// More agents than this in one tab and the rest go unswatched: a row
    /// of colours stops saying who.
    static let swatchLimit = 3

    static let closeSize: CGFloat = 16

    /// Red for a failed command: the palette's, when the bar is given one.
    public var failureColour: NSColor = .systemRed { didSet { needsDisplay = true } }

    /// Eight dots in a ring, one bright and the rest fading behind it, in
    /// the badge's place. Dots rather than an arc, so a pixel-art bar can
    /// lay them on its lattice.
    private func drawSpinner(in frame: CGRect, centreY: CGFloat, color: NSColor, painter: ChromePainter) {
        let size = Self.spinnerSize
        let inset = max(6, CGFloat(style.padding) / 2)
        let centre = CGPoint(x: frame.minX + inset + size / 2, y: centreY)
        if style.pixelMarks {
            if let icons, let rows = icons.rows(.markWorking, step: spinnerPhase) {
                return drawPixels(
                    rows, centre: centre, cell: markCell(painter), colours: ThemeIcons.tones(color), painter: painter)
            }
            return drawPixelSpinner(side: 4, centre: centre, cell: markCell(painter), color: color, painter: painter)
        }
        let dot = max(2, size / 4)
        for i in 0..<8 {
            let angle = CGFloat(i) / 8 * 2 * .pi - .pi / 2
            let behind = (spinnerPhase % 8 - i + 8) % 8
            let alpha = max(0.15, 1 - CGFloat(behind) * 0.14)
            let p = CGPoint(
                x: centre.x + cos(angle) * (size / 2 - dot / 2), y: centre.y + sin(angle) * (size / 2 - dot / 2))
            painter.fill(
                .ellipse(CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)),
                color.withAlphaComponent(alpha))
        }
    }

    // MARK: - Agents

    /// An agent's mark from `x`: faded while the agent is at rest, and
    /// hopping while it wants the user.
    private func draw(_ agent: Agent, x: CGFloat, midY: CGFloat, on ground: NSColor, painter: ChromePainter) {
        let colour = standing(agent.mark.colour, on: ground, by: 3)
            .withAlphaComponent(agent.mood == .idle ? 0.6 : 1)
        guard let art = agent.mark.art else {
            let square = CGRect(
                x: x.rounded(), y: (midY - Self.swatchSize / 2).rounded(), width: Self.swatchSize,
                height: Self.swatchSize)
            // Pixel marks make the square square: no radius, whole pixels.
            painter.fill(.rect(style.pixelMarks ? snap(square) : square, radius: style.pixelMarks ? 0 : 2), colour)
            return
        }
        let cell = emblemCell
        // Two quick hops, then a rest: a hand going up, not a bounce.
        let beat = motionTime.truncatingRemainder(dividingBy: 2.4)
        let hop: CGFloat = agent.mood == .waiting && (beat < 0.25 || (beat >= 0.5 && beat < 0.75)) ? 2 * cell : 0
        drawPixels(
            art, centre: CGPoint(x: x + emblemWidth / 2, y: midY - hop), cell: cell, color: colour, painter: painter)
    }

    /// The light on a tab with an agent, which says how it stands from
    /// across the room: moving while it works, short and still at rest,
    /// the whole tab still when a turn has ended unseen, and the whole tab
    /// breathing in the waiting colour when it wants the user.
    ///
    /// The edge is the wave of the panel's lit rows (`RowWave`), so a
    /// working tab and the file it is writing are lit alike.
    ///
    /// At rest it stops short of the name, which starts at `words`. Returns
    /// the colour the name is then read on.
    private func drawLight(
        _ light: Agent, of tab: Tab, in frame: CGRect, to words: CGFloat, on ground: NSColor, radius: CGFloat,
        painter: ChromePainter
    ) -> NSColor {
        let px = artPixel
        // Onto the lattice: between two art pixels, neighbouring strips
        // both fill the one they share, and it shows as a stripe.
        func lattice(_ value: CGFloat) -> CGFloat { (value / px).rounded() * px }
        let frame =
            painter.isPixelArt
            ? CGRect(
                x: lattice(frame.minX), y: lattice(frame.minY), width: lattice(frame.width),
                height: lattice(frame.height)) : frame
        var extent: CGFloat
        var strength: CGFloat = 1
        var colour = standing(light.mark.colour, on: ground, by: 3)
        switch light.mood {
        case .working:
            if case .fraction(let done)? = tab.progress {
                extent = CGFloat(min(1, max(0.12, done)))
            } else {
                extent = 0.72
            }
        case .idle:
            extent = min(0.6, max(0, words - frame.minX - 3 * px) / frame.width)
            strength = 0.55
        case .done:
            extent = 1
            strength = 0.75
        case .waiting, .failed:
            extent = 1
            colour = detailTint(light.mood) ?? colour
            if light.mood == .waiting, !reducesMotion() {
                strength = 0.8 + 0.2 * CGFloat(sin(motionTime * 2 * .pi / 2.4))
            }
        }
        // `RowWave` takes a share of a file and roots it; this is a length.
        let wave = RowWave(
            rect: frame, fill: extent * extent, time: light.mood == .working ? motionTime : 0)
        let full = extent >= 1
        let end = full ? frame.maxX : frame.minX + lattice(wave.base - frame.minX)
        let width = max(1, end - frame.minX)
        // Down a side the light is the tab's own shape; its corners are cut
        // in steps, as the wave's are.
        func inset(_ x: CGFloat) -> CGFloat {
            let edge = min(x - frame.minX, full ? frame.maxX - x - px : .greatestFiniteMagnitude)
            guard edge < radius else { return 0 }
            let into = radius - edge - px / 2
            return ((radius - (radius * radius - into * into).squareRoot()) / px).rounded() * px
        }
        var x = frame.minX
        while x < end {
            let inCorner = x < frame.minX + radius || (full && x >= frame.maxX - radius)
            let step = min(end - x, inCorner ? px : px * 3)
            let along = (x - frame.minX) / width
            let alpha = full ? 0.34 - 0.12 * along : 0.46 - (0.46 - RowWave.tail) * along
            let cut = inset(x)
            painter.fill(
                .rect(CGRect(x: x, y: frame.minY + cut, width: step, height: frame.height - 2 * cut)),
                colour.withAlphaComponent(alpha * strength))
            x += step
        }
        // Not by how bright it is this moment, or a name would flicker as
        // its light breathes.
        let under = light.mood == .idle ? ground : ground.blended(withFraction: 0.32, of: colour) ?? ground
        guard !full else { return under }
        let foam = colour.blended(withFraction: 0.3, of: fallbackForeground) ?? colour
        for row in 0..<Int((frame.height / px).rounded(.down)) {
            let blocks = wave.blocks(row: row, at: wave.time)
            let y = frame.minY + CGFloat(row) * px
            painter.fill(
                .rect(CGRect(x: end, y: y, width: CGFloat(blocks - 1) * px, height: px)),
                colour.withAlphaComponent(RowWave.tail * strength))
            painter.fill(
                .rect(CGRect(x: end + CGFloat(blocks - 1) * px, y: y, width: px, height: px)),
                foam.withAlphaComponent(0.7 * strength))
        }
        return under
    }

    /// The last minutes, a bar each with this one at the right: as tall as
    /// the time the agent worked, with what it spent waiting for the user on
    /// top, and a cap where a turn ended. A narrow bar shows fewer.
    private func drawTrail(
        _ trail: Detail, from left: CGFloat, to right: CGFloat, y: CGFloat, on ground: NSColor, painter: ChromePainter
    ) {
        let px = artPixel
        let width = 2 * px
        let gap = painter.isPixelArt ? px : px / 2
        let left = (left / px).rounded() * px
        let floor = ((y + height(of: trail) - 3) / px).rounded() * px
        let shown = trail.bars.suffix(max(1, Int((right - left + gap) / (width + gap))))
        func tint(_ mood: PaneAttention.Mood) -> NSColor {
            standing(detailTint(mood) ?? fallbackAccent, on: ground, by: 3)
        }
        let working = trail.mark.map { standing($0.colour, on: ground, by: 3) } ?? tint(.working)
        for (index, bar) in shown.enumerated() {
            let x = left + CGFloat(index) * (width + gap)
            func block(_ from: Int, _ count: Int, _ colour: NSColor) {
                guard count > 0 else { return }
                painter.fill(
                    .rect(
                        CGRect(
                            x: x, y: floor - CGFloat(from + count) * px, width: width, height: CGFloat(count) * px)),
                    colour)
            }
            if bar.isEmpty {
                painter.fill(
                    .rect(CGRect(x: x, y: floor - gap, width: width, height: gap)),
                    fallbackForeground.withAlphaComponent(0.2))
                continue
            }
            block(0, bar.working, working)
            block(bar.working, bar.waiting, tint(.waiting))
            if let ending = bar.ending {
                block(bar.working + bar.waiting, 1, tint(ending == .replied ? .done : .failed))
            }
        }
    }

    /// The clock the light and the hops run on; stopped where the user has
    /// asked for less motion.
    private var motionTime: TimeInterval { reducesMotion() ? 0 : now() }

    // MARK: - Scheduled jobs

    /// The jobs under the tabs: a quiet heading, then a clock, a name and
    /// when, per job. The names line up with the tabs' titles.
    private func drawJobs(
        color: NSColor, accent: NSColor, radius: CGFloat, leading: CGFloat, painter: ChromePainter
    ) {
        guard let layout = layoutJobs(below: tabFrames) else {
            jobFrames = []
            return
        }
        jobFrames = layout.rows
        let inset = max(6, CGFloat(style.padding) / 2)
        let quiet = color.withAlphaComponent(color.alphaComponent * 0.8)
        painter.fill(
            .rect(
                snap(
                    CGRect(
                        x: layout.heading.minX + inset, y: layout.heading.minY - 7,
                        width: layout.heading.width - inset * 2, height: 1))),
            color.withAlphaComponent(0.12))
        let heading = NSAttributedString(
            string: "SCHEDULED",
            attributes: [
                .font: Self.font(family: style.fontFamily, size: max(8, CGFloat(style.fontSize) - 3), bold: true),
                .foregroundColor: quiet, .kern: 0.8,
            ])
        let headingSize = heading.size()
        painter.draw(
            heading,
            in: CGRect(
                x: layout.heading.minX + inset, y: (layout.heading.midY - ceil(headingSize.height) / 2).rounded(),
                width: ceil(headingSize.width), height: ceil(headingSize.height)))

        let font = Self.font(for: .directory, style: style, bold: false)
        let textX = layout.heading.minX + CGFloat(style.padding) + max(0, leading - CGFloat(style.padding) / 2)
        for (rect, name) in layout.rows {
            if rect == hoveredJob { painter.fill(.rect(rect, radius: radius), color.withAlphaComponent(0.08)) }
            let job = name.flatMap { name in jobs.first { $0.name == name } }
            let tint = jobTint(job?.mood ?? .idle, color: color, accent: accent)
            let centre = CGPoint(x: rect.minX + inset + Self.spinnerSize / 2, y: rect.midY)
            if let job {
                drawClock(
                    job.progress, centre: centre, color: job.paused ? color.withAlphaComponent(0.3) : tint,
                    painter: painter)
            }
            // When, at the trailing edge, in the state's colour while it says
            // something; the name truncates before it.
            let label = NSAttributedString(
                string: job?.label ?? "",
                attributes: [.font: font, .foregroundColor: job?.mood == .idle || job == nil ? quiet : tint])
            let labelWidth = ceil(label.size().width)
            let right = rect.maxX - inset
            let nameText = NSAttributedString(
                string: job?.name ?? "\(jobs.count - (Self.jobLimit - 1)) more",
                attributes: [
                    .font: font,
                    .foregroundColor: job.map {
                        $0.paused ? color.withAlphaComponent(color.alphaComponent * 0.6) : color
                    } ?? quiet,
                    .paragraphStyle: {
                        let p = NSMutableParagraphStyle()
                        p.lineBreakMode = .byTruncatingTail
                        return p
                    }(),
                ])
            let height = ceil(nameText.size().height)
            let y = (rect.midY - height / 2).rounded()
            let width = max(0, right - labelWidth - 8 - textX)
            painter.draw(
                nameText, in: CGRect(x: textX, y: y, width: min(ceil(nameText.size().width), width), height: height))
            if labelWidth > 0 {
                painter.draw(label, in: CGRect(x: right - labelWidth, y: y, width: labelWidth, height: height))
            }
        }
    }

    /// A job's colour: the state vocabulary's, as a tab's marks use it.
    private func jobTint(_ mood: PaneAttention.Mood, color: NSColor, accent: NSColor) -> NSColor {
        switch mood {
        case .working: style.indicatorColor.map(Self.color) ?? accent
        case .waiting: style.badges.attention.color.map(Self.color) ?? .systemOrange
        case .done: style.badges.finished.color.map(Self.color) ?? .systemGreen
        case .failed: failureColour
        case .idle: color
        }
    }

    /// A small clock whose hand points at how far the job is to its next
    /// run: a ring and a hand of dots, or in pixel marks a five-pixel ring
    /// with its hand one pixel out from the middle, in one of eight ways.
    private func drawClock(_ progress: Double, centre: CGPoint, color: NSColor, painter: ChromePainter) {
        let angle = progress * 2 * .pi - .pi / 2
        if style.pixelMarks, let icons, let rows = icons.rows(.markJob, fraction: progress) {
            drawPixels(
                rows, centre: centre, cell: markCell(painter), colours: ThemeIcons.tones(color), painter: painter)
            return
        }
        if style.pixelMarks {
            var grid = [".xxx.", "x...x", "x.x.x", "x...x", ".xxx."].map(Array.init)
            grid[2 + Int(sin(angle).rounded())][2 + Int(cos(angle).rounded())] = "x"
            drawPixels(grid.map { String($0) }, centre: centre, cell: markCell(painter), color: color, painter: painter)
            return
        }
        let size = Self.spinnerSize
        painter.stroke(
            .ellipse(CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)), width: 1.2,
            color)
        let dot: CGFloat = 1.6
        for step in 0...4 {
            let t = CGFloat(step) * 0.8
            let p = CGPoint(x: centre.x + cos(angle) * t, y: centre.y + sin(angle) * t)
            painter.fill(.ellipse(CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)), color)
        }
    }

    // MARK: - Pixel marks

    /// Points per art pixel for a mark: the bar's own lattice on a
    /// pixel-art bar, else two points, which is whole device pixels on
    /// every display.
    private func markCell(_ painter: ChromePainter) -> CGFloat {
        painter.isPixelArt ? painter.pixel : 2
    }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    /// A rectangle moved onto whole device pixels, so a pixel mark's edges
    /// are crisp rather than blended across two.
    private func snap(_ rect: CGRect) -> CGRect {
        let scale = backingScale
        func s(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        return CGRect(x: s(rect.minX), y: s(rect.minY), width: s(rect.width), height: s(rect.height))
    }

    /// Rows of pixels, `x` drawn, centred on a point.
    private func drawPixels(
        _ glyph: [String], centre: CGPoint, cell: CGFloat, color: NSColor, painter: ChromePainter
    ) {
        drawPixels(glyph, centre: centre, cell: cell, colours: ["x": color], painter: painter)
    }

    /// Rows of keys centred on a point, each key in its colour; a key with
    /// none is clear.
    private func drawPixels(
        _ glyph: [String], centre: CGPoint, cell: CGFloat, colours: [Character: NSColor], painter: ChromePainter
    ) {
        let rows = CGFloat(glyph.count)
        let columns = CGFloat(glyph.map(\.count).max() ?? 0)
        var origin = snap(
            CGRect(x: centre.x - columns * cell / 2, y: centre.y - rows * cell / 2, width: cell, height: cell)
        ).origin
        // On a pixel-art bar, onto its lattice: a block between two art
        // pixels can fill both, and a faded one is then painted twice.
        if painter.isPixelArt {
            origin.x = (origin.x / painter.pixel).rounded() * painter.pixel
            origin.y = (origin.y / painter.pixel).rounded() * painter.pixel
        }
        for (row, pixels) in glyph.enumerated() {
            // A run at a time: these are redrawn while a tab works.
            let pixels = Array(pixels)
            var column = 0
            while column < pixels.count {
                let key = pixels[column]
                var end = column + 1
                while end < pixels.count, pixels[end] == key { end += 1 }
                if let color = colours[key] {
                    painter.fill(
                        .rect(
                            CGRect(
                                x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell,
                                width: CGFloat(end - column) * cell, height: cell)), color)
                }
                column = end
            }
        }
    }

    /// The ring of a square `side` pixels across, lit by a head that runs
    /// round it with a fading tail: the spinner, in whole pixels.
    private func drawPixelSpinner(
        side: Int, centre: CGPoint, cell: CGFloat, color: NSColor, painter: ChromePainter
    ) {
        // The ring's pixels in clockwise order from the top left.
        var ring: [(Int, Int)] = []
        for x in 0..<side { ring.append((x, 0)) }
        for y in 1..<side { ring.append((side - 1, y)) }
        for x in stride(from: side - 2, through: 0, by: -1) { ring.append((x, side - 1)) }
        for y in stride(from: side - 2, through: 1, by: -1) { ring.append((0, y)) }
        let extent = CGFloat(side) * cell
        let origin = snap(CGRect(x: centre.x - extent / 2, y: centre.y - extent / 2, width: cell, height: cell)).origin
        let head = spinnerPhase % ring.count
        for (i, (x, y)) in ring.enumerated() {
            let behind = (head - i + ring.count) % ring.count
            let alpha: CGFloat = behind < 3 ? [1, 0.7, 0.45][behind] : 0.15
            painter.fill(
                .rect(
                    CGRect(
                        x: origin.x + CGFloat(x) * cell, y: origin.y + CGFloat(y) * cell, width: cell, height: cell)),
                color.withAlphaComponent(alpha))
        }
    }

    /// The pixel form of a badge's shape. Small badges are a single block,
    /// which is all four pixels of art can say.
    static func pixelGlyph(for badge: BadgeStyle) -> [String] {
        if badge.size <= 4 { return ["xx", "xx"] }
        switch badge.shape {
        case .ring: return [".xx.", "x..x", "x..x", ".xx."]
        case .square: return ["xxxx", "xxxx", "xxxx", "xxxx"]
        case .diamond: return ["..x..", ".xxx.", "xxxxx", ".xxx.", "..x.."]
        case .dot, .none: return [".xx.", "xxxx", "xxxx", ".xx."]
        }
    }

    /// A failure is a cross, not a red ring: the shape says it without the
    /// colour.
    static let pixelCross = ["x..x", ".xx.", ".xx.", "x..x"]

    // MARK: - Rows

    /// The elbow from the tab above into a child tab, in the indent.
    private func drawBranch(to head: CGRect, color: NSColor, painter: ChromePainter) {
        let x = head.minX - Self.childIndent / 2 - 1
        let top = head.minY - gap
        let mid = head.midY.rounded()
        painter.fill(.rect(snap(CGRect(x: x, y: top, width: 1, height: mid - top + 1))), color)
        painter.fill(.rect(snap(CGRect(x: x, y: mid, width: head.minX - x - 2, height: 1))), color)
    }

    /// A tab's rows under its name: a small mark in the state's colour,
    /// then the name, quiet.
    private func drawRows(
        _ rows: [Row], of tab: Tab, below head: CGRect, column: CGFloat, color: NSColor, painter: ChromePainter
    ) {
        guard !rows.isEmpty else { return }
        let height = rowHeight
        let left = head.minX + max(6, CGFloat(style.padding) / 2) + column
        var y = head.maxY - 2
        let font = Self.font(for: .directory, style: style, bold: false)
        let text = lineColour(.directory, tab: tab, title: color)
        for row in rows {
            let markX = left - Self.spinnerSize / 2 - 4
            let centre = CGPoint(x: markX, y: y + height / 2)
            drawRowMark(row.mood, centre: centre, color: text, painter: painter)
            let label = NSAttributedString(
                string: row.name,
                attributes: [
                    .font: font, .foregroundColor: row.kind == .pane ? text : text.withAlphaComponent(0.9),
                    .paragraphStyle: {
                        let p = NSMutableParagraphStyle()
                        p.lineBreakMode = .byTruncatingTail
                        return p
                    }(),
                ])
            let width = max(0, head.maxX - left - 8)
            let size = label.size()
            painter.draw(
                label,
                in: CGRect(
                    x: left, y: (y + (height - ceil(size.height)) / 2).rounded(), width: min(ceil(size.width), width),
                    height: ceil(size.height)))
            y += height
        }
    }

    /// A row's mark: three pixels across in pixel mode, a small circle
    /// otherwise, coloured as the tab's own marks are.
    private func drawRowMark(_ mood: PaneAttention.Mood, centre: CGPoint, color: NSColor, painter: ChromePainter) {
        let tint: NSColor =
            switch mood {
            case .working: style.indicatorColor.map(Self.color) ?? color
            case .waiting: style.badges.attention.color.map(Self.color) ?? .systemOrange
            case .done: style.badges.finished.color.map(Self.color) ?? .systemGreen
            case .failed: failureColour
            case .idle: color.withAlphaComponent(0.5)
            }
        if style.pixelMarks, let icons, let rows = icons.rows(Self.rowPart(mood), step: spinnerPhase) {
            drawPixels(rows, centre: centre, cell: markCell(painter), colours: ThemeIcons.tones(tint), painter: painter)
            return
        }
        if style.pixelMarks {
            let cell = markCell(painter)
            switch mood {
            case .working: drawPixelSpinner(side: 3, centre: centre, cell: cell, color: tint, painter: painter)
            case .waiting: drawPixels([".x.", "xxx", ".x."], centre: centre, cell: cell, color: tint, painter: painter)
            case .done: drawPixels(["xxx", "x.x", "xxx"], centre: centre, cell: cell, color: tint, painter: painter)
            case .failed: drawPixels(["x.x", ".x.", "x.x"], centre: centre, cell: cell, color: tint, painter: painter)
            case .idle: drawPixels(["x"], centre: centre, cell: cell, color: tint, painter: painter)
            }
            return
        }
        let size: CGFloat = mood == .idle ? 3 : 5
        let rect = CGRect(x: centre.x - size / 2, y: centre.y - size / 2, width: size, height: size)
        if mood == .done {
            painter.stroke(.ellipse(rect), width: 1, tint)
        } else {
            painter.fill(.ellipse(rect), tint)
        }
    }

    /// An expanded tab's details: marks in the column the agents' squares
    /// keep, words under the tab's name, and how each pane stands at the
    /// line's end.
    private func drawDetails(
        _ details: [Detail], of tab: Tab, below head: CGRect, color: NSColor, on ground: NSColor,
        painter: ChromePainter
    ) {
        guard !details.isEmpty else { return }
        let (left, right) = detailSpan(in: head)
        let quiet = lineColour(.directory, tab: tab, title: color)
        let font = Self.font(for: .directory, style: style, bold: false)
        var y = head.maxY - 1
        for detail in details {
            let tint = detailTint(detail.mood).map { standing($0, on: ground, by: 3) } ?? quiet
            let indent: CGFloat = detail.kind == .subagent ? 12 : 0
            let centre = CGPoint(x: left + indent - Self.spinnerSize / 2 - 5, y: y + rowHeight / 2)
            switch detail.kind {
            case .place:
                drawPixels(
                    Self.icon(for: .directory), centre: centre, cell: painter.isPixelArt ? painter.pixel : 1.5,
                    color: quiet, painter: painter)
            case .pane, .subagent: drawRowMark(detail.mood, centre: centre, color: quiet, painter: painter)
            case .trail:
                drawTrail(detail, from: left, to: right, y: y, on: ground, painter: painter)
                y += height(of: detail)
                continue
            case .reason, .note: break
            }
            let room = max(0, right - left - indent)
            let words = ceil(
                NSAttributedString(string: detail.text, attributes: [.font: font]).size().width)
            // Beside a long name the state goes without its time: how it
            // stands matters more than for how long.
            func trail(_ text: String) -> NSAttributedString {
                NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: tint])
            }
            let most = max(room * 0.62, room - words - 8)
            var trailing = trail(detail.trailing)
            if ceil(trailing.size().width) > most, let cut = detail.trailing.range(of: " · ", options: .backwards) {
                trailing = trail(String(detail.trailing[..<cut.lowerBound]))
            }
            let trailingWidth = detail.trailing.isEmpty ? 0 : min(ceil(trailing.size().width), most)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = detail.kind == .place ? .byTruncatingMiddle : .byTruncatingTail
            let ink =
                switch detail.kind {
                case .pane: color.withAlphaComponent(color.alphaComponent * 0.9)
                case .reason: tint
                default: quiet
                }
            let text = NSAttributedString(
                string: detail.text, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: paragraph])
            let height = ceil(text.size().height)
            let top = (y + (rowHeight - height) / 2).rounded()
            let who = detail.mark?.art == nil ? 0 : emblemWidth + 6
            let width = max(0, room - (trailingWidth > 0 ? trailingWidth + 8 : 0) - who)
            if let mark = detail.mark, who > 0, words <= width {
                draw(
                    Agent(mark: mark, mood: .working), x: left + indent + words + 6, midY: y + rowHeight / 2,
                    on: ground, painter: painter)
            }
            painter.draw(
                text,
                in: CGRect(x: left + indent, y: top, width: max(0, min(ceil(text.size().width), width)), height: height)
            )
            if trailingWidth > 0 {
                painter.draw(
                    trailing, in: CGRect(x: right - trailingWidth, y: top, width: trailingWidth, height: height))
            }
            y += rowHeight
        }
    }

    /// A state's colour, or nil at rest.
    private func detailTint(_ mood: PaneAttention.Mood) -> NSColor? {
        switch mood {
        case .working: style.indicatorColor.map(Self.color) ?? fallbackAccent
        case .waiting: style.badges.attention.color.map(Self.color) ?? .systemOrange
        case .done: style.badges.finished.color.map(Self.color) ?? .systemGreen
        case .failed: failureColour
        case .idle: nil
        }
    }

    /// The icon part a row's mark is in a theme's sheet.
    static func rowPart(_ mood: PaneAttention.Mood) -> IconPart {
        switch mood {
        case .working: .rowWorking
        case .waiting: .rowWaiting
        case .done: .rowDone
        case .failed: .rowFailed
        case .idle: .rowIdle
        }
    }

    /// The part of a tab's frame its name is drawn in: all of it, unless
    /// rows hang below.
    private func head(ofTab index: Int) -> CGRect {
        let frame = tabFrames[index]
        guard style.isVertical, tabs.indices.contains(index) else { return frame }
        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: headHeight(of: tabs[index]))
    }

    /// Where a tab's close button sits: its trailing edge, centred.
    func closeRect(in frame: CGRect) -> CGRect {
        let size = Self.closeSize
        let inset = max(6, CGFloat(style.padding) / 2)
        return CGRect(x: frame.maxX - inset - size, y: (frame.midY - size / 2).rounded(), width: size, height: size)
    }

    /// Where the chevron that opens a tab's details sits: before the close
    /// button, or in its place when a lone tab has none.
    func expandRect(in frame: CGRect) -> CGRect {
        let close = closeRect(in: frame)
        return tabs.count > 1 ? close.offsetBy(dx: -(Self.closeSize + 2), dy: 0) : close
    }

    private func drawChevron(up: Bool, in frame: CGRect, color: NSColor, lit: Bool, painter: ChromePainter) {
        let rect = expandRect(in: frame)
        if lit { painter.fill(.ellipse(rect), color.withAlphaComponent(0.16)) }
        let down = ["x...x", ".x.x.", "..x.."]
        drawPixels(
            up ? down.reversed() : down, centre: CGPoint(x: rect.midX, y: rect.midY),
            cell: painter.isPixelArt ? painter.pixel : 1.5, color: color.withAlphaComponent(lit ? 0.95 : 0.6),
            painter: painter)
    }

    private func drawClose(in frame: CGRect, color: NSColor, lit: Bool, painter: ChromePainter) {
        let rect = closeRect(in: frame)
        if lit { painter.fill(.ellipse(rect), color.withAlphaComponent(0.16)) }
        let mark = NSAttributedString(
            string: "✕",
            attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                .foregroundColor: color.withAlphaComponent(lit ? 0.95 : 0.6),
            ])
        let size = mark.size()
        painter.draw(
            mark,
            in: CGRect(
                x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                width: ceil(size.width), height: ceil(size.height)))
    }

    private func updateSpinner() {
        let anyWorking = tabs.contains {
            $0.mood == .working || $0.light?.mood == .working || $0.rows.contains { $0.mood == .working }
        }
        // A tab can wait all night, so it moves on fewer frames.
        let anyWaiting = !reducesMotion() && tabs.contains { $0.agents.contains { $0.mood == .waiting } }
        let interval: TimeInterval? = anyWorking ? 0.1 : anyWaiting ? 0.25 : nil
        if let running = spinnerTimer, running.timeInterval != interval {
            running.invalidate()
            spinnerTimer = nil
        }
        if let interval, spinnerTimer == nil, window != nil {
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    // Nobody sees a covered window move.
                    guard let self, self.window?.occlusionState.contains(.visible) == true else { return }
                    // 24 is a whole number of turns for the eight-dot
                    // spinner and the twelve- and eight-pixel ones.
                    self.spinnerPhase = (self.spinnerPhase + 1) % 24
                    self.needsDisplay = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            spinnerTimer = timer
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            spinnerTimer?.invalidate()
            spinnerTimer = nil
        } else {
            updateSpinner()
        }
    }

    /// A bar along the tab's edge nearest the terminal, filled to the
    /// fraction done.
    private func drawProgress(
        _ progress: PaneAttention.Progress, in frame: CGRect, accent: NSColor, painter: ChromePainter
    ) {
        let (look, fraction): (ProgressStyle, Double) =
            switch progress {
            case .fraction(let value): (style.progress.normal, value)
            case .indeterminate: (style.progress.indeterminate, 1)
            case .failed(let value): (style.progress.failed, value ?? 1)
            case .paused(let value): (style.progress.paused, value ?? 1)
            }
        let thickness = CGFloat(look.thickness)
        guard thickness > 0 else { return }
        let track: CGRect =
            switch style.position {
            case .bottom: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: thickness)
            default: CGRect(x: frame.minX, y: frame.maxY - thickness, width: frame.width, height: thickness)
            }
        if let background = look.background.map(Self.color) {
            painter.fill(.rect(track), background)
        }
        let color = (look.color.map(Self.color) ?? accent).withAlphaComponent(look.opacity)
        painter.fill(
            .rect(
                CGRect(
                    x: track.minX, y: track.minY,
                    width: track.width * min(max(fraction, 0), 1), height: track.height
                )), color)
    }

    /// The title and the lines under it, as one block centred in the tab.
    /// Returns where the title's middle landed, for a mark to line up with.
    /// How far in a tab's marks and name start, to be centred together. The
    /// buttons under the pointer move a name only when they need its room.
    private func groupShift(
        _ tab: Tab, in frame: CGRect, bold: Bool, leading: CGFloat, trailing: CGFloat
    ) -> CGFloat {
        guard style.groupsMarks else { return 0 }
        let name = NSAttributedString(
            string: Self.truncate(tab.title, to: style.maxTitleLength),
            attributes: [.font: Self.font(for: .title, style: style, bold: bold)])
        let inset = CGFloat(style.padding)
        let room = frame.width - 2 * inset - max(0, leading - inset / 2) - ceil(name.size().width)
        return max(0, min(room / 2, room - max(0, trailing - inset / 2)).rounded(.down))
    }

    private func drawLabel(
        _ tab: Tab, in frame: CGRect, color: NSColor, bold: Bool,
        leadingReserve: CGFloat, trailingReserve: CGFloat, painter: ChromePainter
    ) -> CGFloat? {
        let inset = CGFloat(style.padding)
        var available = frame.insetBy(dx: inset, dy: 0)
        // Room for the badge, so a long line truncates before it.
        let leading = max(0, leadingReserve - inset / 2)
        available.origin.x += leading
        available.size.width -= leading + max(0, trailingReserve - inset / 2)
        guard available.width > 0 else { return nil }

        let lines: [(line: TabLine, text: NSAttributedString)] = style.lines.compactMap { line in
            let text: String
            if line == .title {
                text = Self.truncate(tab.title, to: style.maxTitleLength)
            } else {
                guard let value = tab.details[line], !value.isEmpty else { return nil }
                text = value
            }
            let paragraph = NSMutableParagraphStyle()
            // A vertical bar reads as a list, so its labels line up on the
            // left; a horizontal one reads as a row of tabs, so they centre.
            // One line across is placed beside its marks already.
            paragraph.alignment = style.isVertical || style.groupsMarks ? .left : .center
            // A path is cut in the middle, keeping where it starts and the
            // folder it ends in; everything else reads from the front.
            paragraph.lineBreakMode = line == .directory ? .byTruncatingMiddle : .byTruncatingTail
            return (
                line,
                NSAttributedString(
                    string: text,
                    attributes: [
                        .font: Self.font(for: line, style: style, bold: line == .title && bold),
                        .foregroundColor: lineColour(line, tab: tab, title: color),
                        .paragraphStyle: paragraph,
                    ])
            )
        }
        guard !lines.isEmpty else { return nil }

        // Centred vertically by giving each line exactly its own height.
        // Drawing into the whole tab would top-align it, and the
        // line-fragment options change what the origin means.
        let spacing = CGFloat(style.lineSpacing)
        let heights = lines.map { ceil($0.text.size().height) + 2 * bannerPadding($0.line).height }
        let total = heights.reduce(0, +) + spacing * CGFloat(lines.count - 1)
        // Whole points, so aliased pixel-art text lands on the lattice.
        var y = (frame.midY - total / 2).rounded()
        var title: CGFloat?
        for ((line, text), height) in zip(lines, heights) {
            var slot = CGRect(x: available.minX, y: y, width: available.width, height: height)
            if line == .title, style.isVertical, let folder = folderText(tab, color: color) {
                // The folder sits at the end of the name's line, and gives
                // way first: it never takes more than two fifths of it.
                let width = min(ceil(folder.size().width), (available.width * 0.4).rounded())
                let size = folder.size()
                painter.draw(
                    folder,
                    in: CGRect(
                        x: available.maxX - width, y: (slot.midY - ceil(size.height) / 2).rounded(), width: width,
                        height: ceil(size.height)))
                slot.size.width = max(0, slot.width - width - 8)
            }
            drawLine(text, line: line, tab: tab, in: slot, painter: painter)
            if line == .title { title = slot.midY }
            y += height + spacing
        }
        return title
    }

    /// The folder after a tab's name, in the directory line's colour and
    /// size, or nil when there is none or it would repeat the name.
    private func folderText(_ tab: Tab, color: NSColor) -> NSAttributedString? {
        guard let folder = tab.folder, !folder.isEmpty, folder != tab.title else { return nil }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        return NSAttributedString(
            string: folder,
            attributes: [
                .font: Self.font(for: .directory, style: style, bold: false),
                .foregroundColor: lineColour(.directory, tab: tab, title: color),
                .paragraphStyle: paragraph,
            ])
    }

    /// Room a banner needs around its text, per side.
    func bannerPadding(_ line: TabLine) -> CGSize {
        guard line != .title, let detail = style.details[line], detail.banner != .none else {
            return .zero
        }
        let glow = CGFloat(detail.glow ?? 0)
        switch detail.banner {
        // A capsule's ends are round, so it needs more room across than a
        // plate to keep the text off them, and less above.
        case .pill: return CGSize(width: 7 + glow, height: 1.5)
        case .sign: return CGSize(width: 5 + glow, height: 2 + min(glow, 3))
        default: return CGSize(width: 5 + glow, height: 2)
        }
    }

    /// One line, on its banner if the theme gives it one, after its icon if
    /// it asks for one.
    private func drawLine(
        _ text: NSAttributedString, line: TabLine, tab: Tab, in slot: CGRect, painter: ChromePainter
    ) {
        let detail = line == .title ? nil : style.details[line]
        let padding = bannerPadding(line)
        let banner = detail?.banner ?? .none
        // An empty title has no attributes to read, and asking throws.
        let textColour =
            (text.length > 0 ? text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil)
            ?? fallbackForeground
        let textHeight = slot.height - 2 * padding.height
        // An icon is about as tall as a capital, in whole art pixels -- or
        // whole points, on a smooth bar -- and sits a few points before the text.
        let glyph = detail?.icon == true ? Self.icon(for: line) : []
        let cell =
            painter.isPixelArt
            ? painter.pixel : max(1, (textHeight * 0.62 / CGFloat(max(1, glyph.count))).rounded())
        let iconWidth = CGFloat(glyph.map(\.count).max() ?? 0) * cell
        let iconRoom = iconWidth > 0 ? iconWidth + 4 : 0
        let notch = banner == .ribbon ? (textHeight / 2).rounded() : 0
        let room = slot.width - 2 * (padding.width + notch) - iconRoom
        guard room > 0 else { return }
        let width = min(ceil(text.size().width), room)
        let content = iconRoom + width
        let left =
            style.isVertical || style.groupsMarks
            ? slot.minX + padding.width + notch : (slot.midX - content / 2).rounded()
        let textRect = CGRect(x: left + iconRoom, y: slot.minY + padding.height, width: width, height: textHeight)

        if let detail, banner != .none {
            let glow = CGFloat(detail.glow ?? 0)
            let plate = CGRect(x: left, y: textRect.minY, width: content, height: textHeight)
                .insetBy(dx: -(padding.width - glow) - notch, dy: -1)
            let fill = (tab.isActive ? detail.activeBackground ?? detail.background : detail.background)
                .map(Self.color)
            let edge = (tab.isActive ? detail.activeBorderColor ?? detail.borderColor : detail.borderColor)
                .map(Self.color)
            // Art pixels are whole points, and so is a tube's thinnest line.
            let line = max(1, painter.pixel)

            switch banner {
            case .none:
                break
            case .plate:
                let shape = ChromeShape.rect(plate, radius: line)
                if let fill { painter.glow(shape, radius: glow, fill) }
                painter.fill(shape, fill ?? textColour.withAlphaComponent(0.15))
                if let edge { painter.stroke(shape, width: line, edge) }
            case .ribbon:
                let shape = ChromeShape.ribbon(plate, notch: notch)
                if let fill { painter.glow(shape, radius: glow, fill) }
                painter.fill(shape, fill ?? textColour.withAlphaComponent(0.2))
                if let edge { painter.stroke(shape, width: line, edge) }
            case .pill:
                let shape = ChromeShape.rect(plate, radius: plate.height / 2)
                if let fill { painter.glow(shape, radius: glow, fill) }
                // Without a colour of its own, a tint of the text: present
                // on any background, loud on none.
                painter.fill(shape, fill ?? textColour.withAlphaComponent(0.12))
                if let edge { painter.stroke(shape, width: line, edge) }
            case .sign:
                // A neon sign is light, not paint: the tube lights the wall, and
                // the letters are tubes too, so they glow in their own colour.
                let tube = edge ?? textColour
                let shape = ChromeShape.rect(plate, radius: 2 * line)
                if let fill { painter.fill(shape, fill) }
                painter.glow(outline: shape, width: line, radius: glow, tube.withAlphaComponent(0.7))
                painter.stroke(shape, width: line, tube)
            }
        }
        if !glyph.isEmpty {
            // On the lattice, so each glyph pixel is exactly one art pixel.
            let snap = { (value: CGFloat) in (value / cell).rounded() * cell }
            let origin = CGPoint(x: snap(left), y: snap(textRect.midY - CGFloat(glyph.count) * cell / 2))
            let colour = textColour.withAlphaComponent(0.85)
            for (row, pixels) in glyph.enumerated() {
                for (column, pixel) in pixels.enumerated() where pixel == "x" {
                    painter.fill(
                        .rect(
                            CGRect(
                                x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell,
                                width: cell, height: cell)), colour)
                }
            }
        }
        if banner == .sign {
            painter.draw(text, in: textRect, glow: textColour, radius: CGFloat(detail?.glow ?? 0))
        } else {
            painter.draw(text, in: textRect)
        }
    }

    /// The glyph for a kind of line: rows of pixels, `x` drawn.
    ///
    /// Drawn by hand at five pixels tall rather than taken from a symbol
    /// font or traced as curves: at that size only a glyph made for the
    /// grid reads, and a pixel-art bar can lay it on its lattice exactly.
    static func icon(for line: TabLine) -> [String] {
        switch line {
        case .title: []
        // A folder, its tab up on the left.
        case .directory: ["xx....", "xxxxxx", "x....x", "x....x", "xxxxxx"]
        // A trunk, and a branch joining it from the right.
        case .branch: ["x...x", "x...x", "x..x.", "xxx..", "x...."]
        // A prompt: a chevron and the line after it.
        case .command: ["x....", ".x...", "..x..", ".x...", "x.xxx"]
        case .status: [".xx.", "xxxx", "xxxx", ".xx."]
        // Two panes side by side.
        case .panes: ["xxxxxxx", "x..x..x", "x..x..x", "x..x..x", "xxxxxxx"]
        }
    }

    /// A detail's own colour if the theme gave one, else the title's, faded.
    private func lineColour(_ line: TabLine, tab: Tab, title: NSColor) -> NSColor {
        guard line != .title else { return title }
        let detail = style.details[line] ?? TabDetailStyle()
        let themed = tab.isActive ? detail.activeColor ?? detail.color : detail.color
        return themed.map(Self.color) ?? title.withAlphaComponent(0.65)
    }

    /// Shortens a title from the front, keeping the end.
    ///
    /// Titles are usually a path or a command with the distinguishing part
    /// last, so trimming the tail would leave every tab reading the same.
    static func truncate(_ title: String, to limit: Int) -> String {
        guard limit > 1, title.count > limit else { return title }
        return "…" + String(title.suffix(limit - 1))
    }

    /// The theme's family for tab labels, or the system font when it names
    /// none or one that is not installed.
    static func font(family: String?, size: CGFloat, bold: Bool) -> NSFont {
        if let family,
            let font = NSFontManager.shared.font(
                withFamily: family, traits: bold ? .boldFontMask : [], weight: 5, size: size
            )
        {
            return font
        }
        return bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
    }

    private static func color(_ color: ThemeColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255,
            green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255,
            alpha: 1
        )
    }

    // MARK: - Sprites

    public override func layout() {
        super.layout()
        placeSprites()
    }

    private func placeSprites() {
        guard let spriteStyle else {
            for sprite in sprites { sprite.removeFromSuperview() }
            sprites.removeAll()
            return
        }
        let frames = layoutTabs()
        while sprites.count > tabs.count { sprites.removeLast().removeFromSuperview() }
        while sprites.count < tabs.count {
            let sprite = SpriteView()
            addSubview(sprite)
            sprites.append(sprite)
        }
        for (index, sprite) in sprites.enumerated() where index < frames.count {
            sprite.frame = frames[index]
            sprite.style = spriteStyle
            sprite.mood = tabs[index].mood
            sprite.progress = tabs[index].progress?.fraction
            sprite.factual = true
            sprite.facts = { [weak self] in self?.spriteFacts?(index) ?? [:] }
        }
    }

    // MARK: - New tab

    private static let plus = ["..x..", "..x..", "xxxxx", "..x..", "..x.."]

    /// A plus in the marks' column, with words beside it down a side, where
    /// there is room for them. Quiet until the pointer is on it.
    private func drawNewTab(color: NSColor, radius: CGFloat, leading: CGFloat, painter: ChromePainter) {
        guard let rect = layoutNewTab(after: tabFrames) else { return }
        let ink = hoveringNewTab ? color : color.withAlphaComponent(color.alphaComponent * 0.8)
        if hoveringNewTab { painter.fill(.rect(rect, radius: radius), color.withAlphaComponent(0.08)) }
        let inset = max(6, CGFloat(style.padding) / 2)
        let x = style.isVertical ? rect.minX + inset + Self.spinnerSize / 2 : rect.midX
        drawPixels(
            Self.plus, centre: CGPoint(x: x, y: rect.midY), cell: markCell(painter),
            color: ink, painter: painter)
        guard style.isVertical else { return }
        let label = NSAttributedString(
            string: "New tab",
            attributes: [.font: Self.font(for: .directory, style: style, bold: false), .foregroundColor: ink])
        let textX = rect.minX + CGFloat(style.padding) + max(0, leading - CGFloat(style.padding) / 2)
        let size = label.size()
        painter.draw(
            label,
            in: CGRect(
                x: textX, y: (rect.midY - ceil(size.height) / 2).rounded(),
                width: min(ceil(size.width), max(0, rect.maxX - inset - textX)), height: ceil(size.height)))
    }

    // MARK: - Footer

    /// A sparkle for what is new, a question mark for Help and a gear for
    /// Settings, in pixels.
    private static let sparkle = ["..x..", "..x..", "xx.xx", "..x..", "..x.."]
    private static let question = [".xxxx.", "xx..xx", "....xx", "...xx.", "..xx..", "......", "..xx.."]
    private static let gear = [
        "..x..x..", ".xxxxxx.", "xxx..xxx", ".x....x.", ".x....x.", "xxx..xxx", ".xxxxxx.", "..x..x..",
    ]

    private static let changelogLabel = "What's new"

    /// The foot of a sidebar: a rule, "What's new" with the version, the
    /// question mark and the gear. Quiet at rest; the one under the pointer
    /// lights.
    private func drawFooter(
        color: NSColor, accent: NSColor, radius: CGFloat, painter: ChromePainter
    ) {
        guard let layout = layoutFooter() else { return }
        let inset = max(6, CGFloat(style.padding) / 2)
        let quiet = color.withAlphaComponent(color.alphaComponent * 0.8)
        let row = layout.changelog ?? layout.help
        painter.fill(
            .rect(
                snap(
                    CGRect(
                        x: row.minX + inset, y: row.minY - 6, width: layout.settings.maxX - row.minX - inset * 2,
                        height: 1))),
            color.withAlphaComponent(0.12))
        let cell = markCell(painter)

        if let rect = layout.changelog, let version, let text = layoutFooterText() {
            let lit = hoveredFooter == .changelog
            if lit { painter.fill(.rect(rect, radius: radius), color.withAlphaComponent(0.08)) }
            drawPixels(
                Self.sparkle, centre: CGPoint(x: rect.minX + inset + Self.spinnerSize / 2, y: rect.midY), cell: cell,
                color: lit ? accent : quiet, painter: painter)
            let font = Self.font(for: .directory, style: style, bold: false)
            painter.draw(
                NSAttributedString(
                    string: Self.changelogLabel, attributes: [.font: font, .foregroundColor: lit ? color : quiet]),
                in: text.label)
            if let number = text.version {
                let faint = quiet.withAlphaComponent(quiet.alphaComponent * 0.7)
                painter.draw(
                    NSAttributedString(string: version, attributes: [.font: font, .foregroundColor: faint]), in: number)
            }
        }

        for (button, rect, art) in [
            (FooterButton.help, layout.help, Self.question), (.settings, layout.settings, Self.gear),
        ] {
            let lit = hoveredFooter == button
            if lit { painter.fill(.rect(rect, radius: radius), color.withAlphaComponent(0.08)) }
            drawPixels(
                art, centre: CGPoint(x: rect.midX, y: rect.midY), cell: cell,
                color: lit ? color : quiet, painter: painter)
        }
    }

    /// Which footer button is at a point.
    func footerButton(at point: CGPoint) -> FooterButton? {
        guard let layout = layoutFooter() else { return nil }
        if layout.changelog?.contains(point) == true { return .changelog }
        if layout.help.contains(point) { return .help }
        if layout.settings.contains(point) { return .settings }
        return nil
    }

    // MARK: - Input

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseMoved(with event: NSEvent) {
        hover(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseExited(with event: NSEvent) {
        hover(at: nil)
    }

    /// Lights the tab under `point`, and its close button when the point is
    /// on it. Redraws only for a change.
    func hover(at point: CGPoint?) {
        let job = point.flatMap { p in jobFrames.first { $0.rect.contains(p) }?.rect }
        if job != hoveredJob {
            hoveredJob = job
            needsDisplay = true
        }
        let onNew = point.map { layoutNewTab(after: tabFrames)?.contains($0) == true } ?? false
        if onNew != hoveringNewTab {
            hoveringNewTab = onNew
            needsDisplay = true
        }
        let footer = point.flatMap(footerButton(at:))
        if footer != hoveredFooter {
            let wasOnChangelog = hoveredFooter == .changelog
            hoveredFooter = footer
            needsDisplay = true
            if wasOnChangelog != (footer == .changelog) { onHoverChangelog?(footer == .changelog) }
        }
        let index = point.flatMap { p in tabFrames.firstIndex { $0.contains(p) } }
        let onExpand = index.map { isExpandButton(at: point!, ofTab: $0) } ?? false
        let tip: String? =
            if onNew {
                "New Tab (⌘T)"
            } else if footer == .help {
                "Help on GitHub"
            } else if onExpand, let index {
                tabs[index].expansion == nil ? "Expand Tab" : "Collapse Tab"
            } else {
                nil
            }
        if tip != toolTip { toolTip = tip }
        if onExpand != hoveringExpand {
            hoveringExpand = onExpand
            needsDisplay = true
        }
        let onClose =
            index.map { tabs.count > 1 && closeRect(in: head(ofTab: $0)).insetBy(dx: -2, dy: -2).contains(point!) }
            ?? false
        guard index != hovered || onClose != hoveringClose else { return }
        if index != hovered { onHover?(index) }
        hovered = index
        hoveringClose = onClose
        needsDisplay = true
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let job = jobFrames.first(where: { $0.rect.contains(point) }) {
            onSelectJob?(job.name)
            return
        }
        if layoutNewTab(after: tabFrames)?.contains(point) == true {
            onNewTab?()
            // The plus moves down for the new tab, out from under the pointer.
            hover(at: nil)
            return
        }
        switch footerButton(at: point) {
        case .changelog: return onShowChangelog?() ?? ()
        case .help: return onOpenHelp?() ?? ()
        case .settings: return onOpenSettings?() ?? ()
        case nil: break
        }
        guard let index = tabFrames.firstIndex(where: { $0.contains(point) })
        else { return }

        if isExpandButton(at: point, ofTab: index), !event.modifierFlags.contains(.option) {
            onToggleExpanded?(index)
            return
        }

        // The close button shows while the pointer is over a tab, so a bar
        // at rest is the theme's alone; Option-click closes too.
        let onCloseButton = tabs.count > 1 && closeRect(in: head(ofTab: index)).insetBy(dx: -2, dy: -2).contains(point)
        if onCloseButton || event.modifierFlags.contains(.option) {
            onClose?(index)
            hover(at: nil)
        } else {
            onSelect?(index)
        }
    }

    private func isExpandButton(at point: CGPoint, ofTab index: Int) -> Bool {
        guard tabs.indices.contains(index), tabs[index].canExpand else { return false }
        return expandRect(in: head(ofTab: index)).insetBy(dx: -1, dy: -2).contains(point)
    }

    /// Where a tab is drawn, in the bar's coordinates.
    func frame(ofTab index: Int) -> CGRect? {
        // Laid out afresh: the drawn frames lag a resize until the next draw.
        let frames = layoutTabs()
        return frames.indices.contains(index) ? frames[index] : nil
    }

    /// Where a job's line is drawn, by name, in the bar's coordinates; the
    /// count's line for nil.
    func frame(ofJob name: String?) -> CGRect? {
        layoutJobs(below: layoutTabs())?.rows.first { $0.name == name }?.rect
    }

    /// The tab at a point, for tests and hit-testing callers.
    public func tabIndex(at point: CGPoint) -> Int? {
        if tabFrames.isEmpty { tabFrames = layoutTabs() }
        return tabFrames.firstIndex { $0.contains(point) }
    }
}
