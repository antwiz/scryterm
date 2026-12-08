# History

**What:** a section of the side panel (and the dashboard) that draws the
repository's commits in the panel's pixel art.

- **The skyline** across the top: a column of bricks per commit, oldest at
  the left, as tall as the commit was big, by doublings, so a three-line
  fix stays visible beside a thousand-line one. A commit a coding agent
  co-wrote stands in the accent. Uncommitted work is a dashed amber column
  at the right end. A click jumps to that commit.
- **The track**: lanes and merges stepped on the pixel lattice, a coin per
  commit, a spark for one an agent co-wrote (a `Co-authored-by` trailer
  naming a known agent), a ring for a merge. The checked-out branch is a
  filled flag, other branches outlined, tags notched. Bricks give each
  commit's size, green for what it added and red for what it removed.
- **A selected commit** opens on a mosaic of its files, a pixel treemap
  whose tiles are sized by change and coloured by what happened to the
  file, then its first ten files, with "Show all" for the rest.

**Opening a file from a commit** opens it in the editor with the lines
that commit wrote picked out in the accent, in the file *as it is now*:
they come from `git blame --incremental` on the working file, so later
edits around them do not shift the marks. The header names the commit;
its × goes back to the uncommitted changes. A file the commit deleted, or
one gone since, has nothing to open, and its change is shown in a split.

**When git runs.** Only while the section is open: once on opening, and
again when HEAD or the branch moves (`GitRepository.read`, files only).
The Changes snapshot tells History the repository changed, and supplies
the uncommitted counts, so nothing reads the tree twice. Every run goes
through `GitChanges.run`; a hash is the only thing from a commit that
reaches a command line (`GitChanges.isCommitHash`). Subjects, names,
branches and paths are program text and go through `Untrusted.text`.

**Where:** `TTYChanges/CommitLog.swift` (log parsing, lanes, blame),
`GitChanges` (`log`, `files(ofCommit:)`, `lines(introducedBy:)`),
`TTYApp/HistoryView.swift`, `EditorView.pick`.

**Gotchas**
- The first parent stays in its commit's lane even when another line
  already heads for it: both lines meet at the parent, which is where the
  history really joins. Joining early sent a branch's base into the
  branch's lane.
- A commit's log fields are split by ASCII separators, which git strips
  from subjects and names, so no subject can break the parse.
