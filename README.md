# Scry

**A macOS terminal with a personality.** Every theme restyles the whole
window -- frame, tab bar, dividers, paper, fonts -- and a small cast of
pixel-art sprites lives in it, acting out what your terminal is doing: a
kitten that chases its yarn beneath whichever pane is busy, a dragon whelp
that breathes fire when something waits on you, an owl that droops when a
command fails.

![Scry's fantasy theme: a parchment page with a margin ledger of tabs](docs/images/fantasy.jpg)

| | |
| --- | --- |
| ![Cozy](docs/images/cozy.jpg) | ![Cyberpunk](docs/images/cyberpunk.png) |
| ![Fantasy mimic, at night](docs/images/fantasy-mimic-night.jpg) | ![Cozy, at night](docs/images/cozy-night.jpg) |

It is built on **libghostty-vt**, the terminal emulator extracted from
[Ghostty](https://ghostty.org), and draws every frame with **its own Metal
renderer**. A shader that post-processes a finished frame can bend the
picture but never knows which cell is which; owning the renderer is what
makes per-cell glow, particles thrown from the cursor, pixel-art fonts and
theme-drawn chrome possible at all. [docs/stack.md](docs/stack.md) walks
through each layer and what it costs.

## What it does

- **See what an agent changed, without reading it.** While an agent runs,
  a panel beside it shows the repository as a file tree, and each file
  lights up and fills as the agent writes it, so you see which part of the
  code it is in. Each agent has a colour of its own, on its tab and on the
  rows it writes. The panel also has a map of the changed files, sized by
  how much each changed. It reads git, so it works for Claude Code, Codex,
  pi or anyone.
- **What the project is doing, beside the panes.** The side panel (⌘B) stacks
  sections you fold and unfold, each keeping its state in its header:
  - **CI**, detected from the repository (GitHub Actions, GitLab CI and
    any CI that reports to GitHub), with each job a clock of its steps.
    It uses your `gh` or `glab` login and updates the moment you push.
  - **Running**: each pane's servers, drawn as small pixel servers, with
    a link to the dev server `pnpm dev` started (⇧⌘O). Each says whether
    it is local, open to your network, or public through a tunnel.
  - **Containers**: Docker, OrbStack, Colima or Podman, as pixel shipping
    boxes grouped by Compose project, live from the engine's events.

  ⌥⌘B opens all of it as a dashboard tab, and `scry-ctl ci`, `ports` and
  `containers` give an agent the same answers as JSON.
- **Scheduled jobs.** Pick an agent and a model, write a prompt, say when
  (⌥⌘J). Each run opens as a tab you can answer or pick up again later,
  and the Scheduled section shows each job as a pixel alarm clock counting
  down to its next run, with its runs as small terminals that say how
  each went. A job is a text file in `~/.config/scry/jobs`.
- **Themes that restyle everything**, written as stylesheets -- a CSS subset
  for palette, typography, chrome, ornaments, particles and sprites -- that
  reload as you save. Every theme has a day and a night version.
- **Sprites and moods**, set aside for now: each theme brings a cast that
  reacts to commands, failures, bells and agents' turns, drawn only with
  `sprites = true`.
- **Splits, tabs and windows**, a command palette (⇧⌘P), search through the
  scrollback (⌘F), ⌘-click links, and a quick terminal that drops from the
  top of the screen on a global hotkey.
- **Sessions survive a restart**: windows, tabs, splits, directories and
  scrollback come back.
- **Attention for background panes**: a badge, a bounce and a desktop
  notification when a pane needs you, and nothing when it doesn't.
- **Made for coding agents.** Scry follows Claude Code's, Codex's and
  OpenCode's turns, and `scry-ctl` lets an agent open a pane beside
  itself, run a dev server there and read it back
  ([docs/agents.md](docs/agents.md)).
- **Themes chosen by where you are**: a red pane on a production host, a
  different look per project or per program.
- Input methods, dead keys and dictation; zsh integration with no setup;
  pixel-art and bitmap fonts at integer scale.

## Install

Scry runs on **macOS 14 or later, on Apple Silicon**. Download the
latest `Scry-<version>.zip` from the Releases page, unzip it and move
`Scry.app` to Applications.

Or build it yourself -- a pinned Zig toolchain and the pinned ghostty commit
are fetched for you, so nothing needs installing first:

```bash
./scripts/bootstrap.sh
./scripts/bundle-app.sh --install
```

That builds `Scry.app`, with its themes and icon, into `~/Applications`.
Pick a theme with ⌘, or the command palette.

## Configuration

Settings live in `~/.config/scry/config`, as `key = value` lines, and the
settings window (⌘,) edits the same file -- change either and the other
follows. A few to start with:

```ini
shell-integration = false       # leave zsh as it is
confirm-close = false           # close without asking
desktop-notifications = false   # no notifications from background panes
restore-scrollback = false      # reopen windows, but write no scrollback to disk
scrollback-limit-bytes = 200000000  # more history than the default 50 MB, per pane
quick-terminal-hotkey = ctrl+grave  # a terminal from the top of the screen
theme-rule = host prod-* -> red-alert   # a red pane while on production
control = off                   # no scry-ctl (by default, only programs in panes may)
ci = off                        # never ask a forge about the branch's builds
ports = off                     # never read what panes' programs serve
containers = off                # never ask the container engine
```

Every setting is in [Settings](#settings) below, and how each feature works is
in [docs/explainers](docs/explainers/README.md).

## Status

Scry is new: version 0.1, used daily by its author, and still moving.
[CHANGELOG.md](CHANGELOG.md) says what each version brought. Bug reports and
ideas are welcome -- see
[CONTRIBUTING.md](CONTRIBUTING.md).

## Building from source

```bash
./scripts/bootstrap.sh && swift test && swift run scry
```

`bootstrap.sh` downloads a pinned Zig, fetches the pinned ghostty commit, and
builds libghostty-vt. Details and knobs: [docs/building.md](docs/building.md).

`ttyvt-dump` feeds a canned VT stream through a terminal and re-emits the
frame as ANSI, exercising styles, 24-bit and palette colors, wide characters,
combining marks and dirty tracking with no GPU involved.

`ttyrun` does the same for a real program on a real pty, which is the corpus
that matters for renderer work — full-screen redraws, alternate screen, cursor
addressing, repaint-on-SIGWINCH:

```bash
swift run ttyrun -- vim               # or top, htop, less, anything
swift run ttyrun --settle 1.5 --send $'ihello\x1b' -- vim -u NONE
swift run ttyrun --rows 40 --columns 120 -- /bin/sh -c 'tty; tput cols'
```

## Running it

```bash
swift run scry                              # a terminal, in a window
swift run scry --font "SF Mono" --size 14
swift run scry --glow 1.2 -- vim
```

Input goes through libghostty-vt's key encoder rather than a table here. What a
key produces is not fixed: application cursor mode changes what an arrow sends,
the Kitty keyboard protocol changes the encoding of everything including key
release. The encoder reads those modes off the terminal, so the answer stays
right as programs change them — the view re-syncs on every keystroke, because a
program can switch modes between one and the next.

Selection runs through libghostty-vt's gesture state machine, which owns click
counting, word and line boundaries, and drag semantics — a double click selects
a word, a triple click a line. Shift overrides mouse tracking, the long-standing
convention for selecting inside a program that grabbed the mouse. Cmd-C copies;
Cmd-V pastes, wrapped in bracketed-paste markers when the program asked for
them, and text containing a newline is confirmed first because a shell would
*run* it rather than leave it on the command line.

The terminal also answers device queries now — cursor position, device
attributes, feature probes. Programs block waiting on those, so without the
`write_pty` callback anything that probes at startup hangs or falls back to its
dumbest mode.

Scrolling follows the same rule: a program that enabled mouse tracking owns
the wheel, which is how vim scrolls its own buffer rather than the scrollback.
On the alternate screen with no tracking, a wheel becomes arrow keys — the
convention pagers like `less` rely on. Otherwise it moves the viewport through
scrollback.

The frame loop is demand-driven. A terminal is idle almost all the time, and a
pane redrawing at the display's rate while nothing changes is only battery
drain. A frame is drawn when output arrives, when an effect is still animating,
or when something structural changed.

`scry --capture out.png` makes the app photograph itself through the
renderer's own path. That works with no screen-recording permission and
captures the surface rather than whatever is composited over it.

## Settings

**Scry → Settings…** (⌘,) edits `~/.config/scry/config`, a plain
file of `key = value` lines that you can just as well edit by hand:

```
# ~/.config/scry/config
theme = fantasy            # a name from the themes folders, or a path
font-size = 15             # overrides the theme
tab-font-family = Palatino # tab labels, and the lines under them
tab-font-size = 14
tab-detail-font-size = 12
tab-bar-width = 260         # a sidebar's width; dragging its edge sets this
```

The file is the source of truth. The window writes changes back into it,
editing lines in place so your comments and order survive; an edit saved in
an editor applies the moment it lands, and shows in the window. Problems are
reported by line rather than refusing the file. Flags on the command line win
over it (the window marks which), so `scry --theme x.css` still means x.

| Pane | |
| --- | --- |
| Appearance | the theme, from a gallery of everything in `~/.config/scry/themes` and the shipped `themes/`; font and size; tab font, title and detail sizes; minimum contrast and recency glow; pixel-art grid |
| Terminal | what a new pane runs; the size a window opens at; theme hot reload |
| Config File | where it is, Open in Editor, and any problems |

Settings that override the theme are off until ticked: unticked, the theme
decides. `scry --config <file>` uses another file, and **Reload
Configuration** (⇧⌘,) rereads it.

## Rendering

Two instanced passes -- cell backgrounds, then text. What matters is the
vertex payload.

Glyphs come from CoreText: one rasterization per distinct grapheme cluster and
face, packed into a grayscale atlas for text and a colour atlas for emoji, with
the choice made by the font CoreText *substituted*, not the one we asked for. A
terminal grid removes the hardest part of text layout, since glyphs sit at
integral cell origins and need no subpixel horizontal positioning.

Box-drawing and block characters (U+2500-U+254B, U+2580-U+259F) are drawn as
geometry instead of taken from the font. They are meant to tile, and a font's
glyphs are designed for the font's advance rather than our cell, so at most
cell sizes they land a pixel or two off and every table shows seams. Drawing
them makes them exact at any size -- see [BoxDrawing.swift](Sources/TTYRender/BoxDrawing.swift).

The cell vertex is 36 bytes, and the last four are the point: they carry
per-cell effect attributes (role, emphasis, age, depth). An
effect can therefore be a function of *what a cell is* rather than of screen
position, which is not reachable from a post-process shader over a finished
frame. The recency glow demonstrates it end to end -- freshly changed cells
light up and settle, following their content as the screen scrolls, because the
diff is keyed on the render state's stable row ids.

```bash
swift run ttyshot --sample --out /tmp/sample.png          # reference frame
swift run ttyshot --out /tmp/vim.png -- vim -u NONE       # a real program
swift run ttyshot --glow 1.5 --glow-decay 1.2 --out /tmp/glow.png -- /bin/sh
```

## Tabs

| Shortcut | |
| --- | --- |
| `Cmd-T` | new tab |
| `Cmd-Shift-W` | close tab |
| `Cmd-Shift-[` / `Cmd-Shift-]` | previous / next |
| `Cmd-1` … `Cmd-9` | jump to a tab |

Each tab is its own tree of panes, kept alive while hidden, so switching back
finds the splits, scrollback and running programs as they were. Tab labels come
from the terminal's own title (OSC 0/2), which is what a shell's prompt
integration puts the running command or directory into.

The bar is **drawn**, not assembled from controls, because the point is that a
theme decides its shape:

```css
tabbar {
  position: bottom;            /* top | bottom | left | hidden */
  size: 34;                    /* bar thickness */
  tab-size: 40;                /* per-tab height when vertical */
  gap: 6;
  show-single: false;
}
tab        { color: #6c6487; padding: 12; font-size: 11; radius: 6; }
tab:active {
  background: #2a0d1f;
  indicator: glow;             /* none | underline | pill | glow */
  indicator-color: #ff2e88;
}
```

The two examples disagree about what a tab bar *is*, which is the point:
cyberpunk puts a row of glowing magenta pills along the bottom, the
scriptorium a quiet column of labels down the left with a gold inner rule. A
theme that says nothing about tabs still gets a bar that belongs to it,
because the fallbacks come from the terminal palette rather than the system.

A tab can carry more than its title. `lines` picks what it shows, in order,
and the bar grows to fit: a horizontal bar thickens past `size`, a vertical
tab grows past `tab-size`. Each extra line is a `tab-detail`, styled by class:

```css
tab { lines: title directory branch status; line-spacing: 1; }
tab-detail           { color: #6c6487; font-size: 10; }
tab-detail:active    { color: #b9b0d8; }
tab-detail.status    { color: #7df9ff; font-weight: bold; }
```

| Line | Shows |
| --- | --- |
| `title` | the terminal's title (OSC 0/2) |
| `directory` | the focused pane's directory: OSC 7 if the shell reports it, else the foreground process's own |
| `branch` | the git branch of that directory, read from `.git/HEAD` without running git |
| `command` | the command running at the prompt (OSC 133) |
| `status` | why the tab wants you, from the attention system |
| `panes` | "3 panes", when there is more than one |

A line with nothing to say is left out, not drawn blank.

A line can sit on a banner. `pill` is a capsule of soft colour, the quietest
and the one the shipped themes use; `plate` is a small filled plate, `ribbon`
a band with a notch cut into each end, and `sign` a neon sign: a lit tube
around the text, which glows with it. `icon: true` puts a small glyph before
the line saying what it is -- a folder, a branch, a prompt -- drawn as pixels,
so it stays crisp on a pixel-art bar.

```css
tab-detail        { banner: pill; icon: true; background: #331f12; }
tab-detail:active { background: #5a3a20; }
tab-detail.status { background: #a5301b; font-weight: bold; }
tab-detail.branch { banner: sign; glow: 4; border-color: #ff2e88; }   /* tube = text colour if unset */
```

**Pixel art.** `tabbar { pixel: 2 }` draws the whole bar as pixel art, two
points to an art pixel: every shape is filled art pixel by art pixel on one
lattice, so corners step instead of curving, and glows are flat bands instead
of blur. Nothing but the text is antialiased, which a test checks by counting
colours. The text is drawn over the bar at the display's own resolution,
because labels a dozen points tall are hard to read as blocks;
`tabbar { pixel-text: true }` letters them aliased at one pixel per point
instead -- the look of a pixel font, from any font.

**Fonts.** `tab { font-family; font-size; font-weight }` sets the title and
`tab-detail { … }` the lines under it, per class if you like. The config
keys `tab-font-family`, `tab-font-size` and `tab-detail-font-size` (and the
flags `--tab-font`, `--tab-font-size`, `--tab-detail-font-size`, and the
settings window's *Tabs* section) override a theme: the family reaches every
line, the sizes only their own.

Drag the bar's inner edge to resize it: a sidebar's width, or the height of a
bar along the top or bottom, which the panes give up or take back. The size is
saved as `tab-bar-width` or `tab-bar-height` in the config file, one for each
direction, so a theme that moves the bar does not turn a width into a height.
Double-click the edge to go back to the theme's size.

## Panes

| Shortcut | |
| --- | --- |
| `Cmd-D` / `Cmd-Shift-D` | split right / down |
| `Cmd-W` | close the focused pane |
| `Cmd-Opt-arrow` | move focus |
| `Cmd-[` / `Cmd-]` | cycle panes |

The arrangement lives in [`SplitTree`](Sources/TTYPanes/SplitTree.swift), a
pure value type with no AppKit, so splitting, collapsing, layout, resizing and
directional focus are testable without a window or a process. Keeping the split
in the model rather than in nested container views is what makes "close this
pane and collapse its parent" a value transform instead of view surgery.

Two decisions that matter:

- **Removing a pane replaces its parent split with the surviving sibling**,
  rather than leaving a one-child split behind. Otherwise the tree fills with
  degenerate nodes over a session.
- **Directional focus is geometric, not structural.** Walking the tree gives
  answers that are right about structure and wrong about the screen: in a
  three-pane layout "the pane to the right" is whichever one is actually there,
  not whichever happens to share a parent.

Dividers carry the index of the split they draw, so a drag addresses exactly
one — a pane can sit under several splits on the same axis, which makes "the
split that divides this pane horizontally" ambiguous as soon as the tree nests.

Themes style the chrome through `pane`, `pane:focused` and `divider`:
`opacity` dims a pane, `border-color` on `pane:focused` rings the focused one
once there is more than one, and `divider` takes `background` and `thickness`.

## Themes

A theme is a stylesheet: one file owns the palette, the typography, the chrome
and the effect parameters. Split across two files, grid colours in one and
chrome in another, the two have to agree, and every colour the chrome
borrows from the grid is a value kept in step by hand. To someone designing a
look these are one thing, so here they are one file, in a syntax designers
already know.

With no theme chosen, Scry uses `themes/scry.css` (and
`scry-day.css` for a light page): a calm charcoal page with a violet
accent, room round the text, and no sprites or ornament. It is the page the
other themes are laid on.

```bash
swift run scry --theme themes/cyberpunk.css
swift run ttyshot --sample --theme themes/fantasy.css --out /tmp/f.png
```

```css
@theme "Neon Rain";
@import "palette.css";             /* imported sheets come first */

:root { --neon: #ff2e88; }

terminal {
  font-family: "SF Mono";
  font-size: 13;
  background: #0b0a12;
  recency-glow: 1.2;
}
selection    { background: #3a1747; color: #ffffff; }
cursor       { background: var(--neon); color: #0b0a12; }
cell.prompt  { color: var(--neon); glow: 0.45; font-weight: bold; }
pane         { opacity: 0.65; }
pane:focused { opacity: 1; border-color: var(--neon); }
```

It is a deliberate subset. Selectors are compound only — an element, classes
and states (`tab:active`, `cell.prompt`) — with no descendant combinators,
because nothing here nests. Precedence is CSS's: `!important`, then
specificity, then source order across imports. `var()` takes a fallback and
cycles are caught.

**Every property is validated.** One table describes each element's properties
and their types, and drives both the checker and the resolver, so a property
cannot be accepted by one and ignored by the other. A typo is reported with
its file, line and column and a suggestion rather than silently doing nothing:

```
cyberpunk.css:14:3: unknown property 'backgound' on 'terminal'; did you mean 'background'?
```

Command-line flags (`--font`, `--size`, `--glow`, `--pixelize` …) are a sheet
of their own, layered on top as `!important`, so a flag beats the theme and the
theme still decides everything the flag does not.

Themes hot-reload: `scry --theme` watches the file *and everything it
imports*, and reapplies on save, including typography, which rebuilds the
glyph atlas and re-derives the grid. A theme being edited is invalid a lot of
the time, so a parse failure keeps the last good version and logs — a stray
brace never blanks the terminal you are looking at. `--no-watch` turns it off.

Three examples ship, deliberately far apart:
[cyberpunk.css](themes/cyberpunk.css) is violet-black with a magenta prompt
and a recency glow; [fantasy.css](themes/fantasy.css) is iron-gall ink on a
textured sheet of aged paper, browned at the edges, with its tabs kept as a
ledger down the margin, and glows at nothing; [cozy.css](themes/cozy.css) is
cocoa on cream inside a knitted blanket, with rounded oatmeal tabs, rose
and sage accents, and a cast of cats and coffee.

Each comes as a day and a night. The file above is whichever suits it, and
its sibling is the other:

| Theme | Day | Night |
| --- | --- | --- |
| Neon Sublevel | `cyberpunk-day`: smog-white concrete and signage ink, in the same dark, lit hardware | `cyberpunk` |
| Neon Sublevel (Skull) | `cyberpunk-skull-day` | `cyberpunk-skull` |
| Candlelit Scriptorium | `fantasy` | `fantasy-night`: pale ink on a dark sheet that falls away from the candle |
| Candlelit Scriptorium (Mimic) | `fantasy-mimic` | `fantasy-mimic-night` |
| Cozy Corner | `cozy` | `cozy-night`: cream on cocoa, with the blanket and the cats lit by a low lamp |

Choosing one is still your call: a window does not yet follow the system's
appearance on its own.

**Programs inside carry the theme.** A TUI decides its own colours, and what
it can learn from the terminal is what reaches it:

- The palette's first sixteen are the theme's, and entries 16-255 -- the
  colour cube and grey ramp -- are derived from them and the theme's
  background (`palette-generate: false` keeps xterm's instead).
- Asked whether the terminal is light or dark (CSI ? 996 n), it answers from
  the theme's background, and a program that opted in (mode 2031) is told
  when a theme change flips it.
- OSC 4, 10 and 11 queries return the theme's colours.
- `COLORTERM=truecolor` and `TERM_PROGRAM=scry` are set for children.

What a program does with that is up to it. opencode's `system` theme and
Claude Code's `dark-ansi`/`light-ansi` themes follow the terminal; their
default themes are hard-coded truecolor and do not.

**Surfaces** are what a theme paints *under* the grid. A flat colour makes a
beige terminal, not paper; paper is uneven tone, fibres, grain and an edge that
has aged. So `terminal` takes a texture and a vignette:

```css
terminal {
  texture: paper;           /* none | paper */
  texture-strength: 1;      /* 0-1 */
  vignette: 0.55;           /* how far the edges darken, 0-1 */
  vignette-color: #8c5a2a;  /* what they darken toward; black if unset */
}
```

A surface is procedural, computed from pixel position alone, so it takes no
texture memory and never changes between frames: an idle window draws
nothing. It sits under backgrounds only, the padding and every cell's fill, so
text is drawn over it untouched. Its cost is per pixel rather than per cell —
about 1.1 ms per full redraw of a 6-megapixel window, which
`frame.draw.paper` tracks — and a theme without one pays nothing.

A light theme asks different things of the rest of the stylesheet. The ANSI
colours become pigments rather than lights, `min-contrast` earns its keep
pulling pale program colours back toward ink, and nothing glows, because a
glow adds light, which on paper reads as a smudge.

Colours are set on the *terminal*, not overridden in the renderer, so a theme
changes what `red` means. A program asking for palette index 1 gets the theme's
red and every tool that colours its own output stays correct. Selection and
cursor-text colours are the exception: the terminal has no slot for them, so
the renderer applies those. A selection with no colours inverts its cells.

**Roles** are the part that needs no cooperation from the shell's config. A cell
knows whether it is a prompt, user input, command output or a hyperlink — from
OSC 133 shell integration and OSC 8 — and each is a class on `cell`, so a theme
can style a prompt without the shell knowing a theme exists:

```css
cell.prompt    { color: #ff2e88; emphasis: 220; glow: 0.45; font-weight: bold; }
cell.hyperlink { color: #c264ff; text-decoration: underline; }
```

A role's colour applies only where the program left the colour undecided. A
program that chose a colour meant it, and repainting would break every tool
that colours its own output — a theme decorates what was left undecided.
Without shell integration every cell reads as `output`, which is why the
examples leave `output` unstyled.

## Performance

Every change to the hot path is measured against a recorded baseline, in
release mode:

```bash
scripts/bench.sh --compare      # non-zero exit on a regression
scripts/bench.sh --record       # accept the current numbers
scripts/bench.sh --compare --filter theme   # one family, by prefix
```

It covers terminal throughput, building a frame's instance buffers with each
theme feature switched on in turn (roles, recency, contrast), a full GPU
draw, theme loading in its stages, renderer creation, and GPU memory for one
pane and for eight. Each metric has its own tolerance, and medians are
compared, not means.

Panes with the same typography share one glyph atlas and one set of compiled
pipelines. Every pane draws the same glyphs, so a split now costs its own
instance buffers rather than another 8 MiB atlas and a shader compile: eight
panes went from 65 MiB of GPU memory to 8, and opening a pane from 0.5 ms to
well under a microsecond of renderer setup.

A 200x60 frame with a theme's roles, glow and contrast takes about 0.8 ms to
build and 1.5 ms to draw.

`vt.write` is a **control**: no change of ours can move it, so when it moves
the machine changed — a thermal state, a run that landed on efficiency cores —
and the comparison exits 3 instead of blaming the code. The harness pins
itself to performance cores for the same reason. Re-record deliberately and
only the metrics a change was meant to move; a filtered `--record` merges into
the baseline rather than replacing it.

## Attention

With many terminals open, the problem is knowing which one needs you. Each
pane keeps track of that from what its programs report:

- **Program status (OSC 7501)**: a program says it is working, done, failed,
  or blocked -- on a permission, a question, a sign-in -- with progress and
  named parts. Blocked stays an alert until the program moves on: looking
  does not answer its question.
- **Commands (OSC 133)**: a command that fails in a pane you are not looking
  at is an alert, with its command line and exit code; one that succeeds
  there is marked finished.
- **Bells and notifications (OSC 9, OSC 777)**, and output in a pane you are
  not looking at.
- **Coding agents**: Claude Code and Codex retitle the terminal as they
  work, and a pane running one follows its turn -- working, waiting on you,
  replied -- instead of calling the whole session one long command. Hooks
  for exact states, and how each agent signals, are in
  [docs/agents.md](docs/agents.md).

A pane that needs you gets a ring; its tab gets a badge -- solid for an
alert, hollow for something finished, small for new output -- and a progress
bar from OSC 9;4 or the program's own report. The window's subtitle says
why, the dock shows how many panes are waiting and bounces once for a new
alert while the app is in the background, and ⌘⇧U jumps to the most recent
one, switching tabs if it has to. Looking at a pane clears what it was
waiting to show you.

In the app, an alert -- or an agent finishing -- in a pane you are not
looking at also posts a notification saying what and where; clicking it
brings that pane forward, and looking at the pane takes it back. macOS asks
once, the first time. `desktop-notifications = false` turns them off.

Themes decide how all of it looks -- the app keeps no colours, sizes or
shapes of its own. A theme that says nothing gets the defaults (an orange dot
and ring), which are themselves theme values:

```css
pane:attention { border-color: var(--ice); border-width: 2; }  /* 0 turns it off */
tab:attention  { color: #ffffff; }          /* an inactive tab's text and background */

badge           { position: leading; }      /* leading | trailing, for every state */
badge:attention { shape: diamond; size: 9; color: var(--ice); glow: 1.5; }
badge:finished  { shape: ring; border-width: 1; }
badge:activity  { shape: dot; size: 4; }    /* dot | ring | square | diamond | none */

progress               { color: var(--neon); background: var(--violet); thickness: 2; }
progress:failed        { color: #ff5555; }
progress:paused        { color: #ffcc00; }
progress:indeterminate { opacity: 0.35; }
```

The rest of the chrome is the same: `pane:focused { border-width }`,
`tabbar { border-width }`, `tab { font-family; font-weight }`, and the states
`tab:attention`, `tab:finished` and `tab:activity` for tab colours. As
everywhere in a stylesheet, a bare `badge` or `progress` rule reaches every
state, so a theme that sets `progress { color }` sets the failed colour too
unless it also says `progress:failed`. And because it is all theme, it all
hot-reloads: saving the file restyles rings and badges already on screen.

Text from programs is untrusted: control and direction-override characters
are stripped and lengths capped before anything reaches a tab or the dock,
and each pane's alerts are rate-limited so a program spinning on BEL cannot
bounce the dock forever. None of it costs the parser: `vt.write.handled`,
with every callback registered, runs at the same speed as `vt.write`.

## Particles

Themes can add bursts of particles, each a class on `particles` for what sets
it off:

| Trigger | Fires |
| --- | --- |
| `typing` | on each keystroke, at the cursor |
| `enter`, `erase` | on Return, and on Backspace or Delete; without one, those keys are `typing` |
| `bell` | on a bell |
| `success`, `failure` | when a shell command finishes (OSC 133), by its exit status |
| `alert` | when a pane raises an alert: a notification, or a program blocked on you |

```css
particles         { pixel: 0.08; blend: add; }   /* a bare rule reaches every trigger */
particles.enter   { count: 14; shape: spark; speed: 16; gravity: 40; drag: 2; }
particles.success { count: 24; shape: glow; origin: line; growth: -0.8; flicker: 0.3; }
particles.alert   { count: 2; shape: ring; growth: 6; speed: 0; }
```

| Property | |
| --- | --- |
| `count`, `color`, `size`, `lifetime`, `variation` | how many, picked from which colours, how big, for how long, how unevenly |
| `speed`, `spread`, `direction`, `gravity` | the launch: `direction` 0 is right, 90 down, 270 up; negative gravity rises |
| `shape` | `square`, `dot`, `spark` (a streak along its motion), `star`, `ring`, `glow` |
| `origin` | `cursor`, or `line`: anywhere along the cursor's row |
| `drag` | how fast the launch speed bleeds away, per second |
| `growth` | size change over a lifetime: -0.5, the default, ends at half; 6 makes a ring a shockwave |
| `flicker`, `wobble` | stepped flicker in opacity; sway across the line of flight |
| `blend` | `normal` covers, `add` makes light -- right on a dark ground, a smudge on paper |
| `pixel` | cell heights per art pixel: hard-edged blocks on a shared lattice that fade by dithering |

Units are cell heights, so a theme's sparks look the same on any display and
magnify in pixel mode. They are bursts, never ambient: the GPU computes each
particle's motion from its birth values, the CPU touches it only at birth and
death, and the frame loop rests the moment the last one dies. A frame with
1024 alive (`frame.draw.particles`) costs the same as one without.

## Sprites

Sprites are off unless `sprites = true` is in the config (Settings › Pixel
Art): themes keep them, and none is drawn otherwise.

Themes can keep small pixel-art sprites that act out what the terminal is
doing, the way a pet would. One can live in three places:

| Anchor | Where | Acts out |
| --- | --- | --- |
| `sprite.pane` | a corner of each pane | that pane |
| `sprite.tab` | inside each tab, as a tracker | that tab's panes |
| `sprite.window` | the window's bottom edge | every pane in every tab |

Each picks an animation per mood -- `:idle`, `:working` (a command running,
a program reporting work or progress, or an agent's turn), `:waiting` (a
program or agent blocked on you), `:done` and `:failed` (the last command's
exit status, or how an agent's turn ended) -- and whether it loops or rests
between plays:

```css
sprite.window          { source: "sprites/owl.sprite"; position: bottom-right; scale: 1;
                         track: pace; animation: idle; rest: 7; }   /* blink every 7s */
sprite.window:working  { animation: working; loop: true; }           /* flap and pace */
sprite.window:failed   { animation: failed; rest: 0; }               /* play once, hold */
sprite.tab             { source: "sprites/drone.sprite"; animation: none; }  /* hidden... */
sprite.tab:working     { animation: working; loop: true; }           /* ...until work */
```

`position` is a corner or edge; `scale` is points per sprite pixel, rounded
to whole screen pixels so pixels stay square and crisp -- on a Retina
display 0.5 and 1.5 are as sharp as 1 -- and shrunk, a screen pixel at a
time, when the sprite would not fit where it lives; `track: pace` walks it back and forth along its edge,
facing its way, while there is work, and `track: progress` stands it at the
fraction of OSC 9;4 progress reported. The window's sprite keeps to the pane
whose mood it is acting out -- the one waiting on you, else the one working,
else the focused one -- and a pacing one runs over when that changes, so
where it stands says which pane wants you. `source` is relative to the theme;
`particles: false` silences the bursts a sheet throws.

To make every sprite bigger or smaller without editing a theme, set
`sprite-scale` in the config file (or the settings window's *Sprite size*,
or `--sprite-scale`): it multiplies each sprite's `scale`, and is the same
as `terminal { sprite-scale: 2; }` in a theme.

A sprite is a `.sprite` file: a key from characters to colours, then
animations of frames drawn in those characters (`themes/sprites/` has an owl
and a drone):

```
colors
  k #2b2119
  o #a7791b
animation idle 6        # name, frames per second
  .k..k.
  .oooo.
                        # a blank line ends a frame
  .k..k.
  .kkkk.
```

A sheet can throw particles too -- sparks, embers, smoke -- which fly past
its edges, where a frame cannot draw. `particles` defines a kind, and an
`emit` line before a frame throws a burst of it each time that frame is
shown:

```
particles ember
  color y o r           # palette keys, its colour over its life
  count 4
  life 0.4 0.9          # seconds: one number, or a range
  speed 16 32           # sprite pixels a second
  direction 195         # degrees: 0 is right, 90 is down
  spread 20             # degrees either side
  gravity -14           # pixels a second squared, down
  size 2 1              # pixels across at birth and at death
  shape plus            # square, plus, diamond, star, heart, ring or dot
  sway 2                # drifts this many pixels side to side as it flies
animation waiting 8
  emit ember 3 10
  ...
```

Particles move on the sprite's own pixel grid and stay where they were
thrown, so a sprite pacing along an edge leaves a trail. Each burst dies on
its own; nothing emits unless a frame does.

The shipped themes keep a cast in `themes/sprites/`:

| Theme | Pane corner | Tab tracker | Window edge |
| --- | --- | --- | --- |
| `fantasy.css` | a candle that dances, flares and gutters out | a dragon whelp that dozes, flies and breathes fire | an owl that blinks, flaps and paces |
| `cyberpunk.css` | a drone that spins up and flashes its visor | a glitch ghost, there only while work is | a cyber-cat that prowls, bristles and glitches |
| `cozy.css` | a kawaii neko mug that steams, wobbles and spills | a calico loaf that sleeps, kneads and beckons like a maneki-neko | a hachiware kitten that chases its yarn and gets tangled in it |
| `fantasy-mimic.css` | | | a mimic chest that chomps |
| `cyberpunk-skull.css` | a hologram skull that chatters and glares | | |

The last two are variants: an `@import` of the base theme and the one rule
that differs, which is also how to make your own.

The night themes use `-night` sheets of the same drawings under another
light: `lit_by` in `pixel.py` changes the palette and leaves the frames alone.

To see a sprite while you draw it, `ttysprite` renders every animation as a
contact sheet, optionally on the theme's background:

```bash
swift run ttysprite themes/sprites/dragon.sprite dragon.png --background "#3b2416"
```

Name a `.gif` instead and it plays every animation in turn, with its
particles.

The shipped sprites are drawn at 16-48 pixels with six-step hue-shifted
ramps, dithered shading and texture -- scales, feathers, fur, wood grain --
too many pixels to type, so each is generated by a script in
`scripts/sprites/`. `pixel.py` shades shapes from one light and outlines
them -- or rims them in neon, for a dark theme -- and writes an ordinary
`.sprite` file. Change the script and rerun it rather than editing the
output:

```bash
python3 scripts/sprites/dragon.py
```

Sprites follow the frame loop's rule: nothing animates unless it is acting
something out. A looping mood ticks; a resting one wakes once for its next
play; live particles tick until the last one dies; a held frame and a hidden
tab's panes run no timer at all.

**Click a sprite and it speaks.** A thought cloud pops out of it with one of
its lines for its mood, filled in with facts about the session it watches.
The lines live in the `.sprite` file, so each character has its own voice:

```
says working
  {command} is still burning: {elapsed} so far.
  Wings beating for {elapsed} now. Something is being forged.
says failed
  {last} fell in battle: exit {exit}.
says any                # for a mood with no line that fits
  This lair is {dir}.
```

The facts are `{dir}`, `{branch}`, `{command}` (running now), `{elapsed}`,
`{last}` and `{exit}` (the command that finished), `{status}`, `{progress}`,
`{panes}`, `{tabs}` and `{title}`. A line is said only when every fact it
names is known, so nothing reads "on the  branch" outside a repository. A
tab's sprite only says lines that name a fact: it is there to tell you how
its tab is doing. A sprite with no lines of its own speaks plainly from a
built-in set. Clicking again says something else; clicking the cloud waves
it away.

The cloud is the theme's:

```css
bubble { background: #f7ecd0; color: #3a2818; border-color: #8a6216;
         font-family: "Palatino"; font-size: 11;
         pixel: 2;            /* points per art pixel; 0 draws it smooth */
         duration: 5;         /* seconds it stays up */
         max-width: 180; }    /* points before the line wraps */
```

Its edge is pixel art and its words are drawn sharp, like a pixel-art tab
bar's. `scry --capture out.png --capture-speech tab` (or `pane`,
`window`) clicks that sprite just before capturing.

## Ornaments

The same pixel art decorates the chrome. An ornament is a `.sprite` file
whose animations are named parts; edges tile, corners and caps sit at the
ends, and a centrepiece marks the middle:

| Anchor | Decorates | Parts |
| --- | --- | --- |
| `ornament.window` | a frame round the window | `top-left`, `top`, `top-right`, `left`, `right`, `bottom-left`, `bottom`, `bottom-right`, and `top-center` and so on |
| `ornament.divider` | each divider between panes | `horizontal`, `horizontal-start`, `horizontal-end`, `horizontal-center`, and `vertical-...` |
| `ornament.tab` | between neighbouring tabs | as a divider |
| `ornament.tabbar` | the seam where the bar meets the panes | as a divider |

```css
ornament.window  { source: "ornaments/gilt-frame.sprite"; scale: 1; inset: 0; }
ornament.divider { source: "ornaments/gilt-rod.sprite"; }
```

Nothing is covered: the window keeps its contents inside the frame's
edges, a divider widens to hold its rod and the gap between tabs to hold
its separator. A part the sheet lacks is left out. The shipped themes'
ornaments -- gilt and tooled leather for `fantasy.css`, gunmetal, neon tube
and circuit traces for `cyberpunk.css`, a knitted blanket edge with wooden
buttons and paw prints for `cozy.css` -- are generated by
`scripts/sprites/gilt.py`, `neon.py` and `knit.py`, in `themes/ornaments/`.

## Prompt symbols

Prompt themes (Powerlevel10k, Starship, oh-my-posh) draw their icons from
private-use codepoints, supplied by a symbol font the user installed -- a Nerd
Font, a Powerline font, Awesome Terminal Fonts. CoreText's fallback does not
look for those codepoints in installed fonts, so a renderer that trusts it
shows a "?" box unless the symbol font is also the primary font, which would
make every theme choose between its typeface and its icons.

Here the primary font stays whatever the theme says. A private-use codepoint it
lacks goes to whichever installed font draws it best: fixed-pitch fonts first,
since a terminal symbol font is cut to the grid, then whichever fills more of
the surrounding block. That second rule matters because STIX Two Math defines
some of the same codepoints, as unrelated math glyphs. Each lookup is cached.

Powerline separators are drawn rather than taken from any font, like box
drawing: each has to meet the segments on both sides exactly, at any cell
size.

## Pixel art

A terminal renderer is already a tile engine: a grid of cells, each with a
sprite index into an atlas, a tint, and per-cell attributes. Glyphs come
through `GlyphProvider`, so where they come from is not the renderer's
business.

```bash
swift run scry --size 12 --pixelize --pixel-scale 2   # 1-bit from any font
swift run scry --bdf ~/fonts/cozette.bdf --pixel-scale 2
swift run ttyshot --sample --size 12 --scale 1 --pixelize --pixel-scale 2 --out /tmp/pixel.png
```

- `BitmapFont` loads BDF, the format the classic terminal pixel fonts ship in
  (Cozette, Creep, Tamzen, Terminus). Pixels, not outlines: the designer
  already decided what every character looks like at this exact size.
- `PixelizedFont` wraps any other provider and hard-thresholds its coverage to
  one bit, so pixel-art text needs no font file. It is not a substitute for a
  designed bitmap font — a threshold cannot recover what a designer decides at
  6x11 — but it works with whatever is installed, for every codepoint.
- `pixelScale` draws the grid at its native cell size into an offscreen
  texture and magnifies it with nearest-neighbour sampling. Integers only:
  any other factor resamples the grid, which is the one thing pixel art cannot
  survive.

Known limits: emoji pass through in colour and at full resolution, because
thresholding them makes blobs; they look out of place, which is a design
problem rather than one the renderer should decide. A bitmap font also maps
codepoints rather than grapheme clusters, so combining marks fall back to the
base character.

## Layout

```
Package.swift              Swift PM root
Sources/TTYVT/             Swift wrapper: Terminal, RenderState, errors
Sources/CTTYPty/           C shim for the pty ioctls, which are variadic
Sources/TTYPty/            pty allocation, spawning, read loop
Sources/TTYSession/        a pty bound to a terminal under one lock
Sources/ttyvt-dump/        render-state smoke test, canned input
Sources/ttyrun/            render-state smoke test, real program on a real pty
Sources/TTYRender/         CoreText atlas, Metal passes, box drawing
Sources/ttyshot/           renders a frame to a PNG
Sources/TTYPanes/          pane layout tree, pure value logic
Sources/TTYTheme/          stylesheet parser, cascade, validation, hot reload
Sources/TTYChanges/        git's changes, the treemap, the panel tree's folders
Sources/TTYIntegrations/   CI from GitHub and GitLab, container engines, polling
Sources/TTYSchedule/       scheduled jobs: cron, job files, the ledger, the planner
Sources/TTYApp/            Metal-backed view, frame loop, key encoding, window
Sources/scry/              the terminal, in a window
Sources/ttybench/          release-mode benchmark
benchmarks/baseline.json   the numbers a change is compared against
themes/                    example stylesheets
Tests/                     one test target per source target
scripts/versions.sh        every external pin lives here
scripts/bootstrap.sh       one-command setup
vendor/ghostty/            pinned upstream checkout (gitignored)
vendor/artifacts/          GhosttyVt.xcframework (gitignored)
docs/                      analysis and build docs
```

## Architecture in one page

libghostty-vt gives us the parts of a terminal that are expensive to get right
and carry no opinions about appearance: the VT parser, screen and scrollback
with reflow, styles, modes, selection, search, key/mouse/focus encoding,
session snapshots, and Kitty graphics bookkeeping.

Its **render state** is the read path. Once a frame, we snapshot the viewport
and then read rows and cells from memory the render state owns, so the render
thread never contends with whatever is feeding the terminal bytes:

```swift
try state.beginUpdate(from: terminal)   // needs the terminal
// ... release the writer's lock here ...
try state.endUpdate()                   // render-state memory only

try state.forEachRow(dirtyOnly: true) { row in
    try row.forEachCell { cell in /* build vertices */ }
}
try state.markClean()
```

Input goes to the pty and never to the terminal. The program echoes what it
wants echoed; pre-painting keystrokes locally is what makes a terminal display
text that a password prompt meant to hide.

What we own, and why it has to be ours:

- **The renderer.** A 36-byte cell vertex carrying
  per-cell effect attributes — theme role, recency, emphasis, glow, depth — so
  effects can be driven by content rather than by screen position.
- **Smooth scrolling**, via the render state's overscan: it captures rows just
  outside the viewport so the grid can be drawn shifted by a fraction of a row.
- **The pty**, so remote and replayed terminals are the same code path as local
  ones without patching the library.
- **The theme document**, owning grid colors, chrome and effect parameters
  together instead of splitting them across two files that must agree.

Not in libghostty-vt, and therefore ours to write: fonts, shaping, glyph
atlases, anything GPU, and windowing. The font stack is the real cost here,
not the terminal emulation.

## License

Copyright © 2026 Anant Joshi.

Scry is free software: you can redistribute it and modify it under the
terms of the [GNU General Public License](LICENSE) as published by the
Free Software Foundation, either version 3 of the License or (at your
option) any later version. It comes with no warranty. A fork may do
anything the license allows, and what it distributes stays open under the
same terms.

It includes libghostty-vt and the libraries it links, under their own
licenses, all of which allow this; see
[THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), which the app also
carries. Contributions come in under the same license
([CONTRIBUTING.md](CONTRIBUTING.md)).

The license covers the code, not the name. "Scry" and its icon identify
this project: a fork is welcome to the code under the GPL, but should go
by its own name and icon, so nobody mistakes it for this one.
