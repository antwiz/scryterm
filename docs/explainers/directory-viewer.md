# The pane's folder: the directory viewer

A shell says where it is in one word of a prompt, and `ls` says what is
there in a wall of names that scrolls away. The directory viewer keeps
both on screen: the focused pane's folder as a file tree beside the panes,
following the shell as it moves. View › Show Files (⌘B) or the button at
the right of the title bar opens and closes it.

## What it shows

The folder's entries, folders first, then names in the Finder's order
("file2" before "file10"). Hidden entries are faint and come after the
rest of their kind, so `.build` and `.github` do not push `Sources` down.
`.git` and `.DS_Store` are left out; git's folder is the changes panel's
business. A link to a folder opens like a folder; an app or bundle is a
file, as the Finder shows it. Past 2,000 entries a folder says how many
more it has rather than listing a build directory nobody scrolls.

The marks are the changes panel's tree's: a chevron for a folder, turned
down when open, and a faint dot for a file.

## Doing things with it

- A click opens or closes a folder; a double click opens a file in its
  app. A file that app would run -- a script, an executable, an app -- is
  shown in the Finder instead, by the same rule as a link (`Links.opening`).
- The context menu shows the entry in the Finder, copies its path, or
  types it into the focused pane, quoted and followed by a space, with no
  return, as a file dropped on Terminal does. A path with a control
  character is never typed.
- A row dragged out is its file, for the Finder or any app that takes one.

It moves, renames and deletes nothing: Scry is not a file manager.

## The moving parts

- `TTYChanges` (Foundation only):
  - `DirectoryListing.read` lists one folder with the resource values
    prefetched, sorted and capped.
  - `DirectoryTree` is a root, the listings read so far and the set of
    open folders; `rows` flattens it for drawing, and `visibleFolders` is
    what a change on disk could affect. A folder stays open while its
    parent is closed, so opening the parent finds it as it was.
  - `DirectoryWatcher` is one FSEvents stream at folder granularity,
    reporting which folders' names changed, or that everything must be
    re-read when events were dropped.
- `DirectoryController` (TTYApp) follows the focused pane's directory on
  the one-second beat, reads folders on a queue and re-reads only the
  open ones FSEvents names. It keeps the last few trees by root, so going
  back to a folder finds what was open in it. Nothing is watched while
  the panel is closed, and opening it re-reads what is shown.
- `DirectoryView` draws it with CoreGraphics in the theme's colours.
- `TabbedPaneHost` lays it out at the right of the content, inside the
  changes panel when both are open; `TerminalWindow` grows the window for
  it as for the changes panel, and owns the title-bar button, a
  `NSTitlebarAccessoryViewController` on the trailing side.

## What bit us

- **FSEvents reports real paths.** A tree keyed by `/tmp/x` never matched
  an event for `/private/tmp/x`, so every folder is keyed by its
  `realpath`.
- **Folder events end in a slash.** Listings are keyed without one.
