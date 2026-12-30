import AppKit
import TTYApp
import TTYConfig

/// What the command palette lists: every menu command that can run now, and
/// every theme.
///
/// Read from the menu bar rather than kept as a second list, so a command
/// added to a menu is in the palette with its title and shortcut, and one
/// the menu would grey out is not offered.
@MainActor
enum PaletteCatalog {
    static func commands(menu: NSMenu, settings: SettingsModel) -> [PaletteCommand] {
        menuCommands(menu) + themeCommands(settings)
    }

    static func menuCommands(_ menu: NSMenu) -> [PaletteCommand] {
        var commands: [PaletteCommand] = []
        for top in menu.items {
            guard let submenu = top.submenu else { continue }
            // Validation runs against the responder chain as it is now --
            // the focused pane -- which is what a command will run against.
            submenu.update()
            let group = submenu.title.isEmpty ? "Scry" : submenu.title
            for item in submenu.items {
                guard !item.isSeparatorItem, !item.isHidden, item.submenu == nil, item.isEnabled,
                    let action = item.action, action != #selector(AppDelegate.toggleCommandPalette(_:))
                else { continue }
                let shortcut = shortcut(of: item)
                commands.append(
                    PaletteCommand(
                        title: item.title,
                        detail: shortcut.isEmpty ? group : "\(group)  \(shortcut)"
                    ) { [weak item] in
                        guard let item else { return }
                        NSApp.sendAction(action, to: item.target, from: item)
                    })
            }
        }
        return commands
    }

    static func themeCommands(_ settings: SettingsModel) -> [PaletteCommand] {
        settings.refreshThemes()
        return settings.themes.map { entry in
            PaletteCommand(title: "Theme: \(entry.title)", detail: entry.name) { [weak settings] in
                // Through the settings, so the file says what is on screen.
                settings?.choose(themeAt: entry.path)
            }
        }
    }

    /// A menu item's key equivalent the way menus draw it: ⌃⌥⇧⌘, then the key.
    static func shortcut(of item: NSMenuItem) -> String {
        let key = item.keyEquivalent
        guard !key.isEmpty else { return "" }
        let flags = item.keyEquivalentModifierMask
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        // An uppercase letter is drawn shifted, as the menu draws it.
        if flags.contains(.shift) || (key.count == 1 && key != key.lowercased()) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        let names: [String: String] = [
            " ": "Space", "\r": "↩", "\u{1b}": "⎋", "\t": "⇥",
            "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→",
        ]
        return text + (names[key] ?? key.uppercased())
    }
}
