# Where a pane is: the directory bar and the title bar's folder

Two settings show the current directory, so where a pane is can be read
without asking its shell. The bar is on by default, above each pane; the
title bar's folder is off:

```
directory-bar = top          # the default; or bottom, or off
window-directory = true
```

- **`directory-bar`** puts a strip along every pane: a folder glyph, the
  path as folders (`~ › Projects › scry`), and the git branch on the
  right. Clicking a folder opens a Finder window there; right-clicking
  offers *Open in Finder* and *Copy Path*. Dragging the bar moves the pane
  ([moving-panes.md](moving-panes.md)). At its right end, two buttons
  split the pane to the right or down.
- **`window-directory`** sets the window's `representedURL` to the focused
  pane's folder, which is what macOS gives a document window: a proxy icon
  in the title bar to drag into another app, and Command-click on the title
  for the folder's parents. The path goes under the title too, unless an
  alert has something to say there or the title already is the path.

Both are in Settings › Terminal under *Where a Pane Is*. They began as
experiments, off by default; the bar became the default once it had been
lived with, and the title bar's folder stays a choice because it changes
what the title bar says.

## How it works

The directory is `TerminalView.currentDirectory`: while an agent runs, its
own process's folder; else what the shell last reported with OSC 7, else
the foreground process's directory from the kernel. The branch, and the
worktree's name outlined beside it when the pane is in one, come from
`Checkouts`, which reads git's files and keeps the answer for two seconds.
The squares before them are the other agents in the same checkout, on
amber once two have changed the same file ([worktrees.md](worktrees.md)). Neither tells anyone when it changes, so both are
polled on the title timer's one-second beat (`TabbedPaneHost`), for the
active tab only, and a bar that would show the same thing does not redraw.

`PaneContainerView` carves each bar out of its pane's frame in
`layoutPanes`: the grid gives up 24 points, a row or so, rather than having
a row covered, and the program is told about the smaller size like any
resize. A pane shorter than three bars keeps all of its room. Focus and
attention rings and the pane's sprite follow the terminal's frame, so they
sit below the bar.

The bar is drawn from the pane's own theme -- its background lifted 7%
toward its text, its text colour, the tab font, the focus colour for the
folder glyph -- so it matches whatever the pane looks like, including a
theme rule's red. An unfocused pane's bar is dimmed, as the pane is.

## Things to know

- **A split button splits the pane it is on**, not the one with focus: it
  gives its pane focus first, then splits as ⌘D does. They are views in a
  bar that is otherwise drawn (`SplitButton`), for a tooltip each and a name
  and a press for VoiceOver. A bar under 140 points wide leaves them out,
  since the path needs the room, and with `directory-bar = off` there are
  none.
- **In a narrow pane the branch goes and the folder stays**, since the end
  of the path is what tells two panes apart, and the branch is on the tab's
  card too. The folder's room is set aside first; other agents' squares, a
  worktree, the dev server, the branch and its build then take what is left,
  in that order. Never draw text into a width of zero: to AppKit that is no
  limit, and it runs over its neighbour.
- **The window hears of every split from `PaneContainerView.onSplit`**,
  whoever asked: a menu, a button, `scry-ctl`. It stops snapping to whole
  cells once there are two panes.
- **Folder names are program text.** OSC 7 lets whatever runs in the pane
  say where it is, so each name goes through `Untrusted.text` before it is
  drawn: a direction override would make `gnp.exe` read as `exe.png`.
- **A click opens a Finder window; it never types `cd`.** Typing into the
  pane would land in whatever program is running. And it is
  `selectFile(_:inFileViewerRootedAtPath:)`, not `open`: a folder that is a
  bundle opens as an app.
- **The front of a path folds first.** `DirectoryPath.folded` drops leading
  folders into `…` until the rest fits; the last one always stays, since the
  end of a path is what tells two panes apart.
- **Capture composites the bars** (`visibleDirectoryBars`), like dividers
  and sprites: they are AppKit views the renderer never sees.

Code: `Sources/TTYApp/DirectoryBar.swift`, the layout in
`PaneContainerView.layoutPanes`, the title bar in
`TerminalWindow.updateDirectory`. Tests: `DirectoryBarTests.swift`.
