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
    #expect(jobs() == ["New Scheduled Job…", "Show Scheduled Jobs"])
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
