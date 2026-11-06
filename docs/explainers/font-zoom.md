# Font zoom

**What:** Cmd-plus, Cmd-minus and Cmd-0 change the font size of every window,
for this session.

**The idea.** A zoom is a number of steps, not a size. `FontZoom.applied(to:)`
adds those steps to whatever size the theme and settings chose. Kept as steps,
a zoom survives reloading or switching the theme: two steps up on a 13pt
theme is 15pt, and on a 20pt theme 22pt.

The app keeps the theme as last loaded (`loadedTheme`) and applies the zoom on
top whenever it hands a theme out, so zooming never re-reads the file. Panes
reflow to the new cell size; the window keeps its size.

**Limits.** 6pt to 72pt, in whole points. A press past either end changes
nothing and is not counted -- otherwise five presses past the floor would take
five presses back.

**Where:** `TTYApp/FontZoom.swift` (tested), `AppDelegate`'s Font size section,
the View menu in `MainMenu.swift`.

**Why not saved.** A size to keep belongs in `font-size` in the config, where
the settings window edits it. This is for squinting at something now.
