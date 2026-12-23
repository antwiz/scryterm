# Tabs

**What:** Cmd-T or the bar's plus opens a tab, Cmd-Shift-W closes one, Cmd-Shift-[ and ] move
between them, Cmd-1 to Cmd-9 jump. Each tab is its own tree of split panes.

**The idea.** A window's content is a `TabbedPaneHost`: a drawn bar and one
`PaneContainerView` per tab. Switching tabs hides one container and shows
another; it never rebuilds anything. A hidden tab keeps its splits,
scrollback and running programs exactly as they were, and its attention
still reaches the bar, the window's sprite and the dock.

```
TerminalWindow
  └─ TabbedPaneHost ── TabBarView (drawn, themed)
        ├─ PaneContainerView   tab 1: SplitTree of panes   (visible)
        └─ PaneContainerView   tab 2                       (hidden, alive)
```

**The bar is drawn**, not built from buttons, so a theme decides where it
sits, how thick it is, its corners and its indicator, and a pixel-art theme
can draw it in art pixels. Titles are polled once a second from each tab's
focused terminal rather than pushed, because a title is an OSC the terminal
absorbs on every prompt.

**The plus is where the next tab will go**: a line under the last tab of a
sidebar, with the jobs below it, or the trailing end of a bar across, whose
tabs share the width that is left. Drawn like the rest of the bar
(`layoutNewTab`, `drawNewTab`), it runs the window's `newTab`, as the menu
does. A sidebar too full to fit it above the foot goes without, rather than
lay it over a tab.

**Out of the experiment.** Tabs began behind `--experimental tabs`. They are
on for everyone now; the experiment switch, its flag and its settings pane are
gone. `experimental = tabs` left in a config file is reported as a line that
can go rather than as an unknown setting (`SettingsSchema.retired`).

**Where:** `TabbedPaneHost.swift`, `TabBarView.swift`, `TabDetails.swift`;
the Tabs menu in `scry/MainMenu.swift`.

**Gotchas**
- Closing a tab that is not in front must not `select` another. Shells exit
  and jobs tidy their old tabs while the user types, and the next keystrokes
  would go to a different shell. Only the index moves.
- Detach a tab's `onEmpty` before tearing it down, or it closes twice.
- Closing a tab in the background only moves the active index. It does not
  go through `select`, which would also take the keyboard.
- Close a tab by its id, not its index, after asking: others can close
  while the question is open.
- A theme with `showWithSingleTab` off hides the bar until there is a
  second tab.
