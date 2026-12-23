# What changed: the changes panel

An agent's account of its work is paragraphs. The work itself is a set of
changed files, and the shape of that set says most of what a reviewer
wants first: how much, where, and whether it is still going. The panel
draws that shape for the focused pane's repository, beside the panes. It
opens by itself while a coding agent runs in the tab, and from the title
bar's button, View › Show Files (⌘B, the tree) or View › Show Changes
(⇧⌘E, the map) any time.

It is one panel with two views of the same files. There used to be a
directory viewer beside it with a tree of its own, which showed every
change's file twice; now the tree view *is* that viewer.

## The tree

The default view is the repository as it is on disk -- the pane's folder
outside one -- as a file tree, so a change shows *where it is*
among the files that did not change (`directory-viewer.md` has how the
tree is read and kept). Each changed file carries its mark and its
counts, a folder the number of changes inside, and a deleted file stays
listed, struck through, until committed. A folder holding a change opens
by itself, unless the user closed it. A click on a changed file opens it
in the editor at its first change, the changed lines tinted. A file
being written lights its row from the left with its colour, as far as the
change reaches through the file. The light is strongest at the left and
thins toward its edge, which is not a line but a pixelated wave running
down the row, shedding pixel sparks that drift off to the right. The name
takes the colour where the row is lit and fades into the plain text where
it ends. Each edit grows the fill from where it was, with a sheen crossing
it, and the light fades over twelve seconds. A closed
folder lights for the files it hides; an open one only tints its name,
since its file is in view below it. The tree scrolls to the file changed
last, unless the user scrolled in the last few seconds. A write by a
known agent lights in that agent's colour (see `directory-viewer.md`).

The fill is the square root of the share of the file the change has
touched, as tile area is of the lines: linear, a three-line fix in a long
file would fill nothing.

The wave and the sparks are functions of the time and nothing else
(`RowWave`, `Spark`): a wave's height at an art row is two sines, and the
sparks alive at a moment are the ones born on a fixed schedule in the
lifetime before it, each placed by a seed from the file's path and its
birth. Nothing is stored or stepped, so a capture of a moment draws the
same frame, and they move only while the glow timer already runs.

## When it opens

While any pane of the tab on screen has an agent (`PaneAttention.agent`,
from its title or its reports), the panel opens, and it closes when the
agent goes -- any pane, not the focused one, or opening a file in a split
would close the panel it came from. An agent's panel takes its room
from the panes; only one opened by hand grows the window, and only that
growth is given back. Closed by hand while the agent runs, it stays closed
until the agent leaves. `changes-panel = manual` turns this off.

## The map

| Part | Reads as |
| --- | --- |
| A bar of added against removed lines | Mostly writing, or mostly deleting |
| A treemap of changed files, grouped by folder | Where the change is, and how big each part of it is |
| Tile colour, green → amber → red | Only grew, rewritten, only shrank |
| A folded corner; hatching | A new file; a deleted one |
| A lit tile and a bar beside its row | Changed in the last twelve seconds: where the agent is now |
| A strip under each file, with ticks | Where in the file the hunks fell: one tick is a surgical fix, a wall is a rewrite |
| Dots after a name | Changed again and again while watched: often a file being fought with |
| A bar chart along the bottom | Bursts of writing over the last fifteen minutes |

The words are the file names and the counts; the rest is shape and colour,
with the detail in a tooltip. A section too short for all of it gives up
the bar chart first and then squeezes the map (`ChangesView.areas`); no
part is ever drawn over another. A click opens the file in the editor, at
its first change, with its changed lines tinted and marked in the gutter:
a change is read in the file it belongs to. A deleted or binary file has
nothing to open, so its diff runs in a new split, typed into its shell
(`git -C <root> diff HEAD -- <file>`) so it is plain what ran.

## Why it reads git and not the agent

Every agent records its edits differently -- Claude Code's transcript, a
Codex rollout, pi's session tree -- and some not at all. The repository is
the one thing they all change. Reading git makes the panel work for any of
them, and for a person, with no hook installed. Saying *which* agent made
a change is the part that needs the agent.

## The moving parts

- `TTYChanges` (Foundation only, tested without a window):
  - `GitChanges.snapshot` runs `git diff -U0 --no-renames HEAD` and
    `git ls-files --others --exclude-standard`. Zero lines of context
    makes the hunk headers the whole story.
  - `DiffParser` counts its way through each hunk by its header, because
    a removed line beginning `-- ` looks like a `---` file header.
  - `ChangeHistory` compares each snapshot with the one before: which
    files changed, when, how often, and how many lines a burst moved. The
    first snapshot is a baseline and counts as settled, as a first-seen
    cell does not glow: opening the panel on a busy branch is not twenty
    files changing at once.
  - `Treemap` is squarified (Bruls, Huizing, van Wijk), so tiles stay near
    square and their areas compare by eye. Area goes as the square root
    of the lines changed: linear, a big new file leaves a three-line fix
    a hairline.
  - `RepositoryWatcher` is one FSEvents stream for the tree. Inside
    `.git` only the index, `HEAD` and refs count; objects and lock files
    are git working, not git done. A linked worktree keeps those outside
    its own folder, so that git folder is watched as well (`GitFolders`),
    and another worktree's `HEAD` and index in it are passed over.
- `ChangesController` (TTYApp) follows the focused pane's directory to its
  repository on the one-second beat, keeps a history per repository, and
  runs git off the main thread, one run at a time, at most every 0.75s.
  Nothing runs while the panel is closed.
- `ChangesView` draws it all with CoreGraphics in the theme's colours:
  palette slots 10, 9 and 11, and the focus colour lifted toward the text
  for "just now". A timer runs only while something is fading.

## What bit us

- **FSEvents reports real paths, and Foundation's standardizing turns
  `/private/tmp` into `/tmp`.** A root spelled the Foundation way matched
  no event, so the panel showed the first snapshot and never another. The
  watcher resolves its root with `realpath(3)`.
- **The repository is untrusted.** It is whatever folder a pane is in,
  including one just cloned, and its config can name programs for git to
  run. `core.fsmonitor`, hooks, an external diff, textconv and the signature
  check of `log.showSignature` are turned off on the command line, which
  outranks the repository; `--no-optional-locks`
  keeps the refresh from taking the index lock an agent's own `git add`
  would trip over. A clean filter named in `.gitattributes` still runs, as
  it does for the `git status` in nearly every prompt.
- **Reading a partial clone can connect.** Git fetches an object it left
  behind when something reads it, through the command the repository gives
  as `core.sshCommand`. Reading never fetches (`GIT_NO_LAZY_FETCH`, and no
  protocol allowed, for a git too old to know that), so a change that needs
  a missing object may not show. Only making a job's worktree may fetch, in
  a folder the user chose.
- **The user's own config changes how a diff is written.** With
  `diff.noprefix` or `diff.mnemonicPrefix` set, paths came out wrong. Every
  setting the parser counts on is pinned (`GitChanges.overrides`).
- **`"\r\n"` is one `Character` in Swift**, so splitting git's output at
  `"\n"` does not cut there: a file with Windows line endings ran into the
  ones after it, and hid them. `gitLines` cuts at the byte.
- **`/usr/bin/git` is a shim** that offers to install the developer tools
  when they are missing. The panel looks for a real git and says so when
  there is none, rather than raise a dialog nobody asked for.
- A file name with a control character is never typed into a shell for the
  diff: a newline in it would run whatever followed.
