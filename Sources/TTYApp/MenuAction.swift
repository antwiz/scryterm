import AppKit

/// A menu item that runs a closure, so a drawn view's menus need no
/// selectors of their own. The item holds its action as its represented
/// object; the action holds only its closure, so nothing cycles.
@MainActor
final class MenuAction: NSObject {
    private let perform: () -> Void

    private init(perform: @escaping () -> Void) { self.perform = perform }

    static func item(_ title: String, perform: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(perform: perform)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }

    @objc private func fire() { perform() }
}
