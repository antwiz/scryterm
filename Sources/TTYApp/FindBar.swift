import AppKit

/// The bar Cmd-F opens over a pane: a field, how many matches, and buttons
/// to move between them.
///
/// It only reports what the user did; the pane owns the search.
@MainActor
final class FindBar: NSVisualEffectView, NSSearchFieldDelegate {
    var onChange: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onClose: (() -> Void)?

    let field = NSSearchField()
    private let count = NSTextField(labelWithString: "")

    static let size = NSSize(width: 330, height: 34)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 8

        field.placeholderString = "Find"
        field.sendsSearchStringImmediately = true
        field.delegate = self
        field.target = self
        field.action = #selector(textChanged)

        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right

        let previous = button("chevron.up", "Previous match (⇧⌘G)", #selector(previousTapped))
        let next = button("chevron.down", "Next match (⌘G)", #selector(nextTapped))
        let close = button("xmark", "Close (Esc)", #selector(closeTapped))

        let row = NSStackView(views: [field, count, previous, next, close])
        row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 6)
        row.frame = bounds
        row.autoresizingMask = [.width, .height]
        count.widthAnchor.constraint(equalToConstant: 64).isActive = true
        addSubview(row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    /// "3 of 12", "12" while none is selected, "No matches", or nothing.
    func show(matches: Int, selected: Int?, needle: String) {
        count.stringValue =
            switch (needle.isEmpty, matches, selected) {
            case (true, _, _): ""
            case (false, 0, _): "No matches"
            case (false, _, let index?): "\(index + 1) of \(matches)"
            case (false, _, nil): "\(matches)"
            }
    }

    private func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage()
        let button = NSButton(image: image, target: self, action: action)
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.toolTip = tip
        return button
    }

    @objc private func textChanged() { onChange?(field.stringValue) }
    @objc private func nextTapped() { onNext?() }
    @objc private func previousTapped() { onPrevious?() }
    @objc private func closeTapped() { onClose?() }

    // Return moves on, Shift-Return back, Escape closes: the keys of every
    // find bar, which the field would otherwise spend on itself.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { onPrevious?() } else { onNext?() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        default:
            return false
        }
    }
}
