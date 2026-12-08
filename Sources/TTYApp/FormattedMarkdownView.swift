import AppKit
import TTYEditor
import TTYTheme

extension NSAttributedString.Key {
    /// A link's target in the formatted view. Not `.link`, which an editable
    /// text view follows on a plain click: here a click places the caret,
    /// and Command-click follows.
    static let markdownLink = NSAttributedString.Key("scry.markdownLink")
}

/// The formatted Markdown's text view. It never edits itself: every change
/// is refused here and made to the source instead, which is parsed again
/// and shown (`EditorView`). Only text being composed by an input method
/// stays in the view until it is committed.
final class FormattedTextView: NSTextView {
    var onFocus: (() -> Void)?
    var onLink: ((String) -> Void)?
    /// Set while an input method is composing, when the view must hold the
    /// marked text itself.
    private(set) var composing = false

    static func make() -> FormattedTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        return FormattedTextView(frame: .zero, textContainer: container)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        composing = true
        defer { composing = false }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), let link = link(at: event) {
            onLink?(link)
            return
        }
        super.mouseDown(with: event)
    }

    private func link(at event: NSEvent) -> String? {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        guard let storage = textStorage, index < storage.length else { return nil }
        return storage.attribute(.markdownLink, at: index, effectiveRange: nil) as? String
    }
}

/// How formatted Markdown looks: the theme's colours, a proportional face
/// for prose and the terminal's own for code.
@MainActor
struct MarkdownStyle {
    var foreground: NSColor
    var background: NSColor
    var accent: NSColor
    var body: NSFont
    var mono: NSFont
    var tokens: [TokenKind: NSColor]

    init(theme: ResolvedTheme, tokens: [TokenKind: NSColor]) {
        foreground = EditorView.colour(theme.foreground)
        background = EditorView.colour(theme.background)
        accent = tokens[.link] ?? foreground
        let size = CGFloat(max(13, theme.fontSize + 1))
        body = NSFont.systemFont(ofSize: size)
        mono =
            theme.fontFamily.flatMap { NSFont(name: $0, size: size * 0.9) }
            ?? NSFont.monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
        self.tokens = tokens
    }

    func attributed(_ doc: FormattedMarkdown) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (index, run) in doc.runs.enumerated() {
            let piece = NSMutableAttributedString(string: run.text, attributes: attributes(run))
            if case .code(let language) = run.block, run.role == .text,
                let language = language.flatMap(SourceLanguage.named)
            {
                for token in Highlighter.tokens(in: run.text, language: language) {
                    guard let colour = tokens[token.kind] else { continue }
                    piece.addAttribute(.foregroundColor, value: colour, range: token.range)
                }
            }
            _ = index
            out.append(piece)
        }
        return out
    }

    private func attributes(_ run: FormattedMarkdown.Run) -> [NSAttributedString.Key: Any] {
        var font = body
        var colour = foreground
        var attributes: [NSAttributedString.Key: Any] = [:]
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.2
        paragraph.paragraphSpacing = body.pointSize * 0.75
        switch run.block {
        case .paragraph:
            break
        case .heading(let level):
            let scale: CGFloat = [1.9, 1.45, 1.2, 1.05, 1, 0.95][min(max(level, 1), 6) - 1]
            font = NSFont.systemFont(ofSize: body.pointSize * scale, weight: level <= 2 ? .bold : .semibold)
            paragraph.paragraphSpacingBefore = font.pointSize * 0.5
            paragraph.paragraphSpacing = font.pointSize * 0.35
            if level >= 5 { colour = foreground.withAlphaComponent(0.7) }
        case .quote:
            paragraph.firstLineHeadIndent = 18
            paragraph.headIndent = 18
            colour = foreground.withAlphaComponent(0.65)
        case .listItem(let depth):
            let step: CGFloat = 22
            paragraph.firstLineHeadIndent = CGFloat(depth) * step
            paragraph.headIndent = CGFloat(depth + 1) * step
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: CGFloat(depth + 1) * step)]
            paragraph.paragraphSpacing = body.pointSize * 0.25
        case .code:
            font = mono
            paragraph.lineHeightMultiple = 1.1
            paragraph.firstLineHeadIndent = 12
            paragraph.headIndent = 12
            attributes[.backgroundColor] = foreground.withAlphaComponent(0.07)
        case .table, .html:
            font = mono
            paragraph.lineHeightMultiple = 1.1
            if run.block == .html { colour = foreground.withAlphaComponent(0.6) }
        case .rule:
            colour = foreground.withAlphaComponent(0.3)
        }
        if run.role == .marker { colour = run.block == .rule ? colour : foreground.withAlphaComponent(0.6) }
        if run.role == .separator { attributes[.backgroundColor] = nil }

        let inline = run.inline
        if inline.contains(.code) {
            font = mono
            attributes[.backgroundColor] = foreground.withAlphaComponent(0.09)
        }
        var traits: NSFontTraitMask = []
        if inline.contains(.strong) { traits.insert(.boldFontMask) }
        if inline.contains(.emphasis) { traits.insert(.italicFontMask) }
        if !traits.isEmpty { font = NSFontManager.shared.convert(font, toHaveTrait: traits) }
        if inline.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            colour = foreground.withAlphaComponent(0.6)
        }
        if inline.contains(.link) {
            colour = accent
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attributes[.underlineColor] = accent.withAlphaComponent(0.4)
            if let link = run.link { attributes[.markdownLink] = link }
        }
        attributes[.font] = font
        attributes[.foregroundColor] = colour
        attributes[.paragraphStyle] = paragraph
        return attributes
    }
}
