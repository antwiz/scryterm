# The panel's tree: the files on disk

A shell says where it is in one word of a prompt, and `ls` says what is
there in a wall of names that scrolls away. The changes panel's tree view
keeps both on screen: the focused pane's repository -- or its folder,
outside one -- as a file tree beside the panes, with the pane's folder
opened and following the shell as it moves. View › Show Files (⌘B) or the
button at the right of the title bar opens it. It began as a directory
viewer of its own, beside the changes panel; the two showed the same
files twice, so the viewer became the panel's tree, and git's changes are
laid over it (`changes-panel.md`).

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
- `DirectoryController` (TTYApp) follows the focused pane on the
  one-second beat -- the repository as root, the pane's folder revealed
  in it -- reads folders on a queue and re-reads only the open ones
  FSEvents names. A change reveals the folders above it
  (`DirectoryTree.reveal`) except one the user closed, and re-reads any
  folder whose listing lacks the next step to it: a file an agent just
  created, in a folder it just created, is in git's snapshot before
  FSEvents has said a word. It keeps the last few trees by root, so going
  back to a folder finds what was open in it. Nothing is watched while
  the panel is closed, and opening it re-reads what is shown.
- `DirectoryView` draws it with CoreGraphics in the theme's colours, as
  a subview of `ChangesView`, which draws the header, the map and the
  activity chart around it; `TerminalWindow` owns the title-bar button, a
  `NSTitlebarAccessoryViewController` on the trailing side.

## What bit us

- **FSEvents reports real paths.** A tree keyed by `/tmp/x` never matched
  an event for `/private/tmp/x`, so every folder is keyed by its
  `realpath`.
- **Folder events end in a slash.** Listings are keyed without one.
- **A new file is often newer than its folder's listing.** The tree
  scrolls to the file changed last, and that file is usually in a folder
  the reveal is still reading. Marking the change followed when the row
  was not there yet left the view wherever an earlier change put it --
  in a short Files section, three rows of untouched names. A change is
  followed once its row exists, unless it is under a folder the user
  closed, where the folder lights up instead.
- **The view is anchored to an entry, not a row number.** Listings arrive
  whenever they do, and a folder listed above the top row pushed every
  name down while the view stayed at the same number.

## Where the agents are

While a coding agent works, the tree shows where, so the tab does not
have to. Each agent has a colour of its own (`AgentRoster`): a swatch
of it sits on its tab beside the state mark, and that is the whole link
between a tab and the tree.

- A file being written lights its row with the changes panel's light --
  the fill out to the square root of the share changed, the pixel wave,
  the sparks, fading over twelve seconds (`RowLight`) -- in the colour
  of the agent that wrote it. A closed folder lights for what it hides.
- While the agent is mid-turn its mark (Claude's ✳, Codex's `>_`) sits
  at the right of the row it wrote last and glides to the next, and a
  line in its colour runs down the indent guides to that row, tinting
  the folders on the way. It stops at a closed folder, which stands in
  for the file. The panel's header names the path while the write glows. At rest, none of it shows.

The changes come from the panel's own git snapshots. Git never says who
made a change, so a snapshot's files go to the one agent working in the
repository at the time, in any window (`AgentTrails.author`); with two
at once, or none, they light in the accent instead of a guessed colour.
An agent's hooks say exactly which files it wrote (`scry-ctl wrote`), and
that is what tells two agents in one checkout apart. A file both changed
carries the waiting dot and a square for each until it is committed
([worktrees.md](worktrees.md)).
