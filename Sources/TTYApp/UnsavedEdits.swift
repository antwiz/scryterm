import AppKit

/// The question a close asks when files open in it have unsaved edits.
///
/// Asked before the question about running programs, and on its own: a
/// window can hold both, and losing typed text is the one thing a close
/// cannot give back.
@MainActor
public enum UnsavedEdits {
    /// Saves, discards or cancels. True when the close may go ahead.
    public static func resolve(_ editors: [EditorView]) -> Bool {
        guard !editors.isEmpty else { return true }
        let alert = NSAlert()
        if editors.count == 1 {
            alert.messageText = "Save the changes to \(editors[0].title)?"
        } else {
            alert.messageText = "Save the changes to \(editors.count) files?"
            alert.informativeText = editors.map(\.title).joined(separator: ", ")
        }
        if alert.informativeText.isEmpty { alert.informativeText = "Your edits are lost if you don't save them." }
        alert.addButton(withTitle: editors.count == 1 ? "Save" : "Save All")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return editors.allSatisfy { $0.save() }
        case .alertSecondButtonReturn:
            for editor in editors { editor.discardEdits() }
            return true
        default:
            return false
        }
    }
}
