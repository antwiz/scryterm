# Tabs

**What:** Cmd-T opens a tab, Cmd-Shift-W closes one, Cmd-Shift-[ and ] move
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

**Out of the experiment.** Tabs began behind `--experimental tabs`. They are
on for everyone now; the experiment switch, its flag and its settings pane are
gone. `experimental = tabs` left in a config file is reported as a line that
can go rather than as an unknown setting (`SettingsSchema.retired`).

**Where:** `TabbedPaneHost.swift`, `TabBarView.swift`, `TabDetails.swift`;
the Tabs menu in `spritty/MainMenu.swift`.

**Gotchas**
- Detach a tab's `onEmpty` before tearing it down, or it closes twice.
- Close a tab by its id, not its index, after asking: others can close
  while the question is open.
- A theme with `showWithSingleTab` off hides the bar until there is a
  second tab.
