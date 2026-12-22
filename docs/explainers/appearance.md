# Day and night in one theme

**What:** a theme file can hold two pages, and the window shows the one that
matches macOS, changing as it changes. `light-dark(#fff, #000)` gives a
colour for each; `@media (prefers-color-scheme: light) { … }` holds the
rules that apply in one. How to write them is in
[themes.md](../themes.md#day-and-night).

**Settled in the cascade.** The appearance is an input to `Cascade`, like
the sheets. Building one drops the rules of the other half and replaces each
`light-dark()` with its side, at the moment `var()` is substituted. What
comes out is an ordinary theme with one page, so the resolver, the renderer
and the chrome know nothing of it, and a theme with one page pays nothing.

```
macOS ───────────┐
appearance = … ──┼─▶ Effective.appearance ─▶ Cascade ─▶ ResolvedTheme
--appearance ────┘
```

**Following macOS.** `AppDelegate` observes the application's
`effectiveAppearance` and runs `apply`, the path a saved setting takes. The
theme is loaded again only if it `adapts`, that is, uses either feature.

**A rule's theme matches the window, not macOS.** It is loaded for the page
the window shows (`ResolvedTheme.page`, light or dark by its background). A
dark theme with no day stays dark on a light Mac, and `red-alert` beside it
must be dark too, or the pane on production would be the one pale pane.

**A name can say which half.** `cozy-night` is not a file: with no theme of
that name, `ThemeCatalog.choice` takes `cozy`, if it has both halves, and
keeps to its night. That is more particular than the `appearance` setting
and wins over it, and choosing an appearance in Settings writes the plain
name back. The halves were once files of those names, so older configs still
work.

**Programs hear of it.** Those that asked to be told (mode 2031) learn of
the change from the new background, as with any theme change.

**Where:** `StyleSheet/Parser.swift` (`parseMedia`, `light-dark`),
`StyleSheet/Cascade.swift` (`appearance`, `adapts`, `counterpart`),
`ThemeCatalog.choice`, `scry/Effective.swift` (what wins),
`AppDelegate.apply`.

**Gotchas**
- `Cascade`, `ThemeLoading` and `ThemeWatcher` default to dark. A loading
  path for the window that leaves the argument out shows the night page by
  day, and nothing warns.
- Validation runs on both halves (`counterpart`), and reports what they
  share once. A variable defined for one half only is fine on that side of
  a `light-dark()`.
- A watcher reports the half it was started for, so a switch replaces it. A
  report already on its way when macOS switched is dropped, or it would put
  the other half back.
- `ttyshot` draws the dark half unless told otherwise, never the system's: a
  reference image must not change with the evening.
