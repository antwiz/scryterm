import AppKit
import TTYApp

/// The app's menu bar.
///
/// Without a main menu AppKit gives an app no standard key equivalents at
/// all, so this is what makes Cmd-Q, Cmd-C and the pane shortcuts work.
@MainActor
enum MainMenu {
    static func build(commands: PaneCommands) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(submenu(appMenu()))
        menu.addItem(submenu(shellMenu()))
        menu.addItem(submenu(editMenu()))
        menu.addItem(submenu(viewMenu()))
        menu.addItem(submenu(paneMenu(commands)))
        menu.addItem(submenu(tabMenu(commands)))
        menu.addItem(submenu(helpMenu()))
        return menu
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.submenu = menu
        return item
    }

    private static func item(
        _ title: String,
        _ action: Selector,
        _ key: String,
        _ modifiers: NSEvent.ModifierFlags = .command,
        target: AnyObject? = nil,
        tag: Int = 0
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        item.tag = tag
        return item
    }

    /// Nil targets: the responder chain ends at the app's delegate, which
    /// owns the settings. Shortcuts follow macOS's conventions where it has
    /// one (⌘, for Settings, ⌘Q, ⌘H); the rest are chosen so as not to
    /// collide with them, ⇧⌘, sitting beside Settings for a reload.
    private static func appMenu() -> NSMenu {
        let menu = NSMenu()
        // The standard panel reads the version and copyright from Info.plist.
        menu.addItem(item("About Scry", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""))
        menu.addItem(item("Check for Updates…", #selector(AppDelegate.checkForUpdates(_:)), ""))
        menu.items.last?.tag = updatesTag
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(item("Open Config File", #selector(AppDelegate.openConfigFile(_:)), ""))
        menu.addItem(item("Reload Configuration", #selector(AppDelegate.reloadConfig(_:)), ",", [.command, .shift]))
        menu.addItem(item("Welcome to Scry…", #selector(AppDelegate.showWelcome(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item("Hide Scry", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item("Quit Scry", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    /// Marks Check for Updates, which a build with no feed leaves out.
    private static let updatesTag = 7302

    static func showUpdates(_ shown: Bool, in menu: NSMenu?) {
        for item in menu?.items.compactMap(\.submenu).flatMap(\.items) ?? [] where item.tag == updatesTag {
            item.isHidden = !shown
        }
    }

    /// Marks the Shell menu's scheduled-jobs items, separator included.
    private static let jobsTag = 7301

    /// Shows or hides the scheduled-jobs commands. A hidden item's shortcut
    /// does nothing either.
    static func showJobs(_ shown: Bool, in menu: NSMenu?) {
        for item in menu?.items.compactMap(\.submenu).flatMap(\.items) ?? [] where item.tag == jobsTag {
            item.isHidden = !shown
        }
    }

    /// Windows. The name and shortcuts a Mac terminal's users expect.
    private static func shellMenu() -> NSMenu {
        let menu = NSMenu(title: "Shell")
        menu.addItem(item("New Window", #selector(AppDelegate.newWindow(_:)), "n"))
        // Its own key is global, from the config; the menu works without one.
        menu.addItem(item("Quick Terminal", #selector(AppDelegate.toggleQuickTerminal(_:)), ""))
        // An agent, a prompt and a time; each run opens as a tab. Hidden,
        // with the separator above, unless `scheduled-jobs` is on.
        let jobsSeparator = NSMenuItem.separator()
        jobsSeparator.tag = jobsTag
        menu.addItem(jobsSeparator)
        menu.addItem(item("New Scheduled Job…", #selector(AppDelegate.newScheduledJob(_:)), "j", [.command, .option]))
        menu.items.last?.tag = jobsTag
        menu.addItem(item("Show Scheduled Jobs", #selector(AppDelegate.showScheduledJobs(_:)), ""))
        menu.items.last?.tag = jobsTag
        menu.addItem(.separator())
        // A file opens in an editor beside the focused pane; Save reaches
        // whichever editor has focus, and is greyed out over a terminal.
        menu.addItem(item("Open File…", #selector(AppDelegate.openFile(_:)), "o"))
        menu.addItem(item("Save", #selector(EditorView.saveDocument(_:)), "s"))
        menu.addItem(.separator())
        menu.addItem(item("Close Window", #selector(AppDelegate.closeWindow(_:)), "w", [.command, .option]))
        return menu
    }

    /// The font size, for this session, over whatever the theme chose.
    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Bigger", #selector(AppDelegate.makeTextBigger(_:)), "+"))
        // Plus is shifted on most layouts; Cmd-= is the same key unshifted,
        // and what people press. A hidden item still answers its shortcut.
        let unshifted = item("Bigger", #selector(AppDelegate.makeTextBigger(_:)), "=")
        unshifted.isHidden = true
        unshifted.allowsKeyEquivalentWhenHidden = true
        menu.addItem(unshifted)
        menu.addItem(item("Smaller", #selector(AppDelegate.makeTextSmaller(_:)), "-"))
        menu.addItem(item("Actual Size", #selector(AppDelegate.makeTextStandardSize(_:)), "0"))
        menu.addItem(.separator())
        menu.addItem(item("Show Changes", #selector(AppDelegate.toggleChanges(_:)), "e", [.command, .shift]))
        // ⌘B, the key people already reach for to toggle a sidebar.
        menu.addItem(item("Show Files", #selector(AppDelegate.toggleFiles(_:)), "b"))
        // ⌘I for info: what the tab is doing, in words.
        menu.addItem(item("Show Tab Activity", #selector(AppDelegate.toggleTabActivity(_:)), "i"))
        // The same, kept open under the tab's name in the sidebar.
        menu.addItem(item("Expand Tab", #selector(AppDelegate.toggleTabExpanded(_:)), "i", [.command, .option]))
        // The focused pane's dev server, in the browser.
        menu.addItem(item("Open Dev Server", #selector(AppDelegate.openDevServer(_:)), "o", [.command, .shift]))
        menu.addItem(item("Show Dashboard", #selector(AppDelegate.toggleDashboard(_:)), "b", [.command, .option]))
        // The focused Markdown file, formatted or as source.
        menu.addItem(
            item(
                "Show Formatted Markdown", #selector(EditorView.toggleMarkdownPreview(_:)), "p", [.command, .option]))
        menu.addItem(.separator())
        // ⇧⌘P, the key people already reach for to open a command palette.
        menu.addItem(item("Command Palette", #selector(AppDelegate.toggleCommandPalette(_:)), "p", [.command, .shift]))
        return menu
    }

    /// Nil targets, so Cmd-C/V/A travel the responder chain to the terminal
    /// view. Without these AppKit never dispatches them at all -- the view's
    /// copy(_:) would simply never be called.
    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        // Undo, Redo and Cut answer only in an editor; over a terminal
        // nothing in the chain takes them, so they are greyed out.
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())
        // Nil targets too: Find belongs to whichever pane has focus, or to
        // its find bar's field, which hands it up the chain to the pane.
        menu.addItem(item("Find…", #selector(TerminalView.showFind(_:)), "f"))
        menu.addItem(item("Find Next", #selector(TerminalView.findNext(_:)), "g"))
        menu.addItem(item("Find Previous", #selector(TerminalView.findPrevious(_:)), "g", [.command, .shift]))
        return menu
    }

    /// Targeted at PaneCommands rather than left to the responder chain,
    /// because they act on the window's arrangement and must work whichever
    /// pane currently has focus.
    private static func paneMenu(_ commands: PaneCommands) -> NSMenu {
        let menu = NSMenu(title: "Panes")
        func add(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            menu.addItem(item(title, action, key, modifiers, target: commands))
        }
        add("Split Right", #selector(PaneCommands.splitRight(_:)), "d")
        add("Split Down", #selector(PaneCommands.splitDown(_:)), "d", [.command, .shift])
        add("Close Pane", #selector(PaneCommands.closePane(_:)), "w")
        menu.addItem(.separator())
        // A terminal for the user's own commands, which the tab's agents
        // read and never type into.
        add("New Companion Pane", #selector(PaneCommands.newCompanion(_:)), "")
        add("Make Companion", #selector(PaneCommands.toggleCompanion(_:)), "")
        menu.addItem(.separator())
        // Cmd-Option-arrow: the same shape as moving between panes in every
        // tiling window manager, and it does not collide with a program's own
        // Cmd-arrow.
        add("Focus Left", #selector(PaneCommands.focusLeft(_:)), "\u{2190}", [.command, .option])
        add("Focus Right", #selector(PaneCommands.focusRight(_:)), "\u{2192}", [.command, .option])
        add("Focus Up", #selector(PaneCommands.focusUp(_:)), "\u{2191}", [.command, .option])
        add("Focus Down", #selector(PaneCommands.focusDown(_:)), "\u{2193}", [.command, .option])
        menu.addItem(.separator())
        add("Next Pane", #selector(PaneCommands.cycleForward(_:)), "]")
        add("Previous Pane", #selector(PaneCommands.cycleBack(_:)), "[")
        menu.addItem(.separator())
        // The pane whose alert arrived most recently, in whichever tab it is.
        add("Jump to Latest Alert", #selector(PaneCommands.jumpToAlert(_:)), "u", [.command, .shift])
        return menu
    }

    private static func tabMenu(_ commands: PaneCommands) -> NSMenu {
        let menu = NSMenu(title: "Tabs")
        func add(
            _ title: String, _ action: Selector, _ key: String,
            _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0
        ) {
            menu.addItem(item(title, action, key, modifiers, target: commands, tag: tag))
        }
        add("New Tab", #selector(PaneCommands.newTab(_:)), "t")
        add("Close Tab", #selector(PaneCommands.closeTab(_:)), "w", [.command, .shift])
        menu.addItem(.separator())
        add("Next Tab", #selector(PaneCommands.nextTab(_:)), "}", [.command, .shift])
        add("Previous Tab", #selector(PaneCommands.previousTab(_:)), "{", [.command, .shift])
        menu.addItem(.separator())
        for ordinal in 1...9 {
            add("Tab \(ordinal)", #selector(PaneCommands.selectTab(_:)), String(ordinal), tag: ordinal)
        }
        return menu
    }

    /// Last, and named Help: that is how AppKit knows to put its search of
    /// the menus in it.
    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("Report an Issue on GitHub", #selector(AppDelegate.showIssues(_:)), ""))
        return menu
    }
}
