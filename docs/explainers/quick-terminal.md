# Quick terminal

**What:** a key you choose (`quick-terminal-hotkey = ctrl+grave`) drops a
terminal from the top of the screen, from any app. Press it again, or click
away, and it slides back up and focus returns to where you were. Its shells
keep running while it is hidden. Shell → Quick Terminal does the same
without a hotkey.

**The hotkey.** Carbon's `RegisterEventHotKey`, which is still how this is
done on macOS. It needs no Accessibility permission, unlike a global
`NSEvent` monitor, and it *takes* the key rather than watching it, so the
app that was frontmost never sees it. Keys are registered by key code, so
`grave` means the key left of 1 on any layout. A bare letter is refused --
it would be taken from every app -- and a key another app holds is
reported in the settings window and on stderr. The settings window records
the key as it is pressed (`ShortcutField`), and the app lets go of the one
in force meanwhile: a registered key never reaches a window, this app's
included.

```
hotkey ─▶ Carbon event ─▶ GlobalHotKey.actions[id] ─▶ toggleQuickTerminal
                                                        │
          first time: TerminalWindow(kind: .quick) ◀────┘
          show: slide from above the screen's top, activate, take focus
          hide: slide up, order out, reactivate the app that had focus
```

**The window** is a borderless `NSPanel` at floating level, on every Space
and over full-screen apps. It can become key though it has no title bar. It
is a `TerminalWindow` like any other, so it has tabs, splits, themes,
attention and the palette. It is kept apart from the window list: closing
it never quits the app, and the session does not save it.

**Where:** `GlobalHotKey.swift` (`HotKey` parsing and registration),
`QuickTerminal.swift` (placement, sliding, autohide), `AppDelegate`'s Quick
terminal section.

**Gotchas**
- It hides when it loses focus, but not for its own sheets: asking whether
  to close a running program would otherwise hide the question.
- Showing it again mid-slide must not order it out when the slide ends.
- No hotkey by default: a global key is taken from every other app, which
  is the user's call.
