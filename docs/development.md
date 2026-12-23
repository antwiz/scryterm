# Development

How to work on Scry: the tools, how the main pieces work, how performance
is guarded, and where the code is. Building is in
[building.md](building.md), each layer from the tty to the GPU in
[stack.md](stack.md), and each feature in [explainers](explainers/README.md).
[CONTRIBUTING.md](../CONTRIBUTING.md) says how a change comes in.

## Running from source

```bash
./scripts/bootstrap.sh && swift test && swift run scry
```

`bootstrap.sh` downloads a pinned Zig, fetches the pinned ghostty commit,
and builds libghostty-vt. Then:

```bash
swift run scry                              # a terminal, in a window
swift run scry --font "SF Mono" --size 14
swift run scry --glow 1.2 -- vim
swift run scry --theme themes/cyberpunk.css # watched: edit it and look
```

`scry --capture out.png` makes the app photograph itself through the
renderer's own path. That works with no screen-recording permission and
captures the surface rather than whatever is composited over it. With
`--capture-seconds 8` it films instead: `--capture` names a folder, which
gets a frame every tenth of a second (`--capture-fps`) and a
`frames.ffconcat` that gives ffmpeg each frame's real time on screen.
`scripts/demo/video.sh` cuts the website's intro video from such films.
`scripts/bundle-app.sh --install` builds the app bundle into
`~/Applications`.

## Smoke tests and tools

`ttyvt-dump` feeds a canned VT stream through a terminal and re-emits the
frame as ANSI, exercising styles, 24-bit and palette colours, wide
characters, combining marks and dirty tracking with no GPU involved.

`ttyrun` does the same for a real program on a real pty, which is the
corpus that matters for renderer work -- full-screen redraws, alternate
screen, cursor addressing, repaint-on-SIGWINCH:

```bash
swift run ttyrun -- vim               # or top, htop, less, anything
swift run ttyrun --settle 1.5 --send $'ihello\x1b' -- vim -u NONE
swift run ttyrun --rows 40 --columns 120 -- /bin/sh -c 'tty; tput cols'
```

`ttyshot` renders a frame to a PNG. Use it to *look* at a renderer change;
a screenshot catches what a test does not think to assert:

```bash
swift run ttyshot --sample --out /tmp/sample.png          # reference frame
swift run ttyshot --out /tmp/vim.png -- vim -u NONE       # a real program
swift run ttyshot --glow 1.5 --glow-decay 1.2 --out /tmp/glow.png -- /bin/sh
swift run ttyshot --sample --theme themes/fantasy.css --out /tmp/f.png
swift run ttyshot --sample --theme mine.css --appearance light --out /tmp/day.png
swift run ttyshot --sample --size 12 --scale 1 --pixelize --pixel-scale 2 --out /tmp/pixel.png
```

## Input, selection and scrolling

Input goes through libghostty-vt's key encoder rather than a table here.
What a key produces is not fixed: application cursor mode changes what an
arrow sends, the Kitty keyboard protocol changes the encoding of everything
including key release. The encoder reads those modes off the terminal, so
the answer stays right as programs change them -- the view re-syncs on
every keystroke, because a program can switch modes between one and the
next.

Selection runs through libghostty-vt's gesture state machine, which owns
click counting, word and line boundaries, and drag semantics. Shift
overrides mouse tracking, the long-standing convention for selecting inside
a program that grabbed the mouse.

The terminal answers device queries -- cursor position, device attributes,
feature probes. Programs block waiting on those, so without the
`write_pty` callback anything that probes at startup hangs or falls back to
its dumbest mode.

Scrolling follows the same rule as the mouse: a program that enabled mouse
tracking owns the wheel, which is how vim scrolls its own buffer rather
than the scrollback. On the alternate screen with no tracking, a wheel
becomes arrow keys -- the convention pagers like `less` rely on. Otherwise
it moves the viewport through scrollback.

The frame loop is demand-driven. A terminal is idle almost all the time,
and a pane redrawing at the display's rate while nothing changes is only
battery drain. A frame is drawn when output arrives, when an effect is
still animating, or when something structural changed. With none of those
the display link is paused, and whatever wants a frame next resumes it
(`docs/explainers/frame-loop.md`).

## Rendering

Two instanced passes -- cell backgrounds, then text. What matters is the
vertex payload.

Glyphs come from CoreText: one rasterization per distinct grapheme cluster
and face, packed into a grayscale atlas for text and a colour atlas for
emoji, with the choice made by the font CoreText *substituted*, not the one
we asked for. A full atlas starts again, which drops the glyphs no longer on
screen; when one screen alone needs more than it holds, as a wall of emoji
does, it doubles, up to 4096 pixels a side. Past that the glyphs that do not
fit are left blank, since a frame that cannot be built would freeze the pane.
A terminal grid removes the hardest part of text layout,
since glyphs sit at integral cell origins and need no subpixel horizontal
positioning.

Box-drawing and block characters (U+2500-U+254B, U+2580-U+259F) are drawn
as geometry instead of taken from the font. They are meant to tile, and a
font's glyphs are designed for the font's advance rather than our cell, so
at most cell sizes they land a pixel or two off and every table shows
seams. Drawing them makes them exact at any size -- see
[BoxDrawing.swift](../Sources/TTYRender/BoxDrawing.swift). Powerline
separators are drawn the same way, since each has to meet the segments on
both sides exactly.

The cell vertex is 36 bytes, and the last four are the point: they carry
per-cell effect attributes (role, emphasis, age, depth). An effect can
therefore be a function of *what a cell is* rather than of screen position,
which is not reachable from a post-process shader over a finished frame.
The recency glow demonstrates it end to end -- freshly changed cells light
up and settle, following their content as the screen scrolls, because the
diff is keyed on the render state's stable row ids.

**Prompt symbols.** Prompt themes draw their icons from private-use
codepoints, supplied by a symbol font the user installed. CoreText's
fallback does not look for those codepoints in installed fonts, so a
renderer that trusts it shows a "?" box unless the symbol font is also the
primary font, which would make every theme choose between its typeface and
its icons. Here the primary font stays whatever the theme says. A
private-use codepoint it lacks goes to whichever installed font draws it
best: fixed-pitch fonts first, since a terminal symbol font is cut to the
grid, then whichever fills more of the surrounding block. That second rule
matters because STIX Two Math defines some of the same codepoints, as
unrelated math glyphs. Each lookup is cached, and made against a list of
what every installed font covers (`InstalledFonts`), read once: asking the
system about a codepoint takes about 13 ms on the thread that draws, and a
screen of binary output holds thousands that no font has.

**Glyph providers.** Glyphs come through `GlyphProvider`, so where they
come from is not the renderer's business. `BitmapFont` loads BDF;
`PixelizedFont` wraps any other provider and hard-thresholds its coverage
to one bit; `pixelScale` draws the grid at its native cell size into an
offscreen texture and magnifies it with nearest-neighbour sampling.

## Panes

The arrangement lives in [`SplitTree`](../Sources/TTYPanes/SplitTree.swift),
a pure value type with no AppKit, so splitting, collapsing, layout,
resizing and directional focus are testable without a window or a process.
Keeping the split in the model rather than in nested container views is
what makes "close this pane and collapse its parent" a value transform
instead of view surgery.

- **Removing a pane replaces its parent split with the surviving
  sibling**, rather than leaving a one-child split behind. Otherwise the
  tree fills with degenerate nodes over a session.
- **Directional focus is geometric, not structural.** Walking the tree
  gives answers that are right about structure and wrong about the screen:
  in a three-pane layout "the pane to the right" is whichever one is
  actually there, not whichever happens to share a parent.

Dividers carry the index of the split they draw, so a drag addresses
exactly one -- a pane can sit under several splits on the same axis, which
makes "the split that divides this pane horizontally" ambiguous as soon as
the tree nests.

## Performance

Every change to the hot path is measured against a recorded baseline, in
release mode:

```bash
scripts/bench.sh --compare      # non-zero exit on a regression
scripts/bench.sh --record       # accept the current numbers
scripts/bench.sh --compare --filter theme   # one family, by prefix
```

It covers terminal throughput, building a frame's instance buffers with
each theme feature switched on in turn (roles, recency, contrast), a full
GPU draw, theme loading in its stages, renderer creation, and GPU memory
for one pane and for eight. Each metric has its own tolerance, and medians
are compared, not means.

Panes with the same typography share one glyph atlas and one set of
compiled pipelines. Every pane draws the same glyphs, so a split costs its
own instance buffers rather than another 8 MiB atlas and a shader compile:
eight panes went from 65 MiB of GPU memory to 8, and opening a pane from
0.5 ms to well under a microsecond of renderer setup.

A 200x60 frame with a theme's roles, glow and contrast takes about 0.8 ms
to build and 1.5 ms to draw. A paper surface adds about 1.1 ms per full
redraw of a 6-megapixel window (`frame.draw.paper`); a frame with 1024
particles alive (`frame.draw.particles`) costs the same as one without; and
attention costs the parser nothing (`vt.write.handled`, with every callback
registered, runs at the speed of `vt.write`).

`vt.write` is a **control**: no change of ours can move it, so when it
moves the machine changed -- a thermal state, a run that landed on
efficiency cores -- and the comparison exits 3 instead of blaming the code.
The harness pins itself to performance cores for the same reason.
Re-record deliberately and only the metrics a change was meant to move; a
filtered `--record` merges into the baseline rather than replacing it.

### Real programs

```bash
scripts/bench-replay.py              # what keeping unchanged rows saves
scripts/bench-replay.py --check      # the same pixels as building every row?
```

It records a shell, vim, less, top and git on a tty, with three scripted
programs beside them, and draws each recording with rows kept and with every
row built (`docs/explainers/row-reuse.md`). Run it after a change to
`appendCells`. `--check` fails if any colour is more than one step in 255 off.

## Sprites

The shipped sprites are drawn at 16-48 pixels with shaded shapes and bold
outlines -- too many pixels to type, so each is generated by a script in
`scripts/sprites/`. `pixel.py` shades shapes from one light and outlines
them -- or rims them in neon, for a dark theme -- and writes an ordinary
`.sprite` file. Change the script and rerun it rather than editing the
output:

```bash
python3 scripts/sprites/dragon.py
```

The night themes use `-night` sheets of the same drawings under another
light: `lit_by` in `pixel.py` changes the palette and leaves the frames
alone. The ornaments come from `gilt.py`, `neon.py`, `knit.py` and
`trim.py` the same way.

The themes' icon sheets come from `icons_fantasy.py`, `icons_cyberpunk.py`
and `icons_cozy.py`, through `icons.py`. They are small enough to draw as
maps, one character a pixel, and a key with a role (a server's lights, a
mark's tones) must keep its letter, so `icons.py` writes them itself:
`Role` is such a key, and every other colour gets a letter no role uses.
`ttysprite` shows a sheet's parts too, with the role keys in the preview
colours the script gave them.

To see a sprite while you draw it, `ttysprite` renders every animation as a
contact sheet, optionally on the theme's background; name a `.gif` instead
and it plays every animation in turn, with its particles:

```bash
swift run ttysprite themes/sprites/dragon.sprite dragon.png --background "#3b2416"
```

`scry --capture out.png --capture-speech tab` (or `pane`, `window`) clicks
that sprite just before capturing, to check its speech.

Sprites follow the frame loop's rule: nothing animates unless it is acting
something out. A looping mood ticks; a resting one wakes once for its next
play; live particles tick until the last one dies; a held frame and a
hidden tab's panes run no timer at all.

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
Sources/ttysprite/         renders a .sprite file to a contact sheet
Sources/TTYPanes/          pane layout tree, pure value logic
Sources/TTYAttention/      what a pane needs from you, agents' turns, recaps
Sources/TTYEditor/         the editor's file I/O, highlighting, formatted Markdown
Sources/TTYTheme/          stylesheet parser, cascade, validation, hot reload
Sources/TTYConfig/         the config file and its schema
Sources/TTYChanges/        git's changes, the treemap, the panel tree's folders
Sources/TTYIntegrations/   CI from GitHub and GitLab, container engines, polling
Sources/TTYSchedule/       scheduled jobs: cron, job files, the ledger, the planner
Sources/TTYControl/        the scry-ctl protocol
Sources/scry-ctl/          the scry-ctl command
Sources/TTYApp/            Metal-backed view, frame loop, key encoding, window
Sources/scry/              the terminal, in a window
Sources/ttybench/          release-mode benchmark
benchmarks/baseline.json   the numbers a change is compared against
themes/                    the shipped stylesheets, sprites, ornaments and icons
shell-integration/         what a shell loads to report prompts and commands
site/                      the website
Tests/                     one test target per source target
scripts/versions.sh        every external pin lives here
scripts/bootstrap.sh       one-command setup
vendor/ghostty/            pinned upstream checkout (gitignored)
vendor/artifacts/          GhosttyVt.xcframework (gitignored)
docs/                      user, theme and development docs
```

## Architecture in one page

libghostty-vt gives us the parts of a terminal that are expensive to get
right and carry no opinions about appearance: the VT parser, screen and
scrollback with reflow, styles, modes, selection, search, key/mouse/focus
encoding, session snapshots, and Kitty graphics bookkeeping.

Its **render state** is the read path. Once a frame, we snapshot the
viewport and then read rows and cells from memory the render state owns, so
the render thread never contends with whatever is feeding the terminal
bytes:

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
wants echoed; pre-painting keystrokes locally is what makes a terminal
display text that a password prompt meant to hide.

What we own, and why it has to be ours:

- **The renderer.** A 36-byte cell vertex carrying per-cell effect
  attributes -- theme role, recency, emphasis, glow, depth -- so effects can
  be driven by content rather than by screen position.
- **Smooth scrolling**, via the render state's overscan: it captures rows
  just outside the viewport so the grid can be drawn shifted by a fraction
  of a row.
- **The pty**, so remote and replayed terminals are the same code path as
  local ones without patching the library.
- **The theme document**, owning grid colours, chrome and effect parameters
  together instead of splitting them across two files that must agree.

Not in libghostty-vt, and therefore ours to write: fonts, shaping, glyph
atlases, anything GPU, and windowing. The font stack is the real cost here,
not the terminal emulation.
