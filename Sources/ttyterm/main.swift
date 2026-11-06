// The terminal, in a window.
//
//   swift run ttyterm
//   swift run ttyterm --theme themes/cyberpunk.css
//   swift run ttyterm --theme themes/fantasy.css --size 15
//   swift run ttyterm --font "SF Mono" --glow 1.2 -- vim
//
// Settings live in ~/.config/ttyerminal/config (`key = value` lines), edited by
// hand or in the Settings window; flags here win over it.

import AppKit

// Launched from Finder or the Dock, the working directory is the root of the
// disk, and that is where the shell would open. Only the app does this: a bare
// executable in `/` was started there by someone.
if Bundle.main.bundleURL.pathExtension == "app",
   FileManager.default.currentDirectoryPath == "/" {
    FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)

let menu = MainMenu.build(commands: PaneCommands.shared)
application.mainMenu = menu.menu

let delegate = AppDelegate(options: parseOptions(), tabMenu: menu.tabs)
application.delegate = delegate
application.run()
