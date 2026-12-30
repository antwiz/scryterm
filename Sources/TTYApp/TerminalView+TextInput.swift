import AppKit
import TTYVT

/// Input methods: Japanese, Chinese and Korean input, dead keys, the emoji
/// picker and dictation.
///
/// All of them reach a view through `NSTextInputClient`, and only when the
/// view runs its keys through `interpretKeyEvents`. Composition is a
/// conversation: the input method shows uncommitted ("marked") text while the
/// user types, then commits the result with `insertText`. The program only
/// ever sees what was committed -- never the keystrokes spent composing it.
///
/// `@preconcurrency` because the protocol predates actor annotations, and
/// AppKit only ever calls it on the main thread; the conformance checks
/// that at run time instead of at compile time.
extension TerminalView: @preconcurrency NSTextInputClient {
    /// A key, by way of the input method: let the system have the key, then
    /// decide from what it did.
    func interpretKey(_ event: NSEvent) {
        let action: KeyEncoder.Action = event.isARepeat ? .repeatKey : .press
        let wasComposing = hasMarkedText()

        committedDuringKey = []
        defer { committedDuringKey = nil }
        interpretKeyEvents([event])
        let committed = committedDuringKey ?? []
        showPreedit()

        if !committed.isEmpty {
            // The input method turned this key into text: an ordinary letter,
            // the é that ends a dead key, a confirmed word. That text is what
            // the key inserts.
            for text in committed { handle(event, action: action, text: text) }
            return
        }
        // Still composing, or this key ended a composition without committing
        // anything (Escape, Backspace through the last of it): the key
        // belonged to the input method, not to the program.
        if hasMarkedText() || wasComposing { return }
        handle(event, action: action)
    }

    public func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        unmarkText()
        guard !text.isEmpty else { return }
        if committedDuringKey != nil {
            committedDuringKey?.append(text)
            return
        }
        // Outside a key: dictation, the emoji picker, a layout switch that
        // flushed a composition. Typed text, so straight to the program as a
        // keyboard would send it, never as a paste.
        try? session.send(text)
        userInputCount += 1
        returnToBottom()
        needsRedraw = true
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString) ?? NSAttributedString(string: (string as? String) ?? "")
        // Inside a key, `interpretKey` shows it once the key is done.
        if committedDuringKey == nil { showPreedit() }
    }

    public func unmarkText() {
        guard markedText.length > 0 else { return }
        markedText = NSAttributedString()
        if committedDuringKey == nil { showPreedit() }
    }

    public func hasMarkedText() -> Bool { markedText.length > 0 }

    public func markedRange() -> NSRange {
        hasMarkedText() ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
    }

    public func selectedRange() -> NSRange {
        // The insertion point is the end of whatever is being composed.
        NSRange(location: markedText.length, length: 0)
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?)
        -> NSAttributedString?
    {
        nil
    }

    public func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    /// Where the candidate window and the dictation indicator go: the cursor
    /// cell, in screen coordinates.
    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        let cell = cursorRect
        guard let window else { return cell }
        return window.convertToScreen(convert(cell, to: nil))
    }

    /// Keys the input method did not want arrive as commands -- `moveLeft:`,
    /// `insertNewline:` -- which mean nothing here: `interpretKey` encodes the
    /// key itself. Doing nothing also spares the system beep.
    public override func doCommand(by selector: Selector) {}

    // MARK: - Preedit

    /// The cursor cell, in this view's points.
    var cursorRect: NSRect {
        let (column, row) = cursorCell
        let cell = cellSizeInPoints
        let padding = CGFloat(renderer.options.padding) / backingScale
        return NSRect(
            x: padding + CGFloat(column) * cell.width, y: padding + CGFloat(row) * cell.height,
            width: cell.width, height: cell.height
        )
    }

    /// Shows what is being composed over the cursor, or removes it.
    func showPreedit() {
        guard hasMarkedText() else {
            preedit?.removeFromSuperview()
            preedit = nil
            return
        }
        let view = preedit ?? PreeditView()
        if preedit == nil {
            addSubview(view)
            preedit = view
        }
        view.show(markedText.string, at: cursorRect, cellHeight: cellSizeInPoints.height)
    }
}

/// Composed-but-uncommitted text, underlined at the cursor the way every
/// macOS text field shows it. An overlay rather than cells in the grid: the
/// program has not been sent it, so it is not the terminal's to draw.
@MainActor
final class PreeditView: NSTextField {
    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        textColor = .textColor
        lineBreakMode = .byClipping
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    func show(_ text: String, at cursor: NSRect, cellHeight: CGFloat) {
        let font = NSFont.monospacedSystemFont(ofSize: cellHeight * 0.72, weight: .regular)
        attributedStringValue = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ])
        sizeToFit()
        frame = NSRect(x: cursor.minX, y: cursor.minY, width: max(frame.width, cursor.width), height: cursor.height)
    }

    // Clicks go to the terminal underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
