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

**The status symbols can be the user's.** `status-symbols` picks a set
(`StatusSymbols`: shapes, signs, faces, weather) that goes over the
theme's marks in `ThemeIcons`, so the tabs, the rows under them and the
activity card all draw the same one. `status-symbol-waiting` and its three
siblings take one status's symbol from another set; `StatusSymbolChoice`
is the five keys as one value, and four statuses picked from one set are
that set. `SymbolTable` is the chooser, in onboarding and in Settings.
`AppDelegate.shown` puts it on every
theme the windows get, as it takes the sprites off. A set changes shapes
only; the colour is still the state's.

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

## Where the bar goes

A theme places its bar (`tabbar { position }`), and `tab-bar-position`
moves it: `left`, `top` or `bottom`. It is not a theme override, because
a position changes what the theme's other numbers mean: a 220-point
sidebar would become a 220-point band across the window. So
`TabBarStyle.placed(at:)` turns the whole style at once. A bar that changes
direction takes a size for its new one, and a bar the user puts across
shows each tab as one line, its marks and its name centred together.
Left at the tab's edge, with the name in the middle, the marks read as
the previous tab's.

`TabbedPaneHost.tabStyle` is the result, and everything that lays out the
bar reads it.
