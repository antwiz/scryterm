# What a tab is doing: the activity card

**What:** rest the pointer on a tab, or press ⌘I (View › Show Tab
Activity), and a card opens beside the tab: a miniature of its panes, each
tile coloured by its state, and a row per pane saying who is at work there,
where it stands and for how long. Asked for as "a way to visualize what a
particular tab is currently doing -- a user should be able to retrieve this
easily".

```
┌ ttyerminal ────────── Waiting on you ┐
│ ┌──────────┐┌──────────┐             │   tiles: the tab's splits, at their
│ │1 Claude  ││2 Shell   │             │   proportions; fill and edge in the
│ │ (amber)  │├──────────┤             │   state's colour, a bar for progress,
│ │▔▔▔▔      ││3 Shell   │             │   a brighter edge on the focused pane
│ └──────────┘└──────────┘             │
│ ● 1 Claude  waiting on you · 3s      │   dot or ring: the state mark
│     ~/Projects/ttyerminal · main     │   folder and branch
│     needs permission: Allow edit…    │   why it wants you, only when it does
│ ○ 2 Shell  idle                      │
└──────────────────────────────────────┘
```

**The idea.** Words stay out of the chrome at rest, so a theme's bar is
the theme's alone; they come in on hover, on a click or in the command
palette, when someone has asked. The card is that place for a tab: the
bar keeps its single mark, and the sentence behind it is one rest of the
pointer away. Its colours are the status strip's
(`PaneStatusView.Colours`), so a tile reads like the strip on that pane
and the dot on that tab.

**Where the words come from.** `TabActivity.describe` reads what the app
already knows, most telling first: an agent and its turn (Claude, working,
timed from the turn rather than the session), a program blocked on you,
the running command from OSC 133 and how long it has run, else the tty's
foreground program, else how the last command ended, else an idle shell.
The reason line is `PaneAttention.summary`. Nothing runs a program: the
branch is read from `.git/HEAD` like the bar's. Everything shown is
program text and goes through `Untrusted.text`.

**Two ways in.**
- *Hover:* a tab under a resting pointer opens its card after half a
  second, so crossing the bar opens nothing; once open, it follows the
  pointer from tab to tab at once. It stays while the pointer travels onto
  it and closes 0.3s after the pointer leaves both.
- *⌘I:* pins the card to the tab in front, so ⌘⇧] steps through tabs
  reading each. ⌘I again or Escape closes it. A hovered tab wins over the
  pinned one while the pointer is on it. The command is in the palette,
  being in the menu.

A click on a tile or a row brings that pane forward, switching tabs if it
has to, and closes the card.

**Cost.** Nothing while closed: `refreshActivity` returns at once. While
open it is rebuilt on the bar's one-second beat (elapsed times move), on
attention changes, and when the tab's panes are laid out or refocused.
It is an AppKit view, never a renderer pass, so the frame loop does not
hear of it; a capture composites it with the other overlays.

**Where:** `TabActivity.swift` (the value and `describe`),
`TabActivityView.swift` (drawing, hit-testing), `TabbedPaneHost+Activity.swift`
(hover, pinning, placement); the menu item in `scry/MainMenu.swift`.
`scry --capture out.png --capture-activity` shows it.

**Gotchas**
- The card covers output while open, as the palette does. That is why it
  opens only on request and closes on its own.
- Escape is taken only while a pinned card is showing; at any other time
  it is the program's.
- `TabBarView.frame(ofTab:)` lays the tabs out afresh: the frames the bar
  drew with lag a resize until its next draw.
