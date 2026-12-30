# Scry

A macOS terminal on libghostty-vt with its own renderer. `docs/stack.md`
explains each layer: the tty, the terminal state and the renderer, and why
the renderer is ours. `docs/explainers` has a note per feature on how it
works; read the one for what you are changing first.

## Build

`./scripts/bootstrap.sh` then `swift build` / `swift test`.
`scripts/bundle-app.sh --install` builds the app into `~/Applications`;
`scripts/nightly.sh` builds Scry Nightly, an app beside it, from `main` or,
with `--here`, from the checkout.
Never `brew install zig`: the toolchain is pinned in `scripts/versions.sh` and
fetched into `.toolchain/`. See `docs/building.md`.

Every external pin — Zig version and checksums, ghostty commit — lives in
`scripts/versions.sh` and nowhere else.

**Do not "simplify" the libghostty-vt build back to a plain `zig build`.**
Zig packages are fetched one at a time by `scripts/fetch-zig-deps.sh` and the
build runs with `--system`, because Zig 0.17.0's own fetcher fails TLS under a
sandbox and misreads the archives `zig fetch` caches. `docs/building.md` has
the detail.

## Layout

- `Sources/TTYVT` — the only place that talks to libghostty-vt. Keep FFI here
  so a ghostty pin bump breaks one target.
  It imports the C module `internal`ly: a public API that names a C type
  does not compile, so values go out as Swift types (`Values.swift`,
  `Key.swift`) and no other target can import `GhosttyVt`.
- `Sources/CTTYPty` — C shim, and only for what Swift genuinely cannot reach:
  `ioctl(2)` is variadic, `openpty(3)` lives in a header the Darwin module
  does not expose, and `fork(2)` is unavailable, which spawning a child with
  a controlling terminal needs. Do not grow it for convenience.
- `Sources/TTYPty` — processes and file descriptors. Independent of TTYVT on
  purpose; it knows nothing about terminal emulation.
- `Sources/TTYSession` — the pty/terminal binding and its locking discipline.
- `Sources/ttyvt-dump` — smoke test on canned input.
- `Sources/ttyrun` — smoke test on a real program; the renderer's corpus.
- `Sources/TTYRender` — the glyph atlas and the Metal passes. The part this
  project exists to own.
- `Sources/ttysprite` — renders a `.sprite` file to a contact sheet.
- `scripts/sprites` — the generators the shipped `.sprite` files come from:
  the casts in `themes/sprites`, the ornaments in `themes/ornaments` and
  the icon sheets in `themes/icons`.
- `Sources/ttyshot` — renders a frame to a PNG. Use it to *look* at renderer
  changes; a screenshot catches what a test does not think to assert.
- `Sources/TTYTheme` — the theme document: parser, cascade, validation,
  sprites and icons as data, hot reload. Depends on nothing.
- `Sources/TTYConfig` — the config file, its schema and its watcher.
- `Sources/TTYAttention` — what a pane needs from the user: moods, agents'
  turns, recaps, what a companion shares. Value logic over terminal events.
- `Sources/TTYPanes` — the pane layout tree. Pure value logic, no AppKit, so
  the interesting parts are testable without a window or a process.
- `Sources/TTYChanges` — what changed in a repository: git's diff parsed,
  compared over time, laid out as a treemap; and the panel tree's
  folder listings and watcher. No AppKit.
- `Sources/TTYEditor` — the editor's text logic: a file read and written as
  it was, highlighting, formatted Markdown. Foundation only.
- `Sources/TTYControl` — the control socket's messages, client and server;
  `Sources/scry-ctl` is the command, and links nothing else of ours.
- `Sources/TTYIntegrations` — what the side panel learns from outside the
  terminal: CI from GitHub and GitLab, container engines over their unix
  socket, the shared HTTP client, poll schedule and borrowed credentials.
  Foundation only; every source is tested against stubs.
- `Sources/TTYSchedule` — scheduled jobs: the cron engine, the job files,
  the ledger of runs and the planner that decides what is due.
  Foundation only, so every rule is tested without a timer or a clock.
- `Sources/TTYApp` — everything AppKit: the view, the frame loop, key encoding,
  the window. Keeps `TTYRender` a pure drawing library with no UI framework.
- `Sources/scry` — the app.
- `Sources/ttybench` — the benchmark `scripts/bench.sh` runs.
- `scripts/app` — what `scripts/bundle-app.sh` wraps round `scry`: the
  `Info.plist`, the entitlements and the generator of the icon.
- `scripts/release.sh` — a signed, notarized zip and disk image
  (`scripts/dmg.sh`) to hand out;
  `scripts/notices.sh` writes `THIRD_PARTY_NOTICES.txt`.
- `site` — the website, with its own `CLAUDE.md`: `site/public` is the
  page, deployed to a Cloudflare Worker by `.github/workflows/site.yml`.
  `scripts/demo/shoot.sh` writes its screenshots; `scripts/site-sprites.sh`
  renders sprites for it, unpublished for now. The README shows those
  screenshots from
  `site/public/images`, in the default theme only, like the website. It is
  the front page; reference goes in `docs/guide.md` (using Scry, every
  setting), `docs/themes.md` and `docs/development.md`.
- `shell-integration` — the scripts a shell loads to report prompts,
  commands and its directory; shipped in the app's Resources.
- `docs/explainers` — a short note per feature on how it works. Read the one
  for what you are changing, and write one for anything that needed a deep
  dive.
- `vendor/sparkle` — the pinned Sparkle release, fetched by
  `scripts/fetch-sparkle.sh`: the framework only `scry` links, and the tools
  that sign an update.
- `vendor/ghostty` — pinned upstream checkout, gitignored, **read-only**. We
  track upstream unmodified; do not patch it. If a patch seems necessary,
  that is a design discussion, not an edit.

## Working with libghostty-vt

- The pin is a `vt-X.Y.Z` release, and the C ABI is stable from 1.0. What
  still moves is behaviour and defaults, which compile cleanly: read the
  header diff on a bump (`docs/building.md`).
- **Check that the artifact is the pin's.** `build-ghostty-vt.sh` removes the
  last build's output before building, and
  `theLinkedLibraryIsThePinnedRelease` asks the library; without them a
  changed upstream default shipped the old library under the new stamp.
- `GHOSTTY_INIT_SIZED` is a C macro and does not reach Swift. Sized structs
  must have `.size` set before any `get` call — use `SizedStruct.zeroed` and
  add a conformance in `Interop.swift` for a new sized struct. Not every struct is sized:
  `GhosttyStyle`, `GhosttyGridRef` and `GhosttySelection` are frozen.
- **The library's defaults are an embedder's, not a terminal's.** Scrollback
  is one page (a few hundred lines) until a limit is set; a formatter
  restores the palette and cursor style until its extras are cleared.
- A style's attributes are bits in `flags`, and their masks are cast macros
  that do not reach Swift. `CellStyle` names them, once. Mode constants are
  macros too: a mode the wrapper reads or sets is a `Terminal.DECMode`.
- **A render hold (mode 2026) is captured in its callback**, through
  `FrameState`, never by checking the mode before a frame: that leaves up
  whatever was drawn last, and freezes a program that lets go and takes hold
  again between two frames. `FrameState`'s lock is taken inside the
  terminal's, never the other way round, and a hold runs out after a second.
- **Anything that reads history back uncompresses it**: a scroll, a search, a
  reflow. Follow it with `noteHistoryRead()`, or it stays uncompressed until
  the next output. Compression never waits for the terminal lock and has no
  timer while there is nothing to do.
- **Every result goes through one of `Interop.swift`'s three doors, never
  `_ =`**: `check` throws a failure the caller can act on; `hasValue` reads
  `GHOSTTY_NO_VALUE` as absent, not failed; `expect` is for a call that
  fails only on a programming error, and stops a debug build there.
- **A buffer the library writes into grows on `GHOSTTY_OUT_OF_SPACE`**
  (`encodeGrowing`); it never truncates. The key encoder's fixed 64 bytes
  cut a long commit from an input method short, mid-character.
- Row and cell data is invalidated by the next render-state update. The `Row`
  and `Cell` cursors are only valid inside their traversal closure.
- An empty cell may be the tail of a wide character, whose glyph belongs to the
  preceding cell. Never paint it.
- Dirty state has two independent layers, global and per-row, and an update
  only ever sets them. `markClean()` clears both; clearing one alone is a bug.
- Read the palette once per frame, not per cell — it is 768 bytes.
- Palette generation is *not* harmonious: on a light theme the cube still
  runs dark to light, because programs pick 16 for black and 231 for white.
- The colour scheme lives in the callback box and is answered from there;
  `setDefaultColors` is the only thing that changes it, and the only place
  that may send the unsolicited mode 2031 report.
- **The size is answered from the callback box too** (`OPT_SIZE`): XTWINOPS
  queries (`CSI 14/16/18 t`) and the report mode 2048 sends when enabled.
  `Terminal.resize` records it; until a cell size is known the terminal stays
  silent rather than claim zero-pixel cells. The report a *resize* sends,
  libghostty-vt writes itself, from inside `resize`.
- **libghostty-vt's contract with an embedder is written down in its
  own source: `vendor/ghostty/src/termio` and `src/pty.zig`.** The library
  was cut from that code, so for the pty, termio and resizing, read it
  before deciding an order of operations. `TerminalSession.resize` is
  `Termio.resize`: the tty, then the terminal, both under the lock the pty
  reader parses with, so a SIGWINCH redraw is never parsed at the old size
  and a mode 2048 report never goes out ahead of the tty. `ttypty_spawn` is
  `childPreExec`: `setsid()`, then `TIOCSCTTY`. A reply goes to a queue,
  as the termio's writer takes it, never a write that waits (`Pty.write`).
- **What a program may ask on its first line is set before it starts**:
  colours go on through `TerminalSession`'s `configure`, which runs before
  the spawn and before any handler, so a shell's first OSC 11 query hears
  the theme rather than the library's default.

## Working with ptys on macOS

These are verified behaviors, not assumptions. Each one caused a bug first.

- **`posix_spawnattr_setsigdefault` and `setsigmask` do nothing unless
  `POSIX_SPAWN_SETSIGDEF` and `POSIX_SPAWN_SETSIGMASK` are in the flags**, and
  the setters succeed either way. Signal masks are per-thread and inherited
  across spawn, and the Swift runtime and libdispatch block signals on their
  threads, so omitting the flags gives children a mask with SIGTERM, SIGINT
  and SIGWINCH blocked. Symptom: Ctrl-C does nothing and no program ever
  notices a resize.
- **The window-size ioctls fail with ENOTTY on a master whose slave has never
  been opened.** The initial size cannot be set after allocation, which is why
  `Pty` goes through `openpty` rather than `posix_openpt`.
- **When the last slave descriptor closes, reads on the master return 0.** So
  the slave cannot be opened and closed in the parent just to size the tty.
  The parent holds it across the spawn and then calls `releaseSlave()`; skip
  that call and the reader never reaches end-of-file.
- **`posix_spawn` cannot give a child a controlling terminal.** XNU runs the
  file actions before `POSIX_SPAWN_SETSID`, so a tty opened in one is opened
  before the child leads a session, and the child ends up with none: no
  SIGWINCH, so programs draw at their first width forever, and no SIGINT
  from ^C. `ttypty_spawn` forks; the child calls `setsid()` and `TIOCSCTTY`
  and execs through `posix_spawnp` with `POSIX_SPAWN_SETEXEC`, so the
  attributes still apply. That exec closes close-on-exec descriptors before
  the file actions dup them, so the child clears the flag on its tty.
- **Test a child's terminal with zsh or Python, never only sh.** bash opens
  the tty without `O_NOCTTY` and claims it for itself, which hid the bug
  above for as long as every test ran `/bin/sh`. zsh, in turn, runs a trap
  only once it waits on a child, never inside `read`; a program that must
  redraw on SIGWINCH while reading keys is written in Python.
- **End-of-file arrives as `EIO`, not a zero-length read**, on some paths.
  Both mean the child closed the tty.
- Signals go to the process group (`kill(-pid, …)`), not the process, so they
  reach the whole foreground job. The child is a session leader, so its pgid
  equals its pid.
- A child can exit with output still buffered in the tty, and the read and
  exit dispatch sources fire in no guaranteed order. Drain before reporting.
- **A raw tty is full at about a kilobyte, and a write never waits for
  room.** The terminal's replies are written under the terminal lock, so a
  program that asks faster than it reads would stop its own output and
  every frame of its pane. `Pty.write` sends what fits and queues the rest
  behind a write source.
- **A read of the master returns about a kilobyte**, and the program waits
  for it. So the reader lingers for the next one, and output slow to parse
  goes to a second queue (`OutputHandoff`): `onOutput` is called in order,
  one call at a time, but not always from the same queue. The master stays
  non-blocking, or a write would wait too.
- **The terminal's lock is taken in turns** (`TerminalLock`). With a plain
  one the parser takes it straight back, and frames wait milliseconds.
- **The master closes in the read source's cancel handler**, never beside
  the `cancel()`: dispatch may still be watching the descriptor, and a
  reused number is another file. Everything but a source reaches the
  descriptor under `Pty`'s lock, which a write racing a close needs too.

## Working with the renderer

- **A `CGBitmapContext`'s coordinate system has its origin bottom-left, but its
  backing memory is top-down**: the first row of bytes is the top of the image.
  Convert once, when filling, and read the buffer in order. Flipping in both
  places silently inverts everything vertically.
- **Box-drawing and block characters must be drawn, not taken from the font.**
  They have to tile, and font glyphs are cut for the font's own advance and
  line metrics. Anything added to `BoxDrawing` needs a tiling assertion at
  several cell sizes, not just the one you developed against.
- **The GPU structs in `CellBuffers.swift` and the ones in `Shaders.swift` are
  kept in agreement by hand.** A mismatch is not a compile error, it is a frame
  of garbage, so `gpuStructsMatchTheShaderLayout` pins the sizes. Change one
  side and you must change the other.
- **Whether a glyph is a colour glyph depends on the font CoreText
  substituted**, not the one requested: a mono font has no emoji, so asking the
  requested font always says "grayscale" and emoji come out as black boxes.
  Inspect the line's runs.
- **Subpixel (LCD) antialiasing is off for atlas glyphs.** It bakes the
  display's pixel geometry and the background colour into the mask, which is
  wrong for a texture that gets tinted and composited later.
- **Blending is gamma-incorrect, deliberately**, because the attachment is a
  non-sRGB format. It makes text weight look normal, because it is what
  programs' colours and fonts are tuned against; linear-space blending is
  more correct and looks thinner.
  Both are defensible, so it will need to become a setting.
- **A cell seen for the first time counts as settled, not changed**, or the
  first paint of a screen flashes in its entirety and a row scrolling back into
  view flashes again. `RecencyTracker` tracks this per column; getting it wrong
  per *row* makes the whole screen glow.
- The recency diff is keyed on the render state's row id, not viewport
  position. That is why those ids exist: an effect follows its content as the
  screen scrolls instead of staying pinned to a screen row.
- **Instance bearings are measured from the cell's top-left.** A glyph's
  baseline-relative bearing is converted once, when it is appended; a solid
  rectangle is already in cell-top terms. Shifting one by the baseline lifts it
  half a row -- every cursor shape was drawn that way until a pixel test
  caught it.
- **A block cursor is opaque and redraws the glyph it covers on top**, in the
  cursor-text colour or the cell's background. Cell data does not outlive the
  traversal, so the glyph and background are captured during the cell pass.
  A cursor on a wide character's tail belongs to the head.
- **A row that has not changed keeps its instances** (`BuiltFrame`), so
  anything new a cell is drawn from must be compared there too, or the row
  keeps its old look until it is next written to. The renderer clears the
  dirty flags itself; a second `markClean()` after a draw only turns the
  reuse off. `docs/explainers/row-reuse.md`.
- **The cell pass touches only locals.** `appendCells` moves the instance
  arrays and the recency tracker out of `self` for the loop and back in a
  `defer`; reached through `self`, each append and read is an exclusivity
  check and a retain, per cell. Its other costs are kept out the same way:
  colours come from the style in one call, ASCII glyphs from a table rather
  than a hashed string, and the contrast maths from a table and a memo.
- A cell's colours are decided in a fixed order: role tint, inverse, search
  match, selection, faint, contrast. A tint applied after the selection
  repaints selected text; a role's glow is dropped on a search match, whose
  dark text it would wash out.
- Selection and cursor-text colours are renderer options, not terminal
  colours: libghostty-vt has no slot for them.
- **A surface is a function of pixel position alone.** Nothing in it may
  depend on time or content: the frame loop is demand-driven, and a surface
  that changed per frame would need frames of its own. It goes under
  backgrounds only; text is drawn over it untouched.
- **A magnified frame draws the surface twice** -- into the grid at native
  size and into the padding at target size -- so `SurfaceUniforms` maps each
  pass's pixels onto the final surface. Derive grain from that mapping, never
  from a pass's own coordinates, or it jumps at the grid's edge.
- Under an active surface, cells that kept the default background collapse in
  the vertex shader: the surface pass already painted them, and drawing them
  again evaluates the texture twice per pixel. The surface shader runs per
  pixel on every redraw, so price any change to it with `frame.draw.paper`.
- **Anything that depends only on the glyphs and the device belongs in
  `RenderResources`; anything per pane stays in `TerminalRenderer`.** Panes
  of one typography share resources, which is only safe because every draw
  rebuilds its instance buffers. A draw path that reused a previous frame's
  instances would draw glyphs another pane had evicted from the shared atlas.
- **Nothing a committed frame reads is written again until the GPU is done
  with it.** Frames are not waited for, so each takes its instance buffers
  from `FrameBufferPool` and the completion handler gives them back, and a
  full atlas starts again on new textures rather than packing over the old.
  One a single screen fills grows, and past the largest leaves glyphs blank:
  a frame that cannot be built freezes the pane.
  `FramesInFlightTests` holds the queue on an event to put two in flight.

## Working with the window

- **Key encoding goes through libghostty-vt, never a table here.** What a key
  produces depends on terminal modes — application cursor keys, the Kitty
  protocol, `modifyOtherKeys` — and only the terminal knows them. Re-sync the
  encoder on every keystroke: a program can change modes between one and the
  next.
- **A key's text is ghostty's `ghosttyCharacters`, not `characters`**
  (`KeyEncoder.text(of:)`). AppKit names an arrow or F-key with a
  private-use character (U+F700-U+F8FF); passed as text, every arrow
  encoded to nothing under the Kitty protocol, and Claude Code's menus
  would not move. A lone control character goes over as the key without
  Control. Legacy mode hides both mistakes: test a key with `CSI > 1 u`.
- **`ghostty_key_event_set_utf8` borrows its pointer, it does not copy.** The
  bytes must outlive the `encode` call. A buffer scoped to the setter dangles,
  and the symptom is oddly specific: every non-text key works and typed
  characters arrive as garbage.
- **Resizes reach the program through `ResizeCoalescer`**, never straight
  from `setFrameSize`: each one is a SIGWINCH and a full redraw by any
  full-screen program. A lone resize applies at once, a burst's newest one
  after 25ms, never more than 100ms behind; the drawable follows the frame
  at once regardless. A new font, scale or theme applies at once, because the
  cell changed. The timer runs in the common modes: a live window resize
  runs the event-tracking mode, where a default-mode timer never fires.
  A test that resizes must pump the run loop, not sleep, or nothing lands.
- **The frame loop is demand-driven**, not free-running. Draw when output
  arrived, when an effect is still animating, or when something structural
  changed. Anything that makes the loop unconditional is a battery regression.
- **With nothing to draw, the display link is paused**: a tick that only
  finds nothing to do still wakes the CPU 120 times a second. So a new reason
  to draw has to wake the loop, by setting `needsRedraw`; one that `tick()`
  would merely notice is a frozen pane. Something due at a time (a render
  hold running out) needs a timer. A test ticks the view itself and asserts
  `isFrameLoopAsleep` (`FrameLoopTests`). `docs/explainers/frame-loop.md`.
- **A fading glow draws thirty times a second, by a timer, and nothing else
  waits for that pace.** An agent's output never lets a glow finish, so a
  frame every beat for the fade alone was most of what its pane cost. One
  last frame is owed once it is over (`isGlowFading`).
- **Glyphs are rasterized at device pixels**, so a window moving between
  displays with different scale factors needs the font stack and renderer
  rebuilt, not a scaled bitmap.
- **`screencapture` needs Screen Recording permission** and silently returns
  just the wallpaper without it. Use `scry --capture` instead: the app draws
  itself through the renderer, which needs no permission and captures the
  surface rather than what is composited over it.
- Typed input goes to the pty and never to the terminal. Command-key
  combinations belong to the menu bar and must not be forwarded.
- **A `TerminalView` gets its glyphs from `SharedGlyphs.lookUp`**, never from
  a provider built for it alone: a private provider is a private 8 MiB atlas.
  The pool holds entries weakly, so a typography no pane uses is freed; the
  pane factory holds the current one so the next pane finds it.
- **`ghostty_mouse_encoder_setopt_from_terminal` does not set size**, and the
  header says so explicitly. Without `OPT_SIZE` every encode silently returns
  nothing, because the pixel-to-cell conversion divides by a zero cell size.
  Give the encoder the *magnified* geometry and raw surface pixels; it
  subtracts padding itself.
- **Selection goes through `SelectionGesture`, never reimplemented.** Click
  counting, word and line boundaries and drag semantics all live in
  libghostty-vt. Each gesture event type accepts a *different* option set and
  rejects the others outright: geometry is drag-only, and a release carries
  neither position nor geometry.
- **The gesture has no default repeat interval**, so with none set no press
  ever counts as a second click and a double click never selects a word. The
  platform owns that value (`NSEvent.doubleClickInterval`).
- **`setWritePTYHandler` is not optional.** Programs ask the terminal questions
  and block on the answer; without it the replies are generated and dropped.
- **Every key goes through `interpretKeyEvents`** (`TerminalView+TextInput`),
  or input methods, dead keys and dictation never see it. Decide after it
  returns: text committed during the key is what the key typed; a key spent
  composing sends nothing. Encoding still goes through libghostty-vt.
- **Find is fed inside the frame's one visit to the terminal**
  (`readTerminal`), so matches always agree with the output drawn. A search
  is only told the terminal changed when fed, and freeing one touches the
  terminal, so it too goes under the lock.
- **Link text is untrusted.** Only http(s), ftp, mailto and file open; a URL
  handed to an arbitrary scheme's app can make that app do things. A file
  that would run when opened -- an app, a script, an executable, a `.webloc`
  -- is shown in the Finder instead. Cmd-click is checked before a click goes
  to a program with mouse tracking on.
- **"Is a program running here?" is the tty's foreground process group**, not
  "is the cursor at a prompt": the latter needs shell integration.
- **A program with mouse tracking on owns the mouse**, wheel included. Only
  when it is off does a wheel mean scrollback — or, on the alternate screen,
  arrow keys, which is the convention pagers rely on. They are keys, so they
  go through the key encoder: a pager in application cursor mode hears
  `ESC O A`, the arrow its terminfo names.
- Bytes for a program are built under the terminal lock and sent after it.
- **An arrow in a menu is AppKit's name for the key** (U+F700-F703), never
  the character `↑`, which draws the same and answers to nothing.
  `theArrowShortcutsAnswerToTheArrowKeys` presses them.
- **Secure input is one counted switch for the whole login session.** Only
  `SecureInput` touches it, for the pane with the keyboard while its tty
  reads a password; `refreshSecureInput` needs no timer of its own.
- **Focus reports track the user, not the last report sent.** The state moves
  while mode 1004 is off, or a new program misses the first "lost" it is owed
  because the previous one heard "lost" before quitting.
- **`isVisibleToUser` still answers true during `resignFirstResponder`**: the
  window goes on naming the resigning view until the call returns. So
  `reportFocus` is told which way focus went. And removing the first responder
  from its window calls no `resignFirstResponder` at all, so
  `viewDidMoveToWindow` reports the loss too.
- **A program that turns on mode 1004 is told where focus is at once.**
  libghostty-vt reports no mode changes, so `TerminalSession` checks the mode
  after each batch of output, the only thing that can turn it on; a mode
  turned off and on within one read is not a new request. Each request has a
  number, and the view answers each once: its answer arrives by a main-actor
  hop, and a focus change in between has already told the program.

## Working with glyph providers

- **Glyphs reach the atlas through `GlyphProvider`.** `FontStack` (CoreText),
  `BitmapFont` (BDF) and `PixelizedFont` (thresholds another provider) all
  conform. The renderer needs a cell size and pixels; it must not learn where
  they came from.
- **Box drawing stays in the atlas, not in a provider.** It depends only on
  cell metrics, and every provider needs it to tile.
- **`pixelScale` must stay an integer.** The grid renders at native cell size
  into an offscreen texture and is magnified with nearest sampling; any
  non-integer factor resamples and destroys the thing pixel art is for.
- The tty and the terminal are told the *magnified* cell
  (`scaledCellSize`), the unit the mouse's pixel reports count in.
- **Convert points with the display's backing scale, never the font's.** They
  agree for an outline font rasterized for Retina, but a bitmap or pixelized
  provider rasterizes at 1x deliberately. Using the font's scale sized the
  window as if the display were 1x and doubled the grid.
- A bitmap font has one true size. Do not re-rasterize it for a different
  scale factor — that is exactly the blurry enlargement pixel art avoids.
- **Never trust CoreText's cascade for a private-use codepoint.** Prompt
  themes are built from them, drawn by symbol fonts the user installed. With
  no script, they are not what the cascade searches for: usually it hands
  them to LastResort (a "?" box), and sometimes to whatever defines them --
  STIX Two Math's math glyphs where a prompt meant a clock, STSong's empty
  glyph where it meant an Apple logo. Unless the primary font defines one,
  `FontStack` ranks the installed candidates itself: fixed pitch first, then
  how much of the surrounding block a font fills.
- **Never ask the font daemon about one codepoint.** A search is a round
  trip of about 13 ms while a frame is built, and a file of binary output
  is thousands of them: the window froze for as long as they took.
  `InstalledFonts` reads what every font covers once, on the first miss,
  and again only when a font is installed or removed.
- **A font made from a matching descriptor keeps the search's character
  set** and maps nothing else. Build candidates by name, or every one of them
  measures as proportional and the ranking silently degrades to alphabetical.
- Powerline separators (U+E0B0-E0BF) are drawn in `BoxDrawing`, not taken
  from a symbol font: a prompt expects each to meet its segments exactly,
  which is the same tiling problem as box drawing.

## Working with panes

- **The arrangement lives in the tree, not in nested views.** That is what
  makes closing a pane and collapsing its parent a value transform rather than
  view surgery. `PaneContainerView` turns a tree into frames and owns nothing
  about the arrangement itself.
- **Removing a pane replaces its parent split with the surviving sibling.**
  Leaving a one-child split behind fills the tree with degenerate nodes.
- **Directional focus is resolved geometrically.** Walking the tree is right
  about structure and wrong about the screen.
- **A divider addresses its split by index, never by an adjacent pane.** A leaf
  can sit under several splits on the same axis, so "the split that divides
  this pane horizontally" is ambiguous once the tree nests. `layout` numbers
  splits the same way `resizing(splitAt:to:)` walks them.
- `PaneContainerView.tree` re-lays out on assignment. A tree that is set but
  not reflected on screen is a trap, and the two silently disagree.
- Unfocused panes are dimmed with the view's `alphaValue`, which the renderer
  never sees — so a capture has to apply it separately or it disagrees with
  what is on screen.
- `contentResizeIncrements` only makes sense with one pane: a whole cell in one
  pane is not a whole cell in another.
- **A drag moves nothing until the drop** (`TabbedPaneHost+Drag`): every
  move is a resize and a full redraw by the programs in it. What it shows is
  `PaneDragOverlay`, Core Animation over live panes, never the frame loop.
- **A drag is followed by the host's event monitor, not the view pressed**:
  AppKit sends a hidden view no more of the mouse, and a drag can bring
  another tab forward.
- **A pane changes tab through `take` and `add`**, which clear its handlers
  and its companionship and keep its id. `docs/explainers/moving-panes.md`.
- **A directory bar takes its height from its pane**, in `layoutPanes`,
  rather than covering a row; rings and sprites follow the terminal's
  frame and sit below it. A click opens the Finder there and never types
  `cd`: the pane may be running anything.
- **A pane's status strip is Core Animation, not the frame loop.** The
  sweep and pulse run on the render server; driving them from the display
  link would make the loop unconditional while anything runs. It sits
  inside the focus border and under the ring, and shows the pane's mood,
  read from its attention on every change.
- The focus ring is an overlay, so it has to be re-raised after every layout:
  a split adds its pane above everything. It returns nil from `hitTest`, and a
  capture draws it separately for the same reason it applies pane alpha.

## Working with tabs

- **A tab's panes stay alive while it is hidden.** Switching back must find
  the splits, scrollback and running programs as they were; rebuilding them
  would be cheaper and wrong.
- **A tab closed behind the one in front leaves it in front**, and leaves
  the keyboard where it is: a program exiting in a background tab must not
  move the user.
- **Detach a tab's `onEmpty` before tearing it down**, or the container
  reports emptiness mid-teardown and the tab is closed twice.
- **A tab says how its agent stands, at rest too, and motion means one of
  two things**: an agent is working, or one wants the user. Everything
  else on the bar holds still. The timer behind it (`updateSpinner`) runs
  at 10 frames a second while something works, 4 while something only
  waits, and not at all otherwise; it draws nothing for a covered window.
  Under reduced motion the shapes and colours say it alone.
- **A lit tab (`tab-light`) is lit by its most pressing agent**, never by a
  command: a dev server would never go out. Working is the moving edge of
  the panel's lit rows (`RowWave`), at rest a short still light that stops
  before the name, and across the top before the creature. A reply not
  seen yet, a wait and a failure light the whole tab in that state's own
  colour, never the agent's; the wait breathes.
- **Each expanded tab keeps a line of a full sidebar** (`shownDetails`):
  the tab in front fills first, and one with no room says how much it has.
- **What is drawn on a tab stands off that tab** (`standing(_:on:by:)`):
  3:1 for a mark, 4.5:1 for a name on a light. A theme can keep a dark bar
  by day, when an agent's colour was chosen for the pale page.
- On a pixel-art bar the light, the creatures and the trail are laid on
  its lattice, in its pixel. Between two art pixels, neighbouring blocks
  both fill the one they share, and it shows as a stripe.
- **The bar is drawn, not built from controls.** A theme decides its placement,
  thickness, corner radius and indicator style, and a stack of NSButtons would
  make each of those a fight with a control's own idea of how it looks.
- **Everything the bar draws goes through `ChromePainter`.** It fills the
  same polygons smoothly or art pixel by art pixel, which is the only way a
  pixel-art bar stays pixel art: a direct CoreGraphics call bypasses the
  lattice and brings antialiasing back. A pixel-art bar renders into a 1x
  bitmap and is enlarged with nearest sampling.
- **Text is the exception: a pixel-art bar's words are not pixel art** unless
  the theme says `pixel-text`. The painter collects them in `DeferredText`
  and the bar replays them over the enlarged bitmap with a smooth painter.
  Aliased at 1x and doubled, a 12pt label was barely legible.
- A pixel-art text halo is copies one *point* out, not one art pixel: a
  glyph stroke is a point wide, and a copy further out reads as a second
  letter. A smooth one is a shadow at about half the glow's strength; at
  full strength it fills the letters' counters.
- The default inactive title colour is faded, so a test counting a bar's
  colours must give it an opaque one or count a blend it did not mean to.
- Tests of drawn chrome cannot compare against the theme's exact colours:
  colour management shifts them (pure blue reads back as 0.02, 0.20, 1.0).
  Count colours, or match loosely.
- **A tab's words live on its activity card, built only while open.**
  `refreshActivity` runs on every beat and attention change and must stay
  a no-op while the card is shut; anything it reads is program text and
  goes through `Untrusted.text`.
- **A sidebar's foot is "What's new", Help and Settings**, there at rest
  too: a present, a question mark and a gear, with no words to run out of
  room. The version is on the card, which names itself as it opens.
  Help opens the GitHub issues page and sends nothing with it: Scry has no
  telemetry. The "What's new" card is the newest section of
  `CHANGELOG.md`, which `bundle-app.sh` copies into Resources and
  `Changelog` parses; never a second list of what is new, so a release
  updates one file. Tabs lay out above the foot (`footerHeight`).
- **The bar's size is the user's by axis.** `tab-bar-width` and `tab-bar-height`
  are separate settings, and neither is a theme override: an override cannot
  know which way the theme points the bar, and a 260pt sidebar must not come
  back as a 260pt top bar. The drag moves the bar and writes the file only on
  release, and the size then comes back the way a hand edit would.
- **A bar's place is the user's too** (`tab-bar-position`), and
  `TabbedPaneHost.tabStyle` is the theme's bar put there
  (`TabBarStyle.placed(at:)`). Lay the bar out from it, never from
  `theme.tabs`: a sidebar's 220 points are not a height, and a bar across
  shows one line a tab.
- The edge is its own view, restacked over the panes on each layout, and a test
  finds it with `hitTest` rather than calling it: a view stacked above it would
  leave a seam that looks right and cannot be grabbed.
- `size` is the bar's thickness; `tabSize` is a vertical tab's height. Deriving
  the latter from the former gives 160pt-tall tabs on a wide sidebar.
- A vertical tab is as tall as the lines it shows now, never less than
  `tabSize`; the bar's width does not move, so nothing reflows. Its badge
  and spinner sit beside the title in a column every tab reserves, so
  titles do not jump sideways as a badge comes and goes.
- A tab's title drops `user@host:` only for this user on this machine
  (`TabDetails.title`); a remote host in a title is the point of it.
- Titles are polled, not pushed: a title arrives as an OSC the terminal absorbs
  silently, and a callback per change would fire on every prompt redraw in
  every pane.
- `window.apply(theme)` is what hands the chrome its theme. Renderer options
  are built separately, so forgetting it leaves a correctly coloured terminal
  inside a system-coloured tab bar.
- **The bar's thickness comes from the lines a theme asks for, not the ones
  that have something to say.** A status appearing or a directory leaving a
  git repo would otherwise resize the bar and reflow every pane's grid.
- A tab's directory prefers OSC 7 and falls back to the *foreground* process
  group's cwd (`tcgetpgrp`), not the shell's: while a program runs, the shell
  is not where the user is looking.
- **The branch is read from `.git/HEAD`, never by running git.** Details are
  gathered on the title timer for every tab; a subprocess per tab per beat is
  a fork storm. Worktrees and submodules point `.git` at a `gitdir:` file;
  follow it. `BranchCache` holds an answer for two seconds.
- Detail styles are resolved only for the lines in `tab { lines }`, and
  the directory's, which a tab's folder and rows are drawn in. Each is two
  cascade queries, and resolving all of them cost `theme.resolve` a third.
- **A tab at rest is one line**: a state mark, a mark per agent and a
  name -- the agent's task, the command, the folder (`TabDetails.title`).
  The rest is on the card the tab opens on hover. Rows under the name
  list subagents (OSC 7501 child records, `PaneAttention.subtasks`) while
  they run and panes an agent opened (`openedBy`); they grow the tab
  below its name, never the bar's width.
- **An expanded tab is one the user opened**, never one that opened
  itself. Its lines are the activity card's (`TabActivity.details`),
  gathered on the beat only for the tabs that are open; its hover card
  stays shut, since it would repeat them over the terminal.
- **Who opened a tab or split is the socket's peer, never the request**
  (`ControlCommands.opener`), as with authorization. A child tab goes
  after its opener's tab and siblings; the opener is weak, so closing it
  leaves plain tabs.
- `tabbar { marks: pixel }` is pixel art for marks alone: two-point art
  pixels snapped to device pixels, on a smooth bar.

## Working with attention

- **Terminal callbacks share one userdata pointer.** `Terminal` sets it once,
  to a box holding every handler. Setting `OPT_USERDATA` anywhere else breaks
  the write-pty handler along with the events.
- **Events fire inside `vt_write`, under the session's terminal lock, on the
  pty read queue.** Handlers only record. `TerminalSession` buffers events and
  hands them over after the lock is released; the view hops to the main actor
  once per batch.
- **Do not deliver attention through the frame loop.** A hidden tab's views
  stay alive, but nothing guarantees their display link fires, and background
  tabs are the case attention exists for. Events are pushed; only "a pane
  printed something" is polled, on the title timer's beat.
- **"Visible" means key window, active app, and first responder.** A pane
  marks itself seen when it becomes first responder in a key window, and the
  window marks its focused pane seen when the window or app comes back.
- `PaneAttention` follows the OSC 7501 record rules in `terminal.h`: a report
  replaces its record, `clear` removes a subtree, a new prompt ends `working`
  and `blocked`, `done` and `error` stay until seen. Change the rules there,
  with a test, not in the view.
- **Program text is untrusted.** Anything shown outside the grid goes through
  `Untrusted.text` first: no control or format characters (bidi overrides
  live there), a length cap. Alerts are rate-limited per pane.
- **Never touch `UNUserNotificationCenter` outside an app bundle.**
  `current()` raises an exception in a bare executable, which is how tests
  and `swift run` start. `DesktopNotifier.system()` is nil there, and tests
  give the notifier a recorder.
- A desktop notice goes out for what `raised` already says is worth more
  than a badge, which `PaneAttention` rate-limits, plus an agent's turn
  ending unseen (`hasUnseenReply`), once per turn. Do not post on
  `level` changes: activity and finished commands would bury the
  notices that matter.
- Permission is asked for with the first notice, not at launch.

- **Particles are bursts with lifetimes, never ambient.** An emitter that
  never dies would make the frame loop unconditional. Motion is computed in
  the vertex shader from birth values; bursts start at the cursor asked of
  the terminal, since a hidden pane draws no frames to remember it from.
- **The particle fragment shader is premultiplied, and the pipeline blends
  `one, oneMinusSourceAlpha`.** That is what lets normal and additive
  particles share one draw: an additive one reports zero coverage. Do not
  move particles onto the shared source-alpha pipeline.
- A pixel-art particle evaluates its shape in screen space at the centre of
  its art pixel, on a lattice anchored to the target, not the particle. Snap
  the quad instead and two particles' blocks interleave; rotate the quad and
  the blocks rotate with it.
- `success` and `failure` fire only on a known exit status. A shell that
  reports none would otherwise celebrate every command.

## Working with agents

- **An agent's turn outranks "a command is running".** Claude Code is one
  command for a whole session; under shell integration alone it reads as
  working from start to quit. `PaneAttention.agent` decides the mood once
  an agent has shown itself, and ends with the command, a prompt or a title
  no agent shows.
- **Claude Code notifies and reports progress only to terminals it knows by
  `TERM_PROGRAM`** -- iTerm2, kitty, Ghostty, Apple Terminal. Do not claim
  to be one of them to get the signals: the title reaches every terminal,
  and `docs/agents.md` records what each agent puts there.
- Claude's resting title (`✳`) is the same for "replied" and "showing a
  permission dialog". A bell or notification mid-turn is what tells them
  apart, and a later spinner, not the title going quiet, ends the wait.
- **A report outranks a title.** Once a pane's agent has sent OSC 7501, its
  title is not read. That is why Codex's `notify` must not call
  `scry-status`: it reports only the end of a turn, and the spinner
  would never be read again.
- Hooks run with their output captured, so `scry-status` writes to
  `/dev/tty`. Claude's own hook-output `terminalSequence` allows OSC
  0/1/2/9/99/777 and BEL only; 7501 cannot go that way.
- A pacing sprite paces only while there is work. Pacing in every looping
  mood made a waiting kitten glide about sitting down. Running to its home
  plays the working animation, and the mood's act starts on arrival.

## Working with themes

- **With no theme chosen, the app loads `themes/scry.css`**, in
  `Effective`. `ResolvedTheme.defaults` is the fallback for a missing
  themes folder, not a look anyone should see.
- **With no `appearance` chosen, it shows the night half**, whatever macOS
  is in (`AppearanceChoice.standard`). Following macOS is `system`, and is
  asked for.
- **`TTYTheme` depends on nothing.** A theme is a document; keeping it free of
  Metal, CoreText and AppKit means a settings UI or a linter can parse one
  without a graphics stack. `ThemeBridge` in `TTYApp` is the only place that
  knows both sides.
- **Colours go on the terminal, not the renderer.** That is what makes a theme
  change what "red" means rather than overriding what a program chose.
- **A role's tint applies only where the program left the colour undecided.**
  Overriding an explicit colour breaks every tool that colours its own output.
- **Watching a file means re-arming it.** Editors save atomically — write a
  temp file, rename it over the original — which leaves the watched descriptor
  on an inode nothing will write to again. Without a re-arm the watch goes
  silent after the *first* save, so hot reload appears not to work at all.
- A file caught mid-save is usually invalid. Debounce, and keep the last good
  version on a parse failure rather than applying nothing.
- `GhosttyCell` is a packed `uint64_t`, not a handle. Reading it into an
  optional silently yields nothing and every cell reads as plain output.
- **Every theme is a day and a night in one file**: `light-dark()` for the
  `:root` colours, and one `@media (prefers-color-scheme: …)` block at the
  end for what else the page changes. `<name>-day` and `<name>-night` are
  names for a half (`ThemeCatalog.choice`), not files.
  `everyThemeHasADayAndANight` fails for a theme with only one.
- **A `:root` variable's day colour recolours the chrome too.**
  A dark bar on a day page keeps its lit colours only by naming them outright.
- A pale page turns off everything that adds light: `particles { blend: add }`
  clips to white and vanishes, and a recency glow reads as a smudge. A particle
  coloured for a light page can do the same on a dark one, so check both.
- Thin strokes look washed out as light text on dark. Courier New is fine on the day
  scriptorium's paper and faint on its night sheet, which is why that one
  uses Courier.

## Working with stylesheets

- **`ThemeVocabulary` is the only list of properties.** Validation and
  resolution both read it, and `everyPropertyInTheVocabularyIsReadByTheResolver`
  fails for a property that parses and then does nothing. Add the property to
  the table, read it in `Resolution`, and wire it to something that draws.
- `pane` matches a focused pane too, as in CSS. A theme that dims panes has to
  give `pane:focused` its own opacity.
- **The appearance is settled when a `Cascade` is built** and nothing past
  it knows of day or night. Whatever loads a theme for the window passes
  `Effective.appearance`; the parameter's default is dark, so leaving it
  out shows the night page by day. A check of a theme covers both halves
  through `counterpart`. A rule's theme takes the window's page
  (`ResolvedTheme.page`), not macOS's: the window may have only one.
- **Command-line flags are a sheet, not sentinel values**: `ThemeOverrides`
  becomes `!important` declarations from `<command line>`. A new flag goes
  there, so it survives a hot reload and shows in diagnostics.
- The selector type is `StyleSelector` because `Selector` is an Objective-C
  type, and the name becomes ambiguous in any file that imports AppKit.
- **The resolver records which properties it reads only for the test that
  asks.** Building a string per read cost more than everything else in
  resolving a theme put together.
- **The cascade resolves every declaration's `var()`s once, when it is
  built.** Variables are global, so per-style resolution repeated the same
  work for every element and state; adding three states pushed
  `theme.resolve` over its tolerance until it moved.
- A watched theme is every file in its cascade. Imports change on reload, so
  the watch set is reconciled after each successful load.

## Working with sprites

- **A sprite schedules its own redraw, and only for a change.**
  `SpritePlayer.nextChange` says when the frame next changes, or nil; the
  view sleeps until then. A looping act ticks, a resting one wakes once per
  play, a held frame runs nothing. Never drive sprites from the frame loop
  or a free-running timer.
- A sprite out of sight runs no timer: `isHiddenOrHasHiddenAncestor` covers
  a background tab's panes, and `viewDidUnhide` restarts it. Tab sprites
  live in the bar and keep running for background tabs -- that is what a
  tracker is for -- but only while their tab is acting something out.
- Sprites are AppKit overlays, never renderer passes, so capture composites
  them like the rings: pane and window sprites explicitly, tab sprites with
  the bar they live in.
- `PaneAttention.mood` is not `level`. A level is an alert and ignores what
  the user was looking at; a mood reacts to every command, seen or not.
  `lastExitCode` exists for it.
- Rows in a `.sprite` file are indented for reading, so leading spaces are
  not pixels; a clear pixel at a row's start is `.`.
- **An animation's size is its first frame's**: widest row, row count. A
  later frame drawn wider is clipped without a word -- the dragon's fire was, until
  its first frame was padded. Look at a sprite with `ttysprite` before
  shipping it; a test cannot tell a dragon from a lizard.
- A shipped theme's sprites are checked by
  `everyShippedThemesSpritesExistAndHaveTheirAnimations`: a missing file or
  an animation the sheet lacks otherwise draws nothing and says nothing.
- **The shipped sprites are generated**: `scripts/sprites/<name>.py` draws
  each with `pixel.py` and writes its `.sprite`. Edit the script and rerun
  it; a hand edit to the output is lost on the next run. Parts thinner than
  three pixels are painted without an outline -- an outline would be all
  of them -- and a dark theme's sprite takes a neon `rim` instead of a dark
  outline, which vanishes against its background.
- **The house style is flat** (`pixel.FLAT`): `paint` gives a shape four
  tones, no dither and no texture, and outlines it in a dark shade of its
  own colour. Five-step shading and feather noise read as mud at thirty
  pixels. Turning it off brings every script's full ramps back.
- **Sprites are bold**: `write(bold=)` wraps every frame in a solid outer
  outline, which with each part's own dark edge makes the silhouette thick.
  It wraps only the creature -- the largest shape and any nearly as big --
  because a ring round a letter, a puff or a tongue of fire turns it into
  a blob. On a dark page the ring is a deep tint, not black.
- **Every mood throws something**, from the shared presets in `fx.py`
  (sparkle, confetti, hearts, steam, smoke, dust, drizzle, ripple, bubbles,
  embers): a ripple for waiting, confetti or hearts for done, smoke or rain
  for failed, a trail or dust while working. Particle shapes include
  `star`, `heart`, `ring` and `dot`, and `sway` makes smoke and hearts drift.
- **The dragon, owl and cyber-cat are drawn by hand** as pixel maps
  (`art.py`), animated by stamping parts -- eyes, wings, legs, a mouth --
  over a base. Below thirty pixels a face is single pixels, which shapes
  from ellipses put wherever the arithmetic lands. A part repaints what it
  covers; `_` clears to transparent and leaves a hole in a face, so an eye
  that closes paints skin, not `_`.
- **A palette change in a shared module means rerunning everything that
  imports it.** `knit.py` takes cozy's pinks from `cozy.py`, so a change to
  `cozy.py` means rerunning both, or the blanket's hearts and paw drift from
  the cats'.
- Shipped sprites are drawn at `scale: 1`, unless one has to fit a theme's
  `padding` (cozy's mug is at 0.5). Detail comes from more pixels, not
  bigger ones; `scale` stays the knob for a user who wants them larger.
- **Draw with `pixelSize`, never `style.scale`.** The scale is rounded to
  whole device pixels -- that is what keeps pixel art crisp, not whole
  points -- and shrunk until the sprite fits its view. A tab is only so
  tall; at `sprite-scale: 2` the dragon would otherwise be cut off.
- `sprite-scale` multiplies each sprite's `scale` at resolution, so a
  theme's sprites keep their sizes relative to each other.
- **Particles are bursts a frame throws**, by an `emit` line, once each time
  the frame is shown. `SpriteParticles` (in `TTYTheme`, so `ttysprite`
  shares it) computes a particle from its seed and age; nothing is stepped.
  A burst keeps the anchor it was thrown from, so a pacing sprite leaves its
  particles behind. The view ticks at `particleTick` only while one lives.
- A pane sprite sits a point from its pane's top, and its view clips there:
  particles thrown upward vanish at once. Aim them sideways, or let them
  hop and fall. The dragon is mirrored to face into its tab for the same
  reason -- fire to the right would leave the tab.
- **Under `pixel.zoom`, `put` and `dots` take design coordinates** and fill
  the block a design pixel covers. A loop over a mask or `c.pixels` holds
  canvas pixels already and must use `native`, or every pixel is zoomed a
  second time: the ghost grew streaks to its right that way.
- **Faces and marks go in native pixels under a fractional zoom.** A
  one-pixel eye zoomed by 1.4 is a lopsided block and a closed eye a
  scowl; `cozy.anchor` and `glyph` place hand-made pixel offsets round a
  zoomed point instead. Shapes zoom well, single pixels do not.
- A pane sprite must fit the theme's `padding`, or it covers the first row
  of text, and `padding` is device pixels while `inset` is points. Cozy's mug
  is 30 device pixels tall at `scale: 0.5`, and with a padding of 18 only its
  saucer reaches the first row, beside the last column.
- A sprite drawn facing one way and mirrored needs `light_from_right()`
  first, or it ends up lit from the top right.
- **A night sheet is the same drawing with another palette.** Write it again
  from the same `ANIMATIONS` with `recolor=lit_by(...)`, which leaves the frames
  alone, so the two cannot drift. `keep` what makes its own light. Mapping an
  outline to a bright `edges` colour also lines the inside of a face, since
  one colour is both: the owl wore spectacles until its edge was muted.
- **A sprite takes a click only on itself.** It covers its whole region,
  so `hitTest` answers for `spriteFrame()` alone and passes the rest
  through; and only while something is drawn -- cyberpunk's tab ghost
  spoke while invisible until `visibleFrame` checked for a player.
- **Speech is presets, not generation.** `SpriteSpeech` picks a line for
  the mood and fills `{facts}`; a line naming a fact that is unknown is not
  eligible. Facts are gathered on the click (`TabDetails.facts`) and are
  program text, so they go through `Untrusted.text`.
- The cloud is one view per window, owned by `TabbedPaneHost` and kept
  over everything, so a tab's sprite can speak past its tab. Its pixel art
  is rasterized by sampling art-pixel centres itself: an aliased
  CoreGraphics fill swelled the puffs into one blob and flattened the bumps.
- A shell sends the running command in OSC 133;C as `cmdline_url`; one that
  does not leaves `{command}` unknown, so keep a line per mood that names
  none, or only `{elapsed}`.
- A theme variant is an `@import` and the rules that differ. Sprite sources
  resolve against the file that declared them, so a variant in the same
  folder can name `sprites/…` like its base.

## Working with ornaments

- **An ornament is a `.sprite` file of named parts**, read by the same
  parser and previewed by the same `ttysprite`. Each animation keeps its own
  size for this: a corner, an edge tile and a clasp are not one size.
- **The shipped frames are trim**: flat stripes from `trim.py`, a few
  points thick, with at most a small mark at each corner. Keep them that
  way; a frame is the loudest thing in a window. A flat mark may be turned
  to fit each corner, since it has no light to get wrong; the rules below
  about painting corners and tiles are for shaded ornaments.
- **Ornaments decorate; they never cover.** The window lays out inside the
  frame's edge thickness, a divider grows to its rod and the tab gap to its
  separator. Keep a frame's corners inside its band too: just past it is a
  pane's corner, which is where a pane's sprite sits -- the neon brackets
  hid the drone until they were cut back.
- **Paint every corner where it sits; never mirror one.** Geometry mirrors,
  light does not, and a mirrored corner is lit from the wrong side.
- **Build a tile three long and keep the middle** (`pixel.tile`). Shading
  reads a shape's outline, so a tile drawn alone shades its cut ends as
  edges and every join shows.
- In a pixel-art tab bar an ornament pixel is whole points, because the bar
  paints at one bitmap pixel per point; elsewhere, whole device pixels.
- Dividers draw their own colour and ornament rather than holding a layer
  colour, which is also what lets a capture composite them.
- `everyShippedThemesOrnamentsExistAndHaveTheirParts` checks a shipped
  theme's ornaments: a frame needs four edges, a rule both directions.

## Working with icons

- **A theme's icon sheet redraws the app's small drawings by part name**
  (`IconPart`): the side panel's pictures, the commit graph's nodes, CI
  marks and the tab bar's pixel marks. A part it lacks is the built-in;
  every drawing site asks `ThemeIcons` first and falls back.
- **A part is drawn from its keys, not a rasterized image.** Some keys
  have a role the app colours -- a server's lights, a commit's body, a
  mark's tones -- so the theme's chest keeps its gold and its lock still
  says the container's state. `SpriteSheet` keeps each frame's rows and
  the palette for this.
- **A part is no larger than its room** (`IconPart.maxSize`): a commit's
  node sits in a seven-pixel lane, a tab's mark in a column every tab
  reserves. A larger one is drawn as built in, and
  `everyShippedThemesIconsExistAndFit` fails for a shipped one.
- **The user's status symbols go over a sheet's marks** (`StatusSymbols`,
  `status-symbols`), in `ThemeIcons` and nowhere else, so every surface
  shows the same set. Build icons with `ThemeIcons(theme)`: from the path
  alone, the set is lost. A new set fits five pixels, tells its states
  apart without colour, and its frames divide the spinner's 24 steps.
- **The sheets are generated** by `scripts/sprites/icons_<theme>.py`
  through `icons.py`, which writes role keys as their letters; `pixel.write`
  assigns keys by colour and would scramble them. A night sheet is the
  day's drawing recoloured, roles untouched.
- A drawing site keeps its built-in's layout column (a job's name, a
  container's), so a sheet's drawing a pixel wider does not move text.

## Working with the changes panel

- **It is one panel with two views**: the tree (`DirectoryView`, embedded
  in `ChangesView`) and the map. The tree is the disk -- the repository
  when the pane is in one, else the pane's folder -- with git's changes
  laid over it. Do not grow a second panel that shows the same files.
- **It reads the repository, never an agent.** That is what makes it work
  for every harness with no setup; which agent made a change is a separate
  question, and needs the agent.
- **Git runs only while the panel is open, after the tree changes**, one
  run at a time and at most every 0.75s, off the main thread. Never on a
  timer, and never per pane.
- **The repository is untrusted**: whatever folder a pane is in. Every git
  run turns off `core.fsmonitor`, external diffs and textconv on the
  command line, and passes `--no-optional-locks`. A new git invocation
  gets the same treatment, through `GitChanges.run`, which also turns off
  signature programs and lazy fetches (`mayFetch` is for making a job's
  worktree only) and pins how a diff is written against the user's config.
- **Cut git's output at the byte** (`gitLines`): `\r\n` is one `Character`,
  so splitting at `"\n"` runs a Windows file's lines together.
- **FSEvents reports real paths.** Compare against a root resolved with
  `realpath`, not one Foundation standardized: `/private/tmp` becomes
  `/tmp` and nothing matches.
- The first snapshot of a repository is settled, not changed, like a
  first-seen cell: no glow, no burst.
- **The panel opens for an agent in any pane of the tab, not the focused
  one**: a file opened from it moves focus to a split, and the panel
  would close under the click. It takes its room from the panes; only a
  panel opened by hand grows the window, and only that growth is given
  back.
- Sprites are off unless the `sprites` setting is on: `AppDelegate.shown`
  strips them from every theme the windows get, rule themes included.

## Working with the panel's tree

- **Folders are keyed by their real path.** FSEvents reports
  `/private/tmp`, not `/tmp`; a tree keyed by the pane's spelling never
  hears a change. The controller resolves the root with `realpath` once.
- **A folder is read when opened and re-read only when FSEvents names
  it**, off the main thread: drawing never touches the disk, and a slow
  mount never stalls typing. The watch is folder-level, not per file:
  the viewer shows names, and a write in place changes none.
- It types into the pane only from its context menu, quoted, with no
  return, and refuses a path with a control character, as the diff does.
- **A change opens the folders above it, except one the user closed**
  (`DirectoryTree.reveal`, `closedByUser`). A new file can be newer than
  its folder's listing, so revealing re-reads a folder that lacks the
  next step to it rather than wait for FSEvents. A deleted file is listed
  as a ghost in its folder until committed.
- **A write is an agent's only when the agent reported it (`scry-ctl
  wrote`), or exactly one agent was working in its checkout** as the
  snapshot landed (`AgentTrails.author`), counting
  every window and a turn ended in the last three seconds, since git runs
  behind the writes. Two at once, or none, and it lights in the accent: a
  guessed colour sends the user to the wrong tab.
- **An agent is one `AgentMark` everywhere**: its colour and its creature,
  or a square under `agent-marks = squares`. Its colours are never the
  theme's yellow, green or red, which mean waiting, done and failed
  (`noAgentWearsAStatesColour`), so a new one is a blend of the others.
- **A trail (`ActivityTrail`) is time, never effort**: how much of each
  minute the agent worked and waited, fed with `PaneJournal`. Change its
  rules there, with a test.
- **An agent's colour belongs to the agent, not its kind**
  (`AgentRoster`), so two Claude sessions are told apart; the lowest free
  colour goes first, and a serial that is never reused keeps a gone
  agent's writes out of its successor's colour.
- The agent's mark and its path show only mid-turn (working or waiting).
  At rest the tree is plain; how a resting agent stands is its tab's to say.

## Working with worktrees

- **Which checkout a pane is in is `Checkouts`, never a path prefix.**
  Agents keep worktrees inside the repository, and a prefix test put each
  one's agent in the main checkout as well. It reads git's files; never
  run git for it, since every pane asks on the beat.
- **While an agent runs, the pane is where its process is**
  (`TerminalView.currentDirectory`), not where the shell last said: an
  agent enters a worktree without the shell hearing of it.
- **`AgentWork` is one for the app**, not per window: the agents that
  collide need not share one. Its git runs are cued by HEAD, a new
  contested file or a turn, never a timer.
- **A contested file is amber until it is committed**, not for as long as
  a glow. With no report and two agents working, the write is nobody's and
  contests nothing; the marks say only that they share the checkout.
- **Scry shows worktrees and makes none.** Creating and removing them is
  git's, through the user or their agent. Scheduled jobs are the exception
  and keep their own.

## Working with history

- **History reads git only while its section is open**, and again only
  when HEAD or the branch moves; the Changes snapshot is its cue and its
  source of uncommitted counts. Never poll `git log`, never per pane.
- **A commit's lines in the editor come from blame on the file as it is
  now** (`GitChanges.lines(introducedBy:)`), never from the commit's own
  hunks, whose line numbers are the file as it was.
- A hash is the only thing from a commit that goes on a command line
  (`GitChanges.isCommitHash`); everything else in a commit is program text
  and goes through `Untrusted.text`.
- The first parent stays in its commit's lane (`CommitGraph`), and lines
  heading for one commit meet there.

## Working with the editor

- **An editor is a leaf of the pane tree, never a second window or panel**
  (`PaneContainerView.editors`). `focusedView` stays the last terminal
  while one has focus, so splits, titles and "the pane the user means"
  keep working; `focusedResponder` is what takes the keyboard back.
- **The file on disk is the truth.** A clean buffer follows it at once; a
  buffer with edits is never replaced without asking. Compare bytes with
  what was last read or written, or a save of ours comes back as a change.
- **Save in place, in the file's own encoding, line endings and BOM**
  (`TextFile`). A rename would drop an executable's mode bit, and a
  normalized file rewrites every line of the diff a reviewer reads.
- **The Markdown source is the document; the formatted view never edits
  itself.** `FormattedMarkdown` traces every visible character to the
  source; an edit there becomes a source edit through the source text
  view (one undo stack), and the formatted text is rebuilt from it. What
  the formatting draws -- a bullet, a checkbox, the gap between blocks --
  has no source and refuses an edit rather than guess. Only an input
  method's marked text lives in the view, until it commits.
- Markdown opens formatted. It loads nothing remote: images are named,
  never fetched, and a link follows only on Command-click, through the
  editor or `Links.isSafeToOpen`.
- **A changed file shows its change**: `GitChanges.change(ofFile:)`,
  off the main thread, after each load, reload and save, tints the
  changed lines and marks the gutter. A click in the changes panel opens
  the file at its first change; only a deleted or binary file falls back
  to a diff in a split.
- Colour is temporary attributes on the layout manager, so it never
  reaches the undo stack or the file. TextKit 1, for that and the ruler.
- **The gutter floats over the clip view as a content inset.** A text view
  that does not wrap must not autoresize to the clip view, starts scrolled
  to `-contentInsets.left`, and the gutter changes width only outside
  drawing, followed by `tile()`; otherwise code slides under the numbers.
- Sessions save terminals only; a tab left with nothing but editors is not
  saved. Every close -- pane, tab, window, quit -- asks about unsaved files
  first (`UnsavedEdits`).

## Working with recaps

- **`PaneJournal` is value logic fed every attention change**, through
  `TerminalView.attentionMoved`. Change its rules there, with a test.
- "Seen" is when the user stopped looking (`reportFocus(false)`), not when
  they started; otherwise watching a pane for ten minutes and glancing away
  recaps all ten.
- Written files are watched only while an agent is in the pane, rooted at
  its repository, never the home folder or `/`.
- The card is for the moment of coming back: it goes at the first key, a
  click or after 12 s. Everything on it is program text and goes through
  `Untrusted.text`.

## Working with the side panel's integrations

- **A section with nothing to say is not drawn, and a collapsed one stops
  its source.** `PanelBody.isActive` (panel on screen) allows cheap
  detection; `isExpanded` (section open) is the only time a body polls or
  streams. CI is the one exception, and a narrow one: a new commit or a
  push is asked about once with the panel shut, and a running build every
  30 seconds, for the directory bar's mark and the failure notice.
- **A background loop ends with its owner.** A `Poller` sleeping in its
  actor keeps the actor alive, so its fetch returns nil once the view that
  owns it is gone, which ends the loop; the containers monitor checks its
  weak owner on every pass. Without that, a closed window's sources poll
  for the rest of the process.
- **Read a pane's screen only after it printed** (`outputGeneration`).
  Reading every cell of every pane each second was most of what an idle
  window spent (5-8% CPU in a debug build, down to under 1%).
- **One `PollSchedule`, no timers of a source's own.** Servers'
  `Retry-After` and rate-limit resets override it; errors back off.
- **A token goes only to its own host.** `Credentials` asks `gh`/`glab`
  for the remote's exact host, never reuses one host's token for another,
  and `URLSessionTransport` refuses a redirect to another host, which
  would carry the `Authorization` header with it.
- **Nothing is probed.** A self-hosted forge is told by the repository's
  CI file; a port is never sent a request to see whether it speaks HTTP.
- **Everything a service or program says is untrusted.** Names go through
  `Untrusted.text`; a link from an API opens only on the forge's own host
  (`forgeURL`); a printed URL is taken only for a loopback host and a
  port the pane itself holds; an id or container name is typed into a
  shell only when it is digits or a name Docker would accept.
- **Commands go into a split, typed** (`TerminalWindow.run`), so it is
  plain what ran: CI logs and reruns through the forge's CLI, container
  logs and shells through the engine's. Anything that changes something
  -- a rerun, stop, remove, prune -- is confirmed first.
- **macOS withholds another process's environment**, even the same
  user's: `KERN_PROCARGS2` returns the arguments alone. A dev server's port
  comes from its command line, its output and its socket.
- **Compare paths standardized.** A repository found from `/tmp/x` and a
  pane reporting `/private/tmp/x` are the same folder; `CIView.mood` and
  `ContainersView` standardize both sides.
- **A section as a pane is the section, moved** (`SectionPane`), never a
  second view over a second source. It is open for as long as its tab is in
  front, panel or no panel, so ask `syncSections`, not `showsChanges`,
  whether something runs.
- **A section's pane is a leaf that is neither a terminal nor a file.** It
  never has the keyboard or keeps a tab open: count panes with `paneCount`,
  pick one to focus with `neighbour(of:_:)`, and send sections back to the
  panel before a tab goes.
- **The dashboard tab is a tab with no panes** (`Tab.panes == nil`),
  whose content is the window's own side panel laid out wide -- never a
  second set of section views, which would poll everything twice. Code
  that walks tabs for terminals uses `compactMap(\.panes)` or
  `panes(atTab:)`; code that needs "the pane the user means" uses
  `homePanes`, the tab the dashboard was opened from.

## Working with scheduled jobs

- **They are experimental, off unless `scheduled-jobs` is on**
  (`AppDelegate.applyScheduledJobs`). Every surface shows jobs only from a
  running scheduler, so a new one takes `window.scheduler` and needs no
  check of its own; a new menu command takes `MainMenu.jobsTag`.

- **A job is a file, `<config>/jobs/<name>.md`**, and the sheet is an
  editor of it, as the settings window is of the config. The scheduler
  reads the folder back on every change; a file that does not parse is
  shown with why, never dropped.
- **One wall-clock timer, armed for the earliest next run; never a
  per-minute poll.** Re-arm it on wake, a clock change and a time-zone
  change: ordinary timers run on a clock that stops in sleep, and a local
  "9:00" moves with the zone.
- **Decisions live in `JobPlanner`, not in the scheduler.** Catch-up
  (the latest missed time, once, up to a week back), skipping while the
  last run is live, and a new or unpaused job running nothing past are
  value logic with tests. Change the rules there.
- **A run is a tab, never a headless process.** It types the agent's
  command into a new tab's shell behind the one in front, so its state is
  the tab's and the user can answer or continue it. The prompt goes to a
  file created 0600 in a 0700 folder, never tightened after, and the
  command reads it with `"$(cat …)"` after `--` (joined with `=` for
  Gemini CLI): a prompt that is a Markdown list starts with `-`.
- **A job runs on its schedule only if its file is the approved one**: a
  SHA-256 of its bytes, kept with the ledger, never in the jobs folder,
  which an agent in a pane can write. The sheet's save, Approve and Run
  Now approve; pausing carries an approval only when the bytes it changed
  were approved. A mismatch is recorded, not run, and told once per change.
  It raises the bar; it is no boundary against code running as the user.
- **Type a run's command only at a prompt** (`send(afterPrompt:)`): with
  shell integration, the input mark (OSC 133;B); without, output gone
  quiet; ten seconds at most. Sooner, a startup question swallows it.
- **A run with no agent 75 s after its tab opened, or whose command ended
  with none, is stopped** (`RunRules`), never left working: a working run
  skips every later time while its tab is open.
- **A new run closes earlier runs' tabs that finished and nobody typed
  into** (`userInputCount`, from the key, paste and text-input paths only),
  without a close question. A closed run's worktree is removed only if
  clean -- ignored files count, unless they are caches (`RunWorktree.isClean`)
  -- and its HEAD is its base or on a branch, through `GitChanges.run`
  off the main thread; otherwise it is kept and its path shown.
  `git worktree prune` removes no folder.
- **The scheduler runs only in the app's own session**, the same test as
  saving the session: never in a capture, a test or `swift run` with a
  command, where a firing job would start an agent nobody asked for.
- **The sidebar lists jobs from the ledger** (`TabbedPaneHost.scheduledJobs`),
  never through `runs(of:)`, which may refresh runs: it is rebuilt every
  beat. A click goes to a live run's tab, else the job in the panel.
- "Is a run's tab open" is whether its pane has a `TabbedPaneHost`
  above it (`JobScheduler.isOpen`). A closed tab's container keeps its
  panes, so a superview check says yes.
- **A run-once job is a date (`once:`), never a cron line.** A cron line
  has no year: a time already past fired next year, and a missed one a
  year late. It pauses once its run's tab opens, not before: a run that
  fails its check leaves it for Run Now. Old `repeats: false` files are
  rewritten to `once:` once, or their moment moves on every reload.
- **A worktree goes inside the job's folder** (`.scry/worktrees`), so the
  folder's Claude Code trust covers it; anywhere else the trust question
  stalls an unattended run. It is kept out of `git status` by
  `.git/info/exclude`, never by a `.gitignore` the user would commit.
  Scry makes it before typing, so the command is only `cd <tree> && …`.
- **A job file that does not parse keeps its history**: `reload` keeps the
  ledger for problem files too. Without that, a save caught halfway wiped
  the job's runs and the time to catch up from.
- **Scry never signs an agent in.** It asks the CLI (`claude auth status`)
  before a run, off the main thread, through the user's login shell from a
  minimal environment: a key or config the startup files set must count,
  as it will for the run. `BoundedCommand` bounds the read itself and kills
  the process group; a grandchild holding the pipe outlived a watchdog. It
  types the CLI's own sign-in into a tab for the user. Never read a
  credentials file or the keychain, never pass a token on, never log the
  environment.
- Agent flags other than Claude Code's are from documentation, not a
  checked CLI. Check one with `--help` before changing what it maps to,
  and `Agent.checkedForRun` stays false until `may: run` has been tried.

## Working with the command palette

- **The palette lists the menu bar, not a list of its own.** A command
  added to a menu is in the palette with its title and shortcut; one the
  menu would grey out is left out, because `update()` validates against
  the focused pane. Build the list before the palette takes focus.
- A command runs after the palette has closed and focus is back on the
  pane, on the next turn of the run loop. Run it sooner and Copy, Find and
  the rest travel the responder chain from the palette's field.
- Themes are chosen through `SettingsModel`, so the file says what is on
  screen, like every other change made in a window.

## Working with sessions

- **A saved session is a `SessionArchive`, a plain value**: windows of tabs
  of `SplitTree<Pane>`. Panes save and restore through `SplitTree.map`, so a
  saved layout and a live one share one shape. Test against the value, not
  a window.
- History goes into a restored terminal *before* its handlers are set
  (`TerminalSession(history:)`): written after, a query in it would be
  answered to the new shell.
- The formatter reads only the active screen. Under a full-screen program
  `primaryScreenHistory` copies the terminal through a snapshot and leaves
  the alternate screen in the copy; never in the live terminal.
- Only the app saves a session, and not when launched with a command or
  arranged by flags; a capture restores but never saves. Otherwise a
  `swift run` or a test would save over the user's session.
- Quitting with no windows clears the session: the user closed them.
- **A save while the app runs never reads scrollback on the main thread, nor
  all of it** (`SessionSaver`): reading holds the terminal lock. Every write
  goes through its queue, the quit's too, or an older save lands on a newer.
- A saved history is never written in place: the next save hard-links it.
- **A conversation is saved as an agent and an id, never a command**
  (`AgentConversation`): the archive is a file, and the command goes into a
  shell. A record of Claude's is believed only if it is no older than the
  process, since pids are reused; the `.key` files beside it are never read.
- **A pane with an agent is saved in the agent's folder, not the shell's**
  (`restoredDirectory`): after `cd project && claude` the shell has not
  reported the new one, and `--resume` finds nothing from the old.
- A resume command waits for Return by default. It is dropped once the user
  has typed in the pane, and kept for the next restart until then.
- To try restoring, set `CFFIXED_USER_HOME` to an empty folder, or the
  session saved over is the user's own.

## Working with the quick terminal

- **The hotkey is Carbon's `RegisterEventHotKey`**, not an `NSEvent`
  global monitor: no Accessibility permission, and the key is taken rather
  than observed. Its callback is C and carries only an id, hence
  `GlobalHotKey.actions`.
- The quick terminal is a `TerminalWindow(kind: .quick)` kept out of
  `windows`: it must not count towards quitting when the last window
  closes, nor be saved with the session. `allWindows` is what theme and
  settings changes reach.
- It hides on losing key, except to its own sheet.

## Working with theme rules

- **A rule's theme is laid over the window's** (`ThemeLoading.load(path:
  over:)`), never instead of it, so a colours-only theme keeps the window's
  font and padding. Rebuild rule themes whenever the window's changes.
- The pane keeps the window's theme and the rule's apart: `apply` sets the
  window's, `ruleTheme` the rule's. Merging them into one property would
  let a theme reload silently undo a rule.
- Restyle a pane only when its rule's answer changes. The beat runs every
  second, and presenting a theme rebuilds renderer options.
- The host comes from OSC 7 when it names another machine, else the
  foreground `ssh`'s arguments. Do not run `ssh -G` or read `~/.ssh/config`
  per beat: the name as typed is what people write rules about.

## Working with companions

- **A companion is the user's keyboard alone.** The socket refuses
  `send`, `close` and `read` on one; its commands go out only through
  `companion`, filtered. Anything new that reaches a pane's text from
  outside checks `isCompanion` the same way.
- **The tab comes from the socket's peer**, never the request: a
  companion is read by its own tab's agents.
- **It fails closed.** No shell integration, no named command line, or
  an agent running in it, and it shares nothing.
- **Command boundaries are pinned in the semantic-prompt callback** with
  tracked grid references: a callback may read the terminal and pin a
  reference, never write to it. The text is formatted only when asked.
- `CompanionFilter` is value logic with a corpus of tests. A new rule
  goes in `CompanionRules`, with a case that it catches and one that it
  leaves alone; a built-in only ever grows, since a `-rule` line is how
  the user turns one off.

## Working with the control socket

- **Who connected comes from the socket (`LOCAL_PEERPID`), never from the
  request.** Under `control = panes` the peer must descend from one of the
  app's pane processes; anything that can connect can run commands in any
  pane.
- `TTYControl` imports Foundation and nothing else: it is all
  `scry-ctl` links, and a CLI that loads Metal and AppKit to send a line
  of JSON starts slowly.
- Requests are answered on the main actor; the server only reads, decodes
  and writes. A split or tab made for a request leaves focus where it was.
- **`wait` goes by `latestMood`, never `mood`**, which goes on showing an
  unseen failure over whatever ran next. Text a program types counts as work
  until it starts something (`ExpectedWork`), and the app holds a request for
  seconds, not until the pane rests: a client that left is never heard of.
- Pane ids come from `PaneFactory` and are never reused while the app runs.
  The id has to exist before the session does, since it goes in the
  pane's environment.
- The socket is bound under `umask(0o177)`, so it is never briefly open to
  others before a chmod.
  The umask is the whole process's, so the bind and the folder it is in
  take one lock: two servers at once restored each other's, and every
  folder the process made afterwards was shut to it.
- **The command the app is launched with runs in the first pane only.**
  Given to every pane, an agent launched that way that opens a split starts
  itself again in it, and that one splits too: a fork bomb of agents.
- After `--`, one argument is a whole command line and goes in as
  written; several are words, each quoted. Agents write `-- 'a && b'`.

## Working with settings

- **The config file is the source of truth; the window is an editor of
  it.** A change made in the window goes into the file, and the app applies
  what the file says -- the same path a hand edit takes. Applying settings
  straight from the window would let the two disagree.
- `ConfigFile` keeps every line it does not own byte for byte. A save that
  reformatted someone's file would make hand-editing and the window fight.
- **A save writes only the keys whose value differs from the file's**
  (`Settings.write(into:)`). A value that could not be read is nil, like
  one never given; written regardless, it deletes the line with the typo.
- **Every key in `SettingsSchema` must reach `Settings`**;
  `everyKeyRoundTripsThroughSettings` fails for one that parses and does
  nothing. A setting with no effect yet does not go in the schema.
- **The config file is read through `ConfigContents.read` only**, never
  `try? String(contentsOf:)`: a file that cannot be read or is not UTF-8 is
  neither missing nor empty, and taken for either, the next save erased it.
  `SettingsModel.save` asks again before it writes; every save goes there.
- What wins is worked out once, in `Effective` (`scry/Effective.swift`): flags,
  then the file, then defaults. `apply` compares the new `Effective` with
  the last and changes only what moved; reloading the theme for a toggled
  setting rebuilds glyph atlases for nothing.
- **A key that is dropped goes in `SettingsSchema.retired`**, with a note,
  not just out of the table: someone's file still has it, and "unknown
  setting" tells them their file was wrong when it was right.
- The config and jobs watchers watch the folder and the files: a rename over
  strands a file's descriptor, and a folder's hears nothing of a write in
  place. File watches are armed again after every change. The config's compares
  content, and the window tells it what it wrote, so a save is not reported
  back as an edit.
- **A setting goes in the pane for what it changes**: General (startup,
  shell, closing), Appearance (theme and text), Window (tabs, folder, side
  panel), Agents, Privacy. No pane for leftovers, and an experiment sits
  with its subject, marked in its section's title.
- **A switch means on or off, never "override the theme"**: that is
  `ThemeRow`, which shows the theme's own value (`themeDefaults`) until it
  is changed. What a setting does goes under its label (`Described`).
- SwiftUI's `Settings` scene type shadows ours in any file importing both;
  write `TTYConfig.Settings`.

## Working with onboarding

- **It has no settings of its own.** Each choice goes through
  `SettingsModel` into the config file and comes back as any edit does, so
  leaving half way keeps what was chosen and choosing nothing writes
  nothing.
- **The preview is a real `TabbedPaneHost` on a script**, never a drawing
  of one, and it must never have the keyboard: a host gives its focused
  pane focus as it is shown, and the pane swallows Return.
  `OnboardingWindow.makeFirstResponder` refuses it.
- The pixel field's display link runs only while a wave crosses.
- Only the app's own session has a first run (`AppDelegate.isFirstRun`),
  and `FirstRun` leaves its marker before the window shows.
- **Its words are plain.** A screen is titled with what it sets, and a
  switch says what it does: no slogans, no metaphors, no second person
  addressed as a friend.
- A theme offered there needs a day and a night, and passes
  `everyOfferedThemeIsLegibleByDayAndByNight`. Look at each screen with
  `scry --capture-welcome out.png --capture-welcome-step <name>`.

## Working with shell integration

- **Never put the input mark in `PS1`.** Prompt themes (Powerlevel10k)
  rebuild `PS1` after our hooks run. It is sent from `zle-line-init`.
- **A zle hook added while `.zshenv` runs is silently dropped**: the line
  editor is not loaded yet. That one hook waits for the first prompt; `precmd`
  and `preexec` are added at once, so `precmd` reads `$?` first.
- **After the user's file runs, nothing of ours may be parsed plainly**:
  their aliases would rewrite it. `.zshenv` is one command from there on, and
  the integrations load with aliases off.
- **bash's `DEBUG` trap is set from `PROMPT_COMMAND`, never from a file or a
  function**: bash puts the trap away while either runs and restores the
  user's after. It writes marks to `/dev/tty`, since it runs inside a loop's
  redirections.
- **bash names a command only when the history grew by exactly one line.**
  Otherwise `history 1` is an earlier command, and a companion withholds by
  that name. bash 3.2 is the one to test: it is what macOS ships.
- Test a change against a real interactive zsh on a pty, and against the
  user's own dotfiles as well as an empty home: each bug above only showed up
  one way or the other.

## Working with the app

- **A Finder launch is a different environment from a shell's, and tests run in
  the shell's.** The working directory is `/`, there is no `LANG`, and `PATH`
  is the bare system one. A child's shell puts `PATH` right as a login shell;
  the other two are on us, in `scry/main.swift` and `PtyProcess`.
- **`open` passes the caller's environment to a new instance**, so launching
  from a terminal proves nothing about Finder. Scrub it: `env -i HOME="$HOME"
  USER="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin open -n -W <app> --args …`.
- **The app delegate holds a list of windows.** Menu commands act on
  `activeWindow` (key, else main); theme and settings changes go to all. A
  window drops out when it closes, and the last one out quits explicitly --
  an open settings window would otherwise keep the app alive.
- `--capture` through `open` is how to look at the app without Screen Recording
  permission, and `open --stderr` is the only way to see what it complained of.
- `ThemeCatalog.standard` walks up from the executable rather than asking
  `Bundle`, so one rule covers the app and a checkout, and a test can give it
  any layout. A bundle's own themes are found first even when it sits inside
  a checkout.
- **A folder of the user's is named through `BuildChannel`**, never as a
  plain `scry`: a nightly runs beside the release, and a
  shared folder is one session saved over by two apps, or a job run twice.
- **The bundle identifier is what macOS files permissions under.** Each ad hoc
  rebuild is a new signature, so a permission a program was granted can ask
  again after one.
- Every protected resource has a purpose string in `Info.plist`, because macOS
  holds the terminal responsible for its programs, and a program asking with
  none declared can be refused or killed.

## Working with releases

- **Scry is under the MIT License**, so everything linked into the app,
  and any code brought in, must be under a permissive license -- MIT, BSD,
  Apache-2.0, zlib -- and never the GPL, whose terms would then cover the
  whole app. Check a new dependency's license before it goes in, and add
  its notice to `scripts/notices.sh`.
- **libghostty-vt is static, and so is what it links**: simdutf, Highway,
  Wuffs and zlib are in our binary, under licenses that must travel with
  it. `scripts/notices.sh` writes the notices from the pinned sources;
  after a ghostty bump, rerun it and check the list against `nm`.
- **Every purpose string in `Info.plist` needs its entitlement** in
  `Scry.entitlements`. Under the hardened runtime a notarized app is
  refused anything it does not claim, and macOS charges a terminal's
  programs to the terminal: drop one and no command in Scry can use it.
- **Only a release has an updater** (`AppUpdates`): `release.sh` adds the
  feed and key to its Info.plist. Never give them to a checkout's build,
  which would offer to replace itself. An update installs only on a click,
  since quitting a terminal stops what runs in it.
- **The feed is signed whole** (`scripts/appcast.sh`), and Sparkle compares
  build numbers, the commit count: never edit the feed by hand, and never
  release twice from one commit. `docs/explainers/updates.md`.
- **`scripts/app/install.sh` checks the app's signature itself**, because
  macOS does not check what `curl` fetched. `appcast.sh` fills it in from
  the zip; never type a version or hash into it, and always set
  `SCRY_INSTALL_DIR` when trying it. `docs/explainers/installing.md`.
- Sign inside out -- Sparkle's helpers and framework, `scry-ctl`, then the
  app -- and zip with `ditto`,
  which keeps what a bundle needs. A signature covers what it contains.
- The build is arm64 only, because libghostty-vt is built for the host.
- Screenshots come from a scripted demo set as the `command` setting,
  never a real shell: a prompt, a tab's directory and a window title all
  show whoever took them. A tab shows its pane's OSC 7 directory.
- **Retake the website's screenshots after a change to what the window
  shows**, with the `site-screenshots` skill
  (`.claude/skills/site-screenshots`): `scripts/demo/shoot.sh` takes them
  into `site/public/images`, and the page's sizes, alt text and pins are
  brought in line by hand. A feature the demo cannot show is taught to
  `scripts/demo/pane.py`, never staged by hand.
- The website's own rules -- its links, its script, the background field,
  its deploy -- are in `site/CLAUDE.md`.

## Benchmarking

- **Run `scripts/bench.sh --compare` before committing anything on the frame
  path, the theme loader or renderer creation.** Release only; a debug
  comparison is worse than none.
- **Exit 3 means the control moved** -- `vt.write`, which no change of ours
  touches -- so the machine changed, not the code. The usual cause is a
  backgrounded run landing on efficiency cores, which slows every metric
  uniformly. Rerun in the foreground.
- **`theme.*` measure the shipped `themes/cyberpunk.css`, so editing that file
  moves them.** Before re-recording, run the same filter with
  `--theme <the file as it was>`: if the code is no slower on the old input,
  the change is content, and re-recording is honest.
- Re-record deliberately and only what a change was meant to move:
  `--record --filter <prefix>` merges into the baseline. The filter is a
  prefix match; a substring match once re-recorded unrelated metrics.

## Build gotchas

- **A SIGBUS inside an "outlined init with copy of …" helper means a stale
  incremental build, not a bad pointer in your code.** Adding a stored
  property to a type that crosses module boundaries can leave a copy helper
  compiled against the old layout, which then retains garbage. `rm -rf .build`
  before chasing it any further.
- **A test run where every test starts and none finishes is the font
  daemon**: parallel tests building `FontStack`s stall in a CoreText XPC
  call to `fontd`. Rerun with `swift test --no-parallel`, which has never
  stalled. It is not the change under test.
- **`Undefined symbols … __allocating_init(columns:rows:)` after adding a
  defaulted parameter is a stale build as well**: objects compiled against
  the old signature are not rebuilt. Delete the ones `nm -u` shows still
  reference the old symbol, or `rm -rf .build`.
- A stale incremental build also shows up as a SIGSEGV in
  `_ArrayBuffer.count` while iterating an array that sits in a struct from
  another module. Tests can pass while the app crashes, because they were
  rebuilt and it was not.

## Conventions

- Swift 6 language mode, strict concurrency.
- **Formatting is `swift-format` with the checked-in `.swift-format`**
  (Xcode's, run as `swift format`). Claude Code's hooks in
  `.claude/settings.json` format each edited file, and before a turn that
  changed Swift ends, `scripts/hooks/check-turn.sh` lints, builds -- a
  warning counts as a failure -- and runs the tests. Edits made through
  the shell skip the per-edit formatter; the end-of-turn check formats
  them. It skips a tree that already passed, and lets a turn end when a
  failure is unchanged since the last try rather than looping.
- `Terminal` and `RenderState` are not thread-safe by design. Access to a
  session's terminal goes through `TerminalSession.withTerminal(_:)`, and a
  renderer holds that lock only across `beginUpdate(from:)`.
- Typed input goes to the pty, never to the terminal. Echo is the program's
  decision; local echo is how a terminal leaks a password.
- Comments explain *why*, especially where a C ABI detail or a terminal
  behavior forces the shape of the code. Do not narrate what the code does.
- **Docs and comments state Scry's design and the reasons for it.** Name
  another terminal or tool only for a fact someone needs to work with it:
  libghostty-vt and its source, a protocol by name (the Kitty keyboard
  protocol), how a program treats terminals (`TERM_PROGRAM`), or a library
  credit or license notice. Never as precedent ("as X does") or comparison;
  a decision stands on its reasons.
- Tests assert behavior through the public wrapper, not the C API.
- **A test never passes by not running.** What it needs is a `#require`;
  what a machine may lack (an installed font) is an `.enabled(if:)`, which
  the run reports. It sends the click rather than calling the callback a
  click would, waits for output rather than sleeping, and touches nothing
  of the user's: a view's `pasteboard` is replaced, a config is a temporary
  file.
