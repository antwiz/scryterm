# Command palette

**What:** ⇧⌘P opens a field over the window. Type a few letters of any
command -- `spr` for Split Right, `cozy` for the Cozy Corner theme -- and
Return runs the top match. Arrows move, Escape or a click elsewhere closes.

**Where the commands come from.** The menu bar. Every item in every menu is
a command with a title, an action and a shortcut already, so the palette
walks `NSApp.mainMenu` instead of keeping a second list that would drift.
Before listing, each menu is `update()`d: AppKit asks the responder chain
whether each item can run, the same question that greys out a menu item, so
Find Next with no search open is not offered. Themes are added from the
theme catalog, and choosing one goes through the settings, so the config
file says what is on screen.

**Matching.** The typed letters must appear in the title in order, not
together. Among titles that match, a letter that starts a word scores more
than one inside a word, a run of letters more than scattered ones, and an
earlier, shorter match more than a later one. Greedy from the left: a
palette of a hundred short titles does not need an optimal alignment.

```
"sr" in "Split Right"   S·····R····   two word starts       → high
"sr" in "Smaller"       S·····r       one word start, a gap → lower
```

**Running.** The palette closes, focus goes back to the pane, and the
command runs on the next turn of the run loop. A menu action with no target
travels the responder chain from the first responder; run it while the
palette's field has focus and Copy copies from the field.

**Where:** `TTYApp/CommandPalette.swift` (matcher, view),
`TabbedPaneHost.togglePalette`, `ttyterm/PaletteCatalog.swift` (the list).

**Gotchas**
- The palette is an AppKit overlay over the panes, so `--capture` adds it
  to the frame itself; `--capture-palette <text>` shows it with text typed.
- A label's intrinsic width rounds down, which clips its last glyph.
