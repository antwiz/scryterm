# What changed: the changes panel

An agent's account of its work is paragraphs. The work itself is a set of
changed files, and the shape of that set says most of what a reviewer
wants first: how much, where, and whether it is still going. The panel
(View › Show Changes, ⇧⌘E) draws that shape for the focused pane's
repository, beside the panes.

## What it shows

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
with the detail in a tooltip. A click opens the file's diff in a new split,
typed into its shell (`git -C <root> diff HEAD -- <file>`) so it is plain
what ran and the pager is the user's.

## Why it reads git and not the agent

Every agent records its edits differently -- Claude Code's transcript, a
Codex rollout, pi's session tree -- and some not at all. The repository is
the one thing they all change. Reading git makes the panel work for any of
them, and for a person, with no hook installed. Saying *which* agent made
a change is the part that needs the agent; the research for that is in
`docs/features.md` under the agent tab pane.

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
    are git working, not git done.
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
  run. `core.fsmonitor`, an external diff and textconv are turned off on
  the command line, which outranks the repository; `--no-optional-locks`
  keeps the refresh from taking the index lock an agent's own `git add`
  would trip over. A clean filter named in `.gitattributes` still runs, as
  it does for the `git status` in nearly every prompt.
- **`/usr/bin/git` is a shim** that offers to install the developer tools
  when they are missing. The panel looks for a real git and says so when
  there is none, rather than raise a dialog nobody asked for.
- A file name with a control character is never typed into a shell for the
  diff: a newline in it would run whatever followed.
