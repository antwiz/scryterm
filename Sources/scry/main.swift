// The terminal, in a window.
//
//   swift run scry
//   swift run scry --theme themes/cyberpunk.css
//   swift run scry --theme themes/fantasy.css --size 15
//   swift run scry --font "SF Mono" --glow 1.2 -- vim
//
// Settings live in ~/.config/scry/config (`key = value` lines), edited by
// hand or in the Settings window; flags here win over it. A nightly
// (`scripts/nightly.sh`) has a folder of its own.

import AppKit
import TTYConfig

// Launched from Finder or the Dock, the working directory is the root of the
// disk, and that is where the shell would open. Only the app does this: a bare
// executable in `/` was started there by someone.
if Bundle.main.bundleURL.pathExtension == "app",
    FileManager.default.currentDirectoryPath == "/"
{
    FileManager.default.changeCurrentDirectoryPath(NSHomeDirectory())
}

// Before anything reads them.
BuildChannel.current.copySettingsOnce()

let application = NSApplication.shared
application.setActivationPolicy(.regular)

application.mainMenu = MainMenu.build(commands: PaneCommands.shared)

let delegate = AppDelegate(options: parseOptions())
application.delegate = delegate
application.run()
