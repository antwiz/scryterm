import AppKit
import TTYApp
import Testing

@testable import scry

@MainActor
private func items(_ menu: NSMenu, shown: Bool = true) -> [NSMenuItem] {
    menu.items.compactMap(\.submenu).flatMap(\.items).filter { !shown || !$0.isHidden }
}

@MainActor
@Test func scheduledJobsAreInTheMenuOnlyWhileTheyAreOn() throws {
    let menu = MainMenu.build(commands: PaneCommands())
    let shell = try #require(menu.items.compactMap(\.submenu).first { $0.title == "Shell" })
    func jobs() -> [String] { items(menu).map(\.title).filter { $0.contains("Scheduled") } }
    let rows = shell.items.filter { !$0.isHidden }.count

    MainMenu.showJobs(false, in: menu)
    #expect(jobs().isEmpty)
    let visible = shell.items.filter { !$0.isHidden }
    #expect(visible.count == rows - 3, "both commands and their separator, nothing else")
    #expect(zip(visible, visible.dropFirst()).allSatisfy { !($0.isSeparatorItem && $1.isSeparatorItem) })

    MainMenu.showJobs(true, in: menu)
    #expect(jobs() == ["New Scheduled Job…", "Show Scheduled Jobs", "Open Scheduled in Window"])
}

@MainActor
@Test func noTwoCommandsShareAShortcut() {
    // AppKit gives the key to the first and says nothing about the second.
    let menu = MainMenu.build(commands: PaneCommands())
    var taken: [String: String] = [:]
    for item in items(menu, shown: false) where !item.keyEquivalent.isEmpty {
        let shortcut = PaletteCatalog.shortcut(of: item)
        #expect(taken[shortcut] == nil, "\(shortcut): \(taken[shortcut] ?? "") and \(item.title)")
        taken[shortcut] = item.title
    }
    #expect(taken.count > 40)
}

@MainActor
@Test func thePaletteOffersWhatTheMenuWouldRunNow() throws {
    let menu = NSMenu()
    let group = NSMenu(title: "Panes")
    group.autoenablesItems = false
    let top = NSMenuItem()
    top.submenu = group
    menu.addItem(top)
    let action = #selector(PaneCommands.splitDown(_:))
    let split = NSMenuItem(title: "Split Down", action: action, keyEquivalent: "d")
    split.keyEquivalentModifierMask = [.command, .shift]
    let grey = NSMenuItem(title: "Greyed", action: action, keyEquivalent: "")
    grey.isEnabled = false
    let hidden = NSMenuItem(title: "Hidden", action: action, keyEquivalent: "")
    hidden.isHidden = true
    let palette = NSMenuItem(
        title: "Command Palette", action: #selector(AppDelegate.toggleCommandPalette(_:)), keyEquivalent: "p")
    for item in [split, .separator(), grey, hidden, palette] { group.addItem(item) }

    let commands = PaletteCatalog.menuCommands(menu)
    #expect(commands.map(\.title) == ["Split Down"])
    #expect(commands.first?.detail == "Panes  ⇧⌘D")
}

@MainActor
@Test func everySectionHasAWindowCommand() throws {
    let menu = MainMenu.build(commands: PaneCommands())
    let window = try #require(menu.items.compactMap(\.submenu).first { $0.title == "Window" })
    let sections = window.items.filter { $0.action == #selector(PaneCommands.toggleSectionWindow(_:)) }
        .compactMap { MainMenu.section(of: $0) }
    #expect(sections == ChangesView.Section.allCases)
}

/// Pressed as a keyboard presses them: an arrow arrives as AppKit's name for
/// the key, and a menu item with the arrow's character never hears it.
@MainActor
@Test func theArrowShortcutsAnswerToTheArrowKeys() throws {
    final class Pressed: NSObject {
        var title: String?
        @objc func press(_ item: NSMenuItem) { title = item.title }
    }
    // A menu sends its action through the app, which has to exist.
    _ = NSApplication.shared
    let pressed = Pressed()
    let menu = MainMenu.build(commands: PaneCommands())
    for submenu in menu.items.compactMap(\.submenu) {
        submenu.autoenablesItems = false
        for item in submenu.items where !item.isSeparatorItem {
            item.target = pressed
            item.action = #selector(Pressed.press(_:))
        }
    }
    let presses: [(Int, NSEvent.ModifierFlags, String, String)] = [
        (NSUpArrowFunctionKey, .command, "Previous Prompt", "⌘↑"),
        (NSDownArrowFunctionKey, .command, "Next Prompt", "⌘↓"),
        (NSLeftArrowFunctionKey, [.command, .option], "Focus Left", "⌥⌘←"),
        (NSRightArrowFunctionKey, [.command, .option], "Focus Right", "⌥⌘→"),
        (NSUpArrowFunctionKey, [.command, .option], "Focus Up", "⌥⌘↑"),
        (NSDownArrowFunctionKey, [.command, .option], "Focus Down", "⌥⌘↓"),
    ]
    for (key, modifiers, title, shortcut) in presses {
        let characters = String(try #require(Unicode.Scalar(key)))
        let event = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers.union([.numericPad, .function]),
                timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0))
        pressed.title = nil
        #expect(menu.performKeyEquivalent(with: event), "\(title)")
        #expect(pressed.title == title)
        #expect(items(menu).first { $0.title == title }.map(PaletteCatalog.shortcut(of:)) == shortcut)
    }
}
