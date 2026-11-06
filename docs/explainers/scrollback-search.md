# Scrollback search

**What:** Cmd-F opens a find bar on the focused pane. Matches light up on
screen, Return / Cmd-G moves to the next (older) one, Shift-Return / Shift-Cmd-G
back, Escape closes.

**The idea.** libghostty-vt already searches: a `GhosttySearch` covers the
screen, the scrollback and both screens, and keeps its results right through
scrolling, reflow and resets. It only learns that the terminal changed when it
is *fed*, so the work is:

```
type in the bar ─▶ needle ─▶ every frame, under the terminal lock:
                               feed + a few ticks   (a long scrollback takes several frames)
                               viewport matches ─▶ { row: [columns] } ─▶ renderer
                               count ─▶ "3 of 12"
```

Feeding happens in the frame's one visit to the terminal (`readTerminal`), so
matches always agree with the output that frame shows. While the search has
not caught up it asks for another frame; once it has, the loop goes back to
sleep.

Matches come back as selections. `TerminalSearch.visibleHighlights` turns each
into viewport rows and columns: a match that wraps becomes one range per row,
and one partly off screen is clipped to it.

**Colours.** A theme sets them with `search { background; color }` and
`search:selected { … }`. In the renderer a match is coloured after inverse and
before the selection, so selecting a match shows the selection.

**Where:** `TTYVT/TerminalSearch.swift`, `TerminalView+Search.swift`,
`FindBar.swift`; the colouring in `TerminalRenderer`'s cell loop.

**Gotchas**
- Matching is exact except for ASCII letters, which ignore case.
- Freeing a search touches the terminal, so closing Find takes the lock, and
  so does a pane going away with Find open (`TerminalView`'s `deinit`).
- The find bar sits below the pane's top padding, where a theme's corner
  sprite lives; it is drawn over the pane and would cover the bar.
- The bar's count is updated after the lock is released, not inside it.
- A role's glow adds light; on a highlight it washes dark text out, so a
  highlighted cell does not glow.
