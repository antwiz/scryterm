import AppKit
import TTYAttention
import TTYChanges
import TTYEditor
import TTYTheme

/// A file open in a pane: the text, editable, with line numbers and colour,
/// and for Markdown a formatted view a click away.
///
/// It lives in the pane tree beside the terminals, so a file an agent
/// mentions opens next to the agent and both stay in view while either
/// edits it. The file on disk is the truth: a change made there reloads an
/// untouched buffer at once, and asks before replacing one with unsaved
/// edits.
public final class EditorView: NSView, NSMenuItemValidation {
    public enum Mode: Equatable, Sendable {
        case source
        /// Markdown, formatted.
        case preview
    }

    public private(set) var url: URL
    public private(set) var language: SourceLanguage
    public private(set) var mode: Mode = .source

    /// The user focused the editor, by clicking in it or tabbing to it.
    var onFocus: ((EditorView) -> Void)?
    /// A link in the formatted view names a file, or the user asked to open
    /// one, which belongs in the editor rather than in another app.
    var onOpenFile: ((EditorView, URL, FileLocation?) -> Void)?
    /// The header's close button was pressed.
    var onClose: ((EditorView) -> Void)?
    /// The title or the unsaved state changed, for whatever shows them.
    var onStateChanged: ((EditorView) -> Void)?

    let textView: EditorTextView
    private let scrollView = NSScrollView()
    private let ruler: LineNumberRuler
    private let header = EditorHeader()
    private let banner = EditorBanner()
    /// Markdown, formatted and editable: an edit there is made to the
    /// source and the view rebuilt from it.
    let formattedView = FormattedTextView.make()
    private let formattedScroll = NSScrollView()
    private var formatted: FormattedMarkdown?
    /// Set while a formatted edit writes the source, which then must not
    /// rebuild the view a second time.
    private var applyingFormattedEdit = false
    /// How the file differs from the last commit, as git says, for the
    /// changed lines' tint and the gutter's bars.
    public private(set) var changes: FileChange?
    private var changeColours: [Hunk.Kind: NSColor] = [:]
    /// A commit whose lines are picked out instead of the working changes.
    public private(set) var picked: (commit: Commit, lines: [Int])?
    private var pickColour = NSColor.controlAccentColor

    private var file = TextFile()
    /// The text as last loaded or saved, to tell an edit from an undo back.
    private var savedText = ""
    /// The bytes last read or written, so a save of ours is not reported
    /// back as a change on disk.
    private var diskData: Data?
    private var watch: FileWatch?
    private var highlightTimer: Timer?
    private var highlightGeneration = 0
    private var theme: ResolvedTheme?
    private var tokenColours: [TokenKind: NSColor] = [:]
    private var edited = false

    /// Whether the buffer holds edits the file does not.
    public var isDirty: Bool { edited && textView.string != savedText }

    public var title: String { url.lastPathComponent }

    /// Opens `url`. Throws when it is not a text file this can show.
    public init(url: URL) throws {
        self.url = url.standardizedFileURL
        language = .detect(fileName: url.lastPathComponent)
        textView = EditorTextView.make()
        ruler = LineNumberRuler(textView: textView)
        super.init(frame: .zero)
        configureTextView()
        addSubview(header)
        addSubview(scrollView)
        addSubview(formattedScroll)
        addSubview(banner)
        configureFormattedView()
        banner.isHidden = true
        header.onModeChange = { [weak self] mode in self?.show(mode) }
        header.onUnpick = { [weak self] in self?.unpick() }
        header.onClose = { [weak self] in
            guard let self else { return }
            self.onClose?(self)
        }
        banner.onReload = { [weak self] in self?.reloadFromDisk(force: true) }
        banner.onKeep = { [weak self] in
            self?.banner.isHidden = true
            self?.needsLayout = true
        }
        try load()
        // Markdown is for reading: it opens formatted, the source a click away.
        if language.isMarkdown {
            header.showsModeSwitch = true
            show(.preview)
        }
        startWatching()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    deinit {
        MainActor.assumeIsolated {
            watch?.stop()
            highlightTimer?.invalidate()
        }
    }

    public override var isFlipped: Bool { true }

    private func configureTextView() {
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.delegate = self
        textView.onFocus = { [weak self] in
            guard let self else { return }
            self.onFocus?(self)
        }
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        setWraps(language.isMarkdown || language == .plain)
    }

    private func configureFormattedView() {
        formattedView.isRichText = true
        formattedView.importsGraphics = false
        formattedView.allowsUndo = false
        formattedView.usesFindBar = true
        formattedView.isIncrementalSearchingEnabled = true
        formattedView.isAutomaticQuoteSubstitutionEnabled = false
        formattedView.isAutomaticDashSubstitutionEnabled = false
        formattedView.isAutomaticTextReplacementEnabled = false
        formattedView.isAutomaticSpellingCorrectionEnabled = false
        formattedView.isAutomaticLinkDetectionEnabled = false
        formattedView.smartInsertDeleteEnabled = false
        formattedView.isVerticallyResizable = true
        formattedView.isHorizontallyResizable = false
        formattedView.autoresizingMask = [.width]
        formattedView.minSize = .zero
        formattedView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        formattedView.delegate = self
        formattedView.onFocus = { [weak self] in
            guard let self else { return }
            self.onFocus?(self)
        }
        formattedView.onLink = { [weak self] link in self?.follow(link) }
        formattedScroll.documentView = formattedView
        formattedScroll.hasVerticalScroller = true
        formattedScroll.autohidesScrollers = true
        formattedScroll.drawsBackground = true
        formattedScroll.isHidden = true
    }

    /// Prose wraps; code scrolls sideways, so its indentation stays readable.
    private func setWraps(_ wraps: Bool) {
        scrollView.hasHorizontalScroller = !wraps
        textView.isHorizontallyResizable = !wraps
        // A text view that is not to wrap must not be stretched to the
        // clip view either: with both, its frame starts under the gutter.
        textView.autoresizingMask = wraps ? [.width] : []
        textView.textContainer?.widthTracksTextView = wraps
        textView.textContainer?.containerSize = NSSize(
            width: wraps ? scrollView.contentSize.width : CGFloat.greatestFiniteMagnitude,
            height: .greatestFiniteMagnitude)
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        let headerHeight = EditorHeader.height
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight)
        var top = headerHeight
        if !banner.isHidden {
            banner.frame = NSRect(x: 0, y: top, width: bounds.width, height: EditorBanner.height)
            top += EditorBanner.height
        }
        let content = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        let first = scrollView.frame.isEmpty
        scrollView.frame = content
        if first { scrollToStart() }
        formattedScroll.frame = content
        // A reading column, centred, rather than lines the width of the pane.
        let margin = max(24, (content.width - 780) / 2)
        if abs(formattedView.textContainerInset.width - margin) > 0.5 {
            formattedView.textContainerInset = NSSize(width: margin, height: 20)
        }
    }

    // MARK: - Theme

    func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        let background = Self.colour(theme.background)
        let foreground = Self.colour(theme.foreground)
        let size = CGFloat(theme.fontSize)
        let font =
            theme.fontFamily.flatMap { NSFont(name: $0, size: size) }
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        textView.font = font
        textView.typingAttributes = [.font: font, .foregroundColor: foreground]
        textView.textColor = foreground
        textView.backgroundColor = background
        textView.insertionPointColor = theme.cursor.map(Self.colour) ?? foreground
        textView.selectedTextAttributes = [
            .backgroundColor: theme.selectionBackground.map(Self.colour)
                ?? foreground.withAlphaComponent(0.25)
        ]
        scrollView.backgroundColor = background
        formattedView.backgroundColor = background
        formattedScroll.backgroundColor = background
        formattedView.insertionPointColor = textView.insertionPointColor
        formattedView.selectedTextAttributes = textView.selectedTextAttributes
        ruler.apply(font: font, foreground: foreground, background: background)
        let chromeBackground = Self.colour(theme.tabs.background ?? theme.background)
        header.apply(background: chromeBackground, foreground: foreground, fontFamily: theme.tabs.fontFamily)
        banner.appearance = header.appearance
        banner.apply(background: chromeBackground, foreground: foreground, accent: Self.colour(theme.ansi[3]))
        tokenColours = Self.tokenColours(theme)
        func ansi(_ index: Int) -> NSColor {
            theme.ansi.indices.contains(index) ? Self.colour(theme.ansi[index]) : foreground
        }
        changeColours = [.added: ansi(2), .modified: ansi(4), .removed: ansi(1)]
        pickColour = ChangesView.Palette(theme).accent
        applyChanges()
        highlightNow()
        if mode == .preview { renderFormatted(caretSource: nil) }
    }

    static func colour(_ c: ThemeColor) -> NSColor {
        NSColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255, blue: CGFloat(c.blue) / 255, alpha: 1)
    }

    /// Code is coloured from the theme's own palette, so a file reads in
    /// the colours the terminal beside it uses.
    static func tokenColours(_ theme: ResolvedTheme) -> [TokenKind: NSColor] {
        func ansi(_ index: Int) -> NSColor {
            theme.ansi.indices.contains(index) ? colour(theme.ansi[index]) : colour(theme.foreground)
        }
        let muted = colour(theme.foreground).withAlphaComponent(0.55)
        return [
            .comment: muted, .quote: muted,
            .string: ansi(2), .code: ansi(2),
            .number: ansi(3), .literal: ansi(3), .listMarker: ansi(3),
            .keyword: ansi(5),
            .type: ansi(6),
            .attribute: ansi(4), .property: ansi(4), .link: ansi(4), .heading: ansi(4),
            .emphasis: ansi(6), .strong: ansi(1),
        ]
    }

    // MARK: - Loading and saving

    private func load() throws {
        let data = try Data(contentsOf: url)
        let (text, file) = try TextFile.decode(data)
        self.file = file
        diskData = data
        savedText = text
        edited = false
        textView.string = text
        textView.undoManager?.removeAllActions()
        header.update(title: title, language: language.name, dirty: false)
        highlightNow()
        scrollToStart()
        refreshChanges()
    }

    /// The gutter floats over the clip view as a content inset, and a text
    /// view that scrolls sideways starts at zero, under it, unless placed.
    private func scrollToStart() {
        let insets = scrollView.contentView.contentInsets
        scrollView.contentView.scroll(to: NSPoint(x: -insets.left, y: -insets.top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The file changed on disk. An untouched buffer follows it, keeping the
    /// caret and scroll where they were; one with edits asks first.
    func reloadFromDisk(force: Bool = false) {
        guard let data = try? Data(contentsOf: url) else { return }
        guard data != diskData || force else { return }
        if isDirty, !force {
            diskData = data
            banner.message = "\(title) changed on disk while you were editing it."
            banner.isHidden = false
            needsLayout = true
            return
        }
        guard let (text, file) = try? TextFile.decode(data) else { return }
        let selection = textView.selectedRange()
        let origin = scrollView.contentView.bounds.origin
        self.file = file
        diskData = data
        savedText = text
        edited = false
        textView.string = text
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        banner.isHidden = true
        needsLayout = true
        header.update(title: title, language: language.name, dirty: false)
        highlightNow()
        if mode == .preview { renderFormatted(caretSource: nil) }
        refreshChanges()
        if let picked { pick(picked.commit) }
        onStateChanged?(self)
    }

    private func startWatching() {
        watch = FileWatch(url: url) { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.reloadFromDisk() }
            }
        }
    }

    /// Writes the buffer in the file's own encoding and line endings. In
    /// place rather than by rename, so the file keeps its permissions -- an
    /// executable script stays executable -- and a hard link stays one file.
    @discardableResult
    public func save() -> Bool {
        var text = textView.string
        if !file.canEncode(text) {
            let alert = NSAlert()
            alert.messageText = "\(title) cannot be saved as \(file.encoding.description)."
            alert.informativeText = "It now holds characters that encoding cannot store. Save it as UTF-8 instead?"
            alert.addButton(withTitle: "Save as UTF-8")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            file.encoding = .utf8
            file.byteOrderMark = false
        }
        // A buffer that ended without a newline stays that way; nothing is
        // added that the user did not type.
        text = textView.string
        let data = file.encode(text)
        do {
            try data.write(to: url)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return false
        }
        file = file.saved(as: data)
        diskData = data
        savedText = text
        edited = false
        banner.isHidden = true
        needsLayout = true
        header.update(title: title, language: language.name, dirty: false)
        if mode == .preview { renderFormatted(caretSource: nil) }
        refreshChanges()
        onStateChanged?(self)
        return true
    }

    /// Forgets the buffer's edits as unsaved, for a close the user said to
    /// go ahead with without saving. The text stays until the view goes.
    public func discardEdits() {
        savedText = textView.string
        edited = false
    }

    /// Moves the caret to a line and column and shows it.
    public func reveal(_ location: FileLocation?) {
        guard let location, let offset = location.offset(in: textView.string) else { return }
        if mode == .preview, let formatted {
            let at = NSRange(location: formatted.renderedOffset(forSource: offset), length: 0)
            formattedView.setSelectedRange(at)
            formattedView.scrollRangeToVisible(at)
            return
        }
        let range = NSRange(location: offset, length: 0)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        textView.showFindIndicator(for: (textView.string as NSString).lineRange(for: range))
    }

    // MARK: - Mode

    /// Flips between the source and the formatted text, keeping the caret
    /// on the same character.
    public func show(_ mode: Mode) {
        guard language.isMarkdown || mode == .source else { return }
        let caret: Int
        switch self.mode {
        case .source: caret = textView.selectedRange().location
        case .preview: caret = formatted?.sourceOffset(forRendered: formattedView.selectedRange().location) ?? 0
        }
        self.mode = mode
        header.mode = mode
        switch mode {
        case .source:
            formattedScroll.isHidden = true
            scrollView.isHidden = false
            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: min(caret, length), length: 0))
            textView.scrollRangeToVisible(textView.selectedRange())
            window?.makeFirstResponder(textView)
        case .preview:
            formattedScroll.isHidden = false
            scrollView.isHidden = true
            renderFormatted(caretSource: caret)
            formattedView.scrollRangeToVisible(formattedView.selectedRange())
            window?.makeFirstResponder(formattedView)
        }
        needsLayout = true
    }

    /// Rebuilds the formatted text from the source, with the caret on the
    /// character at `caretSource` when given, else where it was.
    private func renderFormatted(caretSource: Int?) {
        guard let theme else { return }
        let caret = caretSource ?? formatted?.sourceOffset(forRendered: formattedView.selectedRange().location) ?? 0
        let doc = FormattedMarkdown(textView.string)
        formatted = doc
        let style = MarkdownStyle(theme: theme, tokens: tokenColours)
        let origin = formattedScroll.contentView.bounds.origin
        formattedView.unmarkText()
        formattedView.textStorage?.setAttributedString(style.attributed(doc))
        formattedScroll.contentView.scroll(to: origin)
        formattedScroll.reflectScrolledClipView(formattedScroll.contentView)
        let at = min(doc.renderedOffset(forSource: caret), (doc.text as NSString).length)
        formattedView.setSelectedRange(NSRange(location: at, length: 0))
        tintFormattedChanges()
    }

    // MARK: - Changes

    /// Asks git how the file differs from the last commit, off the main
    /// thread, through the same hardened invocation the changes panel uses.
    func refreshChanges() {
        let file = url
        Task.detached(priority: .utility) {
            let found = Self.lookUpChanges(of: file)
            await MainActor.run { [weak self] in
                self?.changes = found
                self?.applyChanges()
            }
        }
    }

    nonisolated static func lookUpChanges(of url: URL) -> FileChange? {
        let real = RepositoryWatcher.realPath(url.path)
        let folder = (real as NSString).deletingLastPathComponent
        guard let found = Repository.root(containing: folder), let git = GitChanges.locate() else { return nil }
        let root = RepositoryWatcher.realPath(found)
        guard real.hasPrefix(root + "/") else { return nil }
        return try? git.change(ofFile: String(real.dropFirst(root.count + 1)), root: root)
    }

    /// What the tint shows: a picked commit's lines, else the working
    /// tree's changes, each run of lines with its colour.
    private var shownHunks: [(hunk: Hunk, colour: NSColor)] {
        if let picked {
            var runs: [(hunk: Hunk, colour: NSColor)] = []
            for line in picked.lines {
                if let last = runs.last, last.hunk.newStart + last.hunk.newCount == line {
                    runs[runs.count - 1].hunk.newCount += 1
                } else {
                    runs.append((Hunk(oldStart: 0, oldCount: 0, newStart: line, newCount: 1), pickColour))
                }
            }
            return runs
        }
        guard let changes, !changes.isBinary else { return [] }
        return changes.hunks.compactMap { hunk in changeColours[hunk.kind].map { (hunk, $0) } }
    }

    /// The source lines each shown hunk covers, as character ranges.
    private func changedRanges() -> [(NSRange, NSColor)] {
        let text = textView.string as NSString
        var starts = [0]
        var search = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: "\n", range: search)
            guard found.location != NSNotFound else { break }
            starts.append(NSMaxRange(found))
            search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        }
        return shownHunks.compactMap { hunk, colour in
            guard hunk.newCount > 0, hunk.newStart >= 1, hunk.newStart <= starts.count else { return nil }
            let first = starts[hunk.newStart - 1]
            let lastLine = hunk.newStart - 1 + hunk.newCount
            let end = lastLine < starts.count ? starts[lastLine] : text.length
            return (NSRange(location: first, length: max(0, end - first)), colour)
        }
    }

    /// Tints changed lines in whichever view shows them and marks them in
    /// the gutter: green for new lines, blue for rewritten ones, a red tick
    /// where lines went -- or a picked commit's lines in the accent.
    private func applyChanges() {
        var lines: [Int: NSColor] = [:]
        var removed: Set<Int> = []
        for (hunk, colour) in shownHunks {
            if hunk.newCount == 0 {
                removed.insert(hunk.newStart)
            } else {
                for line in hunk.newStart..<(hunk.newStart + hunk.newCount) { lines[line] = colour }
            }
        }
        ruler.lineColours = lines
        ruler.removedAfter = removed
        ruler.removedColour = changeColours[.removed]
        ruler.needsDisplay = true
        if let layout = textView.layoutManager {
            let length = (textView.string as NSString).length
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
            for (range, colour) in changedRanges() where NSMaxRange(range) <= length {
                layout.addTemporaryAttribute(
                    .backgroundColor, value: colour.withAlphaComponent(0.14), forCharacterRange: range)
            }
        }
        header.commit = picked.map { "\($0.commit.shortHash) · " + Untrusted.text($0.commit.subject, limit: 80) }
        if mode == .preview { renderFormatted(caretSource: nil) }
    }

    private func tintFormattedChanges() {
        guard let formatted, let storage = formattedView.textStorage else { return }
        for (range, colour) in changedRanges() {
            let start = formatted.renderedOffset(forSource: range.location)
            let end = formatted.renderedOffset(forSource: max(range.location, NSMaxRange(range) - 1))
            let span = NSRange(location: start, length: min(storage.length, end + 1) - start)
            guard span.length > 0 else { continue }
            storage.addAttribute(.backgroundColor, value: colour.withAlphaComponent(0.14), range: span)
        }
    }

    // MARK: - A commit picked out

    /// Picks out the lines `commit` wrote that are still in the file, from
    /// blame on the file as it is, in place of the working tree's changes,
    /// and shows the first. The header names the commit until it is let go.
    public func pick(_ commit: Commit) {
        picked = (commit, [])
        applyChanges()
        let file = url
        Task.detached(priority: .utility) {
            let lines = Self.lookUpLines(of: commit, in: file)
            await MainActor.run { [weak self] in
                guard let self, self.picked?.commit.hash == commit.hash else { return }
                self.picked = (commit, lines)
                self.applyChanges()
                if let first = lines.first { self.reveal(FileLocation(path: file.path, line: first)) }
            }
        }
    }

    /// Back to the working tree's changes.
    public func unpick() {
        picked = nil
        applyChanges()
    }

    nonisolated static func lookUpLines(of commit: Commit, in url: URL) -> [Int] {
        let real = RepositoryWatcher.realPath(url.path)
        let folder = (real as NSString).deletingLastPathComponent
        guard let found = Repository.root(containing: folder), let git = GitChanges.locate() else { return [] }
        let root = RepositoryWatcher.realPath(found)
        guard real.hasPrefix(root + "/") else { return [] }
        return (try? git.lines(introducedBy: commit.hash, file: String(real.dropFirst(root.count + 1)), root: root))
            ?? []
    }

    /// The first changed line, for opening a file at its change.
    public var firstChangedLine: Int? {
        changes?.hunks.map { max(1, $0.newStart) }.min()
    }

    /// Makes an edit of the formatted text in the source instead, through
    /// the source view so it is one undoable change like any other.
    private func applyFormattedEdit(_ range: NSRange, _ replacement: String) {
        guard let formatted else { return }
        var range = range
        // Text an input method is committing replaces its marked text, which
        // the formatting does not know: it goes where the marking began.
        if formattedView.hasMarkedText() {
            let marked = formattedView.markedRange()
            if NSIntersectionRange(marked, range).length > 0 || range == marked {
                range = NSRange(location: marked.location, length: 0)
            }
        }
        guard let edit = formatted.edit(replacing: range, with: replacement) else {
            NSSound.beep()
            return
        }
        let ranges = edit.ranges.map { NSValue(range: $0) }
        guard textView.shouldChangeText(inRanges: ranges, replacementStrings: edit.strings),
            let storage = textView.textStorage
        else { return }
        applyingFormattedEdit = true
        storage.beginEditing()
        for (range, string) in zip(edit.ranges, edit.strings).reversed() {
            storage.replaceCharacters(in: range, with: string)
        }
        storage.endEditing()
        textView.didChangeText()
        applyingFormattedEdit = false
        textView.setSelectedRange(NSRange(location: edit.caret, length: 0))
        renderFormatted(caretSource: edit.caret)
    }

    /// Command-click on a link in the formatted text. A web link goes to the
    /// browser under the rules a terminal's links follow; one to another file
    /// opens it in the editor.
    private func follow(_ link: String) {
        if let url = URL(string: link), let scheme = url.scheme?.lowercased(), scheme != "file" {
            if Links.isSafeToOpen(url) { NSWorkspace.shared.open(url) }
            return
        }
        let parts = link.split(separator: "#", maxSplits: 1).map(String.init)
        let path = (parts.first ?? "").removingPercentEncoding ?? (parts.first ?? "")
        guard !path.isEmpty else { return }
        let target =
            path.hasPrefix("/") || link.hasPrefix("file:")
            ? URL(fileURLWithPath: URL(string: link)?.path ?? path)
            : url.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
        let line = parts.count > 1 ? FileLocation.from(fileURL: URL(string: "file:///x#" + parts[1])!) : nil
        onOpenFile?(
            self, target, line.flatMap { $0.line == nil ? nil : FileLocation(path: target.path, line: $0.line) })
    }

    // MARK: - Commands

    @objc public func saveDocument(_ sender: Any?) { save() }

    @objc public func toggleMarkdownPreview(_ sender: Any?) {
        show(mode == .source ? .preview : .source)
    }

    @objc public func revealInFinder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // Find goes by the same selectors as a terminal's, so the Edit menu's
    // items reach whichever kind of pane has focus.
    @objc public func showFind(_ sender: Any?) { finderAction(.showFindInterface) }
    @objc public func findNext(_ sender: Any?) { finderAction(.nextMatch) }
    @objc public func findPrevious(_ sender: Any?) { finderAction(.previousMatch) }

    private func finderAction(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        (mode == .preview ? formattedView : textView).performTextFinderAction(item)
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleMarkdownPreview(_:)):
            menuItem.title = mode == .preview ? "Show Markdown Source" : "Show Formatted Markdown"
            return language.isMarkdown
        case #selector(saveDocument(_:)): return true
        default: return true
        }
    }

    // MARK: - Highlighting

    private func scheduleHighlight() {
        highlightTimer?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.highlightNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        highlightTimer = timer
    }

    /// Scans off the main thread and colours with temporary attributes,
    /// which are not part of the text: they never reach the undo stack or
    /// the saved file.
    private func highlightNow() {
        highlightGeneration += 1
        let generation = highlightGeneration
        let text = textView.string
        let language = language
        Task.detached(priority: .userInitiated) {
            let tokens = Highlighter.tokens(in: text, language: language)
            let lines = text.utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
            await MainActor.run { [weak self] in
                guard let self, generation == self.highlightGeneration else { return }
                self.applyTokens(tokens)
                self.ruler.fit(lines: lines)
            }
        }
    }

    private func applyTokens(_ tokens: [Token]) {
        guard let layout = textView.layoutManager, !tokenColours.isEmpty else { return }
        let length = (textView.string as NSString).length
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
        for token in tokens where NSMaxRange(token.range) <= length {
            guard let colour = tokenColours[token.kind] else { continue }
            layout.addTemporaryAttribute(.foregroundColor, value: colour, forCharacterRange: token.range)
        }
    }
}

// MARK: - Text delegate

extension EditorView: NSTextViewDelegate {
    public func textView(
        _ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString string: String?
    ) -> Bool {
        guard view === formattedView else { return true }
        // Composition stays in the view until the input method commits it.
        if formattedView.composing { return true }
        if let string { applyFormattedEdit(range, string) }
        return false
    }

    public func textDidChange(_ notification: Notification) {
        guard (notification.object as AnyObject?) !== formattedView else { return }
        if mode == .preview, !applyingFormattedEdit {
            // An undo, or a reload: the source moved under the formatted text.
            renderFormatted(caretSource: textView.selectedRange().location)
        }
        let wasDirty = edited
        edited = true
        let dirty = isDirty
        header.update(title: title, language: language.name, dirty: dirty)
        if wasDirty != dirty || !wasDirty { onStateChanged?(self) }
        scheduleHighlight()
        ruler.needsDisplay = true
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        guard (notification.object as AnyObject?) !== formattedView else { return }
        ruler.needsDisplay = true
    }
}

// MARK: - Pieces

/// The text view, which tells its editor when it takes focus.
final class EditorTextView: NSTextView {
    var onFocus: (() -> Void)?

    static func make() -> EditorTextView {
        // TextKit 1: the line-number ruler and temporary-attribute colouring
        // both work through the layout manager.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        return EditorTextView(frame: .zero, textContainer: container)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    /// Tab inserts a tab, as in code; the pane commands own focus changes.
    override func insertTab(_ sender: Any?) { insertText("\t", replacementRange: selectedRange()) }
}

/// Line numbers down the left, in the editor's font, the current line
/// brighter.
final class LineNumberRuler: NSRulerView {
    private weak var textView: NSTextView?
    private var font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    private var foreground = NSColor.secondaryLabelColor
    private var background = NSColor.textBackgroundColor
    /// Lines changed since the last commit, and lines after which some went.
    var lineColours: [Int: NSColor] = [:]
    var removedAfter: Set<Int> = []
    var removedColour: NSColor?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: nil, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not supported") }

    func apply(font: NSFont, foreground: NSColor, background: NSColor) {
        self.font = NSFont.monospacedDigitSystemFont(ofSize: max(9, font.pointSize - 1), weight: .regular)
        self.foreground = foreground
        self.background = background
        fit(lines: lineCount)
        needsDisplay = true
    }

    private var lineCount = 1

    /// Widens the gutter for the number of lines. Never while drawing: the
    /// scroll view must tile again after a change, or the text slides under
    /// the gutter by the difference.
    func fit(lines: Int) {
        lineCount = lines
        let digits = max(3, String(lines).count)
        let width = ceil(("8" as NSString).size(withAttributes: [.font: font]).width) * CGFloat(digits) + 16
        guard abs(width - ruleThickness) > 0.5 else { return }
        let clip = scrollView?.contentView
        let atStart = clip.map { $0.bounds.minX <= -$0.contentInsets.left + 0.5 } ?? false
        ruleThickness = width
        scrollView?.tile()
        // Kept at the left edge if it was there, rather than under the gutter.
        if atStart, let clip {
            clip.scroll(to: NSPoint(x: -clip.contentInsets.left, y: clip.bounds.minY))
            scrollView?.reflectScrolledClipView(clip)
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        background.setFill()
        bounds.fill()
        guard let textView, let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let text = textView.string as NSString
        let visible = textView.visibleRect
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let characters = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        // Lines before the visible ones, counted once per draw: cheap next to
        // laying the text out, and always right after an edit.
        var line = 1
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: characters.location), options: [.byLines, .substringNotRequired]
        ) { _, _, _, _ in line += 1 }
        if characters.location > 0, text.character(at: characters.location - 1) != 10 { line -= 1 }

        let caretLine = text.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
        let inset = textView.textContainerInset.height
        var index = characters.location
        func draw(_ number: Int, at y: CGFloat, height: CGFloat, current: Bool) {
            let label = "\(number)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: foreground.withAlphaComponent(current ? 0.9 : 0.4),
            ]
            let size = label.size(withAttributes: attributes)
            let origin = convert(NSPoint(x: 0, y: y), from: textView)
            if let colour = lineColours[number] {
                colour.setFill()
                NSRect(x: ruleThickness - 4, y: origin.y, width: 3, height: height).fill()
            }
            if removedAfter.contains(number), let colour = removedColour {
                colour.setFill()
                NSRect(x: ruleThickness - 8, y: origin.y + height - 1.5, width: 7, height: 3).fill()
            }
            if number == 1, removedAfter.contains(0), let colour = removedColour {
                colour.setFill()
                NSRect(x: ruleThickness - 8, y: origin.y - 1.5, width: 7, height: 3).fill()
            }
            label.draw(
                at: NSPoint(x: ruleThickness - size.width - 8, y: origin.y + (height - size.height) / 2),
                withAttributes: attributes)
        }
        while index < NSMaxRange(characters) {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            let glyph = layout.glyphIndexForCharacter(at: lineRange.location)
            let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(line, at: fragment.minY + inset, height: fragment.height, current: lineRange == caretLine)
            line += 1
            index = NSMaxRange(lineRange)
        }
        // The empty line after a final newline, which has no characters.
        if NSMaxRange(characters) == text.length, text.length == 0 || text.character(at: text.length - 1) == 10 {
            let fragment = layout.extraLineFragmentRect
            if fragment.height > 0 {
                draw(
                    line, at: fragment.minY + inset, height: fragment.height, current: caretLine.location == text.length
                )
            }
        }
    }
}

/// The editor's title row: the file, whether it has unsaved edits, its
/// language, and for Markdown the switch between source and formatted.
final class EditorHeader: NSView {
    static let height: CGFloat = 28

    var onModeChange: ((EditorView.Mode) -> Void)?
    var onClose: (() -> Void)?
    var onUnpick: (() -> Void)?
    /// The commit picked out, named beside the title, with its own ×.
    var commit: String? {
        didSet {
            guard commit != oldValue else { return }
            commitChip.title = commit ?? ""
            commitChip.isHidden = commit == nil
            needsLayout = true
        }
    }
    var showsModeSwitch = false {
        didSet {
            modeSwitch.isHidden = !showsModeSwitch
            needsLayout = true
        }
    }
    var mode: EditorView.Mode = .source {
        didSet { modeSwitch.selectedSegment = mode == .source ? 0 : 1 }
    }

    private let closeButton = NSButton()
    private let commitChip = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private let languageLabel = NSTextField(labelWithString: "")
    private let modeSwitch = NSSegmentedControl(
        labels: ["Source", "Formatted"], trackingMode: .selectOne, target: nil, action: nil)
    private var background = NSColor.windowBackgroundColor
    private var foreground = NSColor.labelColor

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        languageLabel.lineBreakMode = .byTruncatingTail
        modeSwitch.selectedSegment = 0
        modeSwitch.controlSize = .small
        modeSwitch.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        modeSwitch.target = self
        modeSwitch.action = #selector(modeChanged(_:))
        modeSwitch.isHidden = true
        modeSwitch.setToolTip("Show the source (⌥⌘P)", forSegment: 0)
        modeSwitch.setToolTip("Show it formatted (⌥⌘P)", forSegment: 1)
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        closeButton.target = self
        closeButton.action = #selector(closePressed)
        closeButton.toolTip = "Close (⌘W)"
        closeButton.setAccessibilityLabel("Close file")
        commitChip.isBordered = false
        commitChip.bezelStyle = .regularSquare
        commitChip.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Stop showing")
        commitChip.imagePosition = .imageTrailing
        commitChip.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        commitChip.lineBreakMode = .byTruncatingTail
        commitChip.isHidden = true
        commitChip.target = self
        commitChip.action = #selector(unpickPressed)
        commitChip.toolTip = "Lines this commit wrote. Click to show the uncommitted changes instead."
        for view in [closeButton, titleLabel, commitChip, languageLabel, modeSwitch] as [NSView] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    @objc private func closePressed() { onClose?() }
    @objc private func unpickPressed() { onUnpick?() }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        onModeChange?(sender.selectedSegment == 0 ? .source : .preview)
    }

    func apply(background: NSColor, foreground: NSColor, fontFamily: String?) {
        self.background = background
        self.foreground = foreground
        // Controls follow the theme's page, not the system's: a light switch
        // on a dark bar reads as a hole.
        let page = background.usingColorSpace(.sRGB) ?? background
        let luminance = 0.2126 * page.redComponent + 0.7152 * page.greenComponent + 0.0722 * page.blueComponent
        appearance = NSAppearance(named: luminance < 0.5 ? .darkAqua : .aqua)
        titleLabel.font = TabBarView.font(family: fontFamily, size: 12, bold: true)
        languageLabel.font = TabBarView.font(family: fontFamily, size: 11, bold: false)
        titleLabel.textColor = foreground
        closeButton.contentTintColor = foreground.withAlphaComponent(0.6)
        languageLabel.textColor = foreground.withAlphaComponent(0.5)
        commitChip.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        commitChip.contentTintColor = foreground.withAlphaComponent(0.7)
        needsDisplay = true
        needsLayout = true
    }

    func update(title: String, language: String, dirty: Bool) {
        // The dot is the unsaved mark: the one thing about the file that the
        // user must not miss before closing it.
        titleLabel.stringValue = dirty ? "● \(title)" : title
        languageLabel.stringValue = language
        setAccessibilityLabel(dirty ? "\(title), edited" : title)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let padding: CGFloat = 10
        var right = bounds.width - padding
        if !modeSwitch.isHidden {
            modeSwitch.sizeToFit()
            let size = modeSwitch.frame.size
            modeSwitch.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right = modeSwitch.frame.minX - 8
        }
        let close: CGFloat = 18
        closeButton.frame = NSRect(x: padding - 4, y: (bounds.height - close) / 2, width: close, height: close)
        let left = closeButton.frame.maxX + 4
        titleLabel.sizeToFit()
        // The file's name comes first: the language gives up its room, and
        // goes, before the name is shortened.
        languageLabel.sizeToFit()
        let languageWidth = min(languageLabel.frame.width, 120)
        let chipWidth = commitChip.isHidden ? 0 : commitChip.fittingSize.width + 12
        languageLabel.isHidden = right - left - chipWidth - languageWidth - 8 < titleLabel.frame.width
        if !languageLabel.isHidden {
            languageLabel.frame = NSRect(
                x: right - languageWidth, y: (bounds.height - languageLabel.frame.height) / 2, width: languageWidth,
                height: languageLabel.frame.height)
            right = languageLabel.frame.minX - 8
        }
        if !commitChip.isHidden {
            commitChip.sizeToFit()
            let width = min(commitChip.frame.width + 4, max(0, (right - 120) * 0.6))
            commitChip.frame = NSRect(
                x: right - width, y: (bounds.height - commitChip.frame.height) / 2, width: width,
                height: commitChip.frame.height)
            right = commitChip.frame.minX - 8
        }
        titleLabel.frame = NSRect(
            x: left, y: (bounds.height - titleLabel.frame.height) / 2, width: max(0, right - left),
            height: titleLabel.frame.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        foreground.withAlphaComponent(0.12).setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

/// The question a change on disk asks when the buffer has edits of its own.
final class EditorBanner: NSView {
    static let height: CGFloat = 30

    var onReload: (() -> Void)?
    var onKeep: (() -> Void)?
    var message = "" { didSet { label.stringValue = message } }

    private let label = NSTextField(labelWithString: "")
    private let reload = NSButton(title: "Reload from Disk", target: nil, action: nil)
    private let keep = NSButton(title: "Keep My Edits", target: nil, action: nil)
    private var background = NSColor.windowBackgroundColor
    private var accent = NSColor.systemYellow

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 12)
        for button in [reload, keep] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
        }
        reload.action = #selector(reloadPressed)
        keep.action = #selector(keepPressed)
        for view in [label, reload, keep] as [NSView] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    @objc private func reloadPressed() { onReload?() }
    @objc private func keepPressed() { onKeep?() }

    func apply(background: NSColor, foreground: NSColor, accent: NSColor) {
        self.background = background
        self.accent = accent
        label.textColor = foreground
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        keep.sizeToFit()
        reload.sizeToFit()
        var right = bounds.width - 8
        for button in [keep, reload] {
            let size = button.frame.size
            button.frame = NSRect(
                x: right - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
            right = button.frame.minX - 6
        }
        label.sizeToFit()
        label.frame = NSRect(
            x: 12, y: (bounds.height - label.frame.height) / 2, width: max(0, right - 18), height: label.frame.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        accent.withAlphaComponent(0.18).setFill()
        bounds.fill()
        accent.setFill()
        NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
    }
}
