# Session restore

**What:** quit with windows open, and the next launch puts them back: each
window's frame, its tabs, each tab's splits and focus, each pane in its
directory with its scrollback above a fresh shell. A dim line marks where
the old session ends. Close every window instead, and the next launch starts
fresh.

**The idea.** A session is a plain value, `SessionArchive`: windows of tabs
of `SplitTree<Pane>`, where a pane is a directory and the name of a history
file. On quit the live windows become an archive; at launch an archive
becomes windows. The tree type is the one panes already use, given `map` and
`Codable`, so a saved layout and a live one cannot disagree about shape.

```
quit:   windows ─▶ SessionArchive ─▶ session/session.json + 0.vt 1.vt …
launch: session.json ─▶ SplitTree<Pane>.map(start a pane) ─▶ windows
```

**Scrollback** comes from libghostty-vt's formatter, which writes a screen
as VT sequences: the text with its colours, soft-wrapped lines whole so they
wrap again at the new width. A restored pane's terminal is given those bytes
before its program starts (`TerminalSession(history:)`), and before any
handler is installed, so nothing in them is answered to the new shell or
raised as an event. The formatter reads only the active screen; under vim,
the terminal is copied through a snapshot, the copy is sent back to the
primary screen, and that is read -- the shell's history, not the editor.

**Directories** are what the pane reports (OSC 7), else the foreground
process's working directory. One that has gone since is skipped: a spawn
into a missing directory fails outright. New splits, tabs and windows use
the same answer, so they open where the focused pane is.

**On disk.** `~/Library/Application Support/ttyerminal/session`, 0700, files
0600: scrollback holds whatever was on screen. Written to a staging folder
and swapped in, so a crash mid-save keeps the last good session. Each pane
keeps at most 4 MiB of history, cut at a line break.

**Who keeps one.** Only the app. A bare executable is a checkout's build or
a test; one launched with a command or arranged by flags is not the user's
session. A capture restores but never saves.

**Settings:** `restore-session = false` turns it off; `restore-scrollback =
false` keeps layout and directories but writes no history.

**Where:** `TTYApp/SessionArchive.swift` (the value and the store),
`Terminal+History.swift`, `PaneContainerView(tree:focusing:)`,
`TabbedPaneHost.addTab`, `AppDelegate`'s Sessions section.

**Gotchas**
- Saved on a normal quit only. A crash or a force quit leaves the session
  from the last quit.
- History names come from a file the user can edit, so only bare file names
  are read.
- The snapshot format is unversioned upstream; it is used only in memory,
  never stored, so a pin bump cannot strand a saved session.
