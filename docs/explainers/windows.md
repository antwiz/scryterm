# Windows

**What:** Cmd-N opens another window; Option-Cmd-W closes one. Each window has
its own tabs and panes.

**The idea.** The app delegate keeps a list of `TerminalWindow`s instead of
one. Everything that used to say "the window" now says which:

- **Menu commands** act on `activeWindow`: the key window, or else the main
  one (the settings window can be key while a terminal is main).
- **Theme and settings changes** go to every window.
- **A new window** is built from the same `PaneFactory` -- current theme,
  current settings -- and cascades from the last one so it does not land on
  top of it.

**Closing.** A window closes itself when its last pane's program exits; the
delegate drops it from the list, and quits when the list is empty. Quitting is
explicit rather than "after the last window closed", because an open settings
window would otherwise keep a terminal running with no terminals.

**The dock badge** counts alerts in every window. Each window used to set it
from its own count, so the last window to change hid the others'.

**Where:** `Sources/ttyterm/AppDelegate.swift` (the list), `PaneCommands.swift`
(routing), `MainMenu.swift` (the Shell menu).

**Gotcha.** The old special case -- "the first shell exiting quits the app" --
was redundant (panes already close themselves) and wrong with more than one
window, so it is gone.
