# The stack: what each technology in this project actually does

Orientation for anyone (or any agent) picking this repo up: each layer, what
it does and why it is shaped the way it is.

## Three things called "terminal"

The whole architecture follows from separating these:

1. **The tty** — a kernel device with a line discipline. Real, has an inode,
   does actual work on our behalf.
2. **The emulator** — a state machine that eats bytes and maintains a grid.
   This is libghostty-vt.
3. **The renderer** — turns that grid into pixels.

Scry takes #2 and owns #3. The emulator is the part that is hard to get
right and changes least; the renderer is where every visual idea in the
project lives. An effect that follows content -- a cell that glows because it
just changed, a row tinted by its role -- needs to know which cell is which
while drawing it, so it has to be in the renderer's vertex data, not in a
shader run over a finished frame.

---

## Layer 1: The wire protocol

**ANSI/VT escape sequences (ECMA-48)** are how a program controls a terminal.
There is no API, only bytes in a stream — which is why terminals are state
machines, and why `writesSplitMidSequenceStillParse` is a test that matters: a
pty read can land in the middle of `ESC [ 1 m`.

The families that keep coming up:

| Family | Form | Used for |
| --- | --- | --- |
| **CSI** | `ESC [ … final` | cursor movement, erase, scroll regions |
| **SGR** | `CSI … m` | `1` bold, `4` underline, `38;5;N` palette, `38;2;R;G;B` true color |
| **DEC private modes** | `CSI ? N h/l` | `1049` alternate screen, `25` cursor visibility, `1000/1002/1003/1006` mouse reporting, **`2026` synchronized output** |
| **OSC** | `ESC ] N ; … ST` | window title, `7` working directory, `8` hyperlinks, `52` clipboard |
| **DCS** | `ESC P … ST` | device control, sixel |

Two worth singling out:

- **Mode 2026, synchronized output**, is a program saying "do not show a frame
  until I finish drawing." It is the render-hold mechanism; ignore it and
  vim and tmux tear.
- **OSC 7** reports the working directory. It is the hook a themed pane uses to
  know which repository it is in — the kind of signal a game-like UI feeds on.

**Kitty protocols** are the de-facto modern extensions: a keyboard protocol
that can disambiguate Ctrl-I from Tab and report key release, and an inline
image protocol. libghostty-vt implements both.

**TERM and terminfo**: `TERM` names a terminfo entry, and every curses program
and `tput` looks up capabilities there. We currently set `xterm-256color`
because we do not ship a terminfo entry yet. It understates what libghostty-vt
can do but is universally present, so nothing breaks. Shipping our own entry is
a later task.

## Layer 2: The pty and the tty

A **pty** is a kernel pipe with a tty's personality, in two halves:

- **master** — the emulator's end. `openpty` allocates it with the slave
  already open, so the window size can be set before any child exists. We
  read program output and write keystrokes here.
- **slave** — `/dev/ttysNNN`, what the program gets as fds 0/1/2. `isatty()` is
  true on it.

Between them sits the **line discipline** (termios), which is real kernel code
doing real work — and the reason a terminal is less code than you would expect:

- **ICANON** — line editing and buffering. A program's `read()` gets a whole
  line, and backspace was handled below us.
- **ECHO** — *the kernel* echoes typed characters back out the master. This is
  why `send()` writes to the pty and never to the terminal: echo is not our
  decision. A password prompt turns ECHO off, and a terminal that paints
  keystrokes locally leaks the password.
- **ISIG** — Ctrl-C becomes SIGINT to the foreground process group. We send
  `0x03`; the kernel makes it a signal.
- **ICRNL / ONLCR** — CR/LF translation, which is why output is `\r\n`.

The tty's input buffer is small: in raw mode it is full at about a kilobyte,
and a program that is not reading leaves it that way. So nothing writes to
the master and waits. What does not fit is queued, oldest first, and sent as
a write source reports room; the terminal's answers to a program's questions
are written while the terminal is locked, and waiting there would stall the
program's output and its pane's frames.

**Sessions, process groups, controlling terminals** — the part that caused real
bugs here, all recorded in [../CLAUDE.md](../CLAUDE.md):

- A **session** has at most one controlling terminal; a terminal has one
  **foreground process group**.
- Keyboard-generated signals (SIGINT, SIGWINCH) go to the *foreground process
  group*, not a process. Hence `kill(-pid, …)`: it reaches the whole job, so
  Ctrl-C kills the pipeline and not just the shell.
- A session leader claims a controlling terminal with `TIOCSCTTY` (or, on
  macOS, by `open`ing a tty without `O_NOCTTY`). `posix_spawn` cannot do
  either in time: XNU runs file actions before `POSIX_SPAWN_SETSID`, so the
  child is not yet a session leader when they run. Hence `ttypty_spawn`,
  which forks and calls `setsid()` and `TIOCSCTTY` before an exec through
  `posix_spawnp` with `POSIX_SPAWN_SETEXEC`. The tests open `/dev/tty`, which
  works only with a controlling terminal, and use zsh as well as sh: bash
  opens the tty without `O_NOCTTY` and claims it for itself, which hid a
  child spawned with none. `tty(1)` proves nothing; it names stdin's device.
- **SIGWINCH** is delivered when `TIOCSWINSZ` changes the size. That is the
  entire resize protocol: we set the size, the kernel signals, the program
  calls `TIOCGWINSZ` and redraws.

## Layer 3: libghostty-vt

Written in Zig, compiled to a plain C ABI. It provides the expensive,
opinion-free parts: the parser, screen and scrollback with reflow, styles,
modes, selection, search, key/mouse/focus encoders, session snapshots, and
Kitty graphics bookkeeping.

Its **render state** is the design that makes this project viable. It needs the
terminal only during `beginUpdate`, then serves a frame from memory it owns, so
a render thread never contends with the pty reader. Plus two-layer dirty
tracking, row IDs stable across scrolling, and **overscan** — capture rows just
outside the viewport so the grid can be drawn shifted by a fraction of a row,
which is what smooth scrolling needs.

It does **not** provide fonts, GPU, or windowing. The pin is a `vt-X.Y.Z`
release, and its C ABI is stable from 1.0: a minor or patch release adds, and
only a major one breaks. Behaviour and defaults can still move in any release
and compile cleanly when they do, so all FFI lives in one target and a pin
bump starts with the header diff ([building.md](building.md)).

## Layer 4: The build and interop chain

**Zig** is purely a build-time dependency; we never write a line of it. Two
reasons it is here: libghostty-vt is written in it, and `build.zig` is an
excellent cross-compiler — one command yields arm64 + x86_64 macOS *and* iOS
device *and* simulator slices. Its version is pinned in `scripts/versions.sh`
and verified by checksum, so a host upgrade cannot change what we compile
with.

**XCFramework** — Apple's multi-slice library container: a directory with an
`Info.plist` and one subdirectory per platform/architecture. Swift PM consumes
it through `binaryTarget` and the linker picks the right slice.

**Clang module maps** — how Swift sees C. ghostty generates
`module GhosttyVt { umbrella header "ghostty/vt.h" export * }`, so
`import GhosttyVt` works. Only `TTYVT` imports it, and as `internal import`,
so the compiler refuses a public API that names a C type: the rest of the app
sees Swift values, and a pin bump breaks one target. Swift PM wants a `binaryTarget`'s name to match its
artifact basename, which is why the build script republishes the framework as
`GhosttyVt.xcframework`.

**Swift's C interop** is good, with a few holes — and we hit four:

| Hole | Consequence here |
| --- | --- |
| C **variadics** are unavailable | `ioctl(int, unsigned long, ...)` is unreachable → `CTTYPty` shim |
| **Macros** do not survive | `GHOSTTY_INIT_SIZED` is gone → `SizedStruct.zeroed` sets `.size` by hand |
| Headers Darwin does not re-export | `openpty` lives in `<util.h>` → also the shim |
| `fork` is **unavailable** | a child needs a controlling terminal before it execs → `ttypty_spawn` in the shim |

`CTTYPty` holds exactly those: opening a pty, getting and setting its window
size, and spawning a child onto it. It exists for what Swift *cannot* reach,
not for what is inconvenient.

Fixed-underlying-type C enums (`enum : int`, which is what
`GHOSTTY_ENUM_TYPED` expands to under clang) import into Swift as structs with
a `rawValue` and the enumerators as global constants — not as Swift enums. That
is why the wrapper compares against `GHOSTTY_SUCCESS` rather than switching
exhaustively.

## Layer 5: Concurrency

**Swift 6 strict concurrency** checks `Sendable` at compile time. Our core
types are deliberately *not* thread-safe: a terminal is a large mutable grid,
and an actor's hop per access would be wrong on a render hot path. So:

- `TerminalSession` is `@unchecked Sendable` with a lock, and
  `withTerminal(_:)` is the only door in — the rule becomes impossible to
  forget rather than documented and violated.
- The shared 64 KiB read buffer is `nonisolated(unsafe)`, justified by an
  invariant the type system cannot express: both dispatch sources run on the
  same serial queue, so reads never overlap.

**libdispatch** does the I/O. `DispatchSourceRead` wraps kqueue
`EVFILT_READ`; `DispatchSourceProcess` wraps `EVFILT_PROC` / `NOTE_EXIT`.
Sources rather than a thread per pane, because this has to scale to twenty live
panes, and frames are drawn on demand, so an idle pane costs nothing. Output
that is slow to parse moves to a second queue while it lasts
(`docs/explainers/reading-output.md`).

**Spawning** forks in C, not Swift: only async-signal-safe calls are legal
between fork and exec in a threaded process, and Swift cannot promise that.
So everything is built before the fork, and the child of `ttypty_spawn` does
three things -- `setsid()`, `TIOCSCTTY` on the tty, and `posix_spawnp` with
`POSIX_SPAWN_SETEXEC`, which replaces the child rather than starting another
(Layer 2 says why `posix_spawn` alone cannot do this). That exec still takes
*attributes* and *file actions*, a declarative description of the child.
The trap: `setsigdefault` and `setsigmask` are **inert unless
`SETSIGDEF` / `SETSIGMASK` are in the flags**, and the setters return success
either way. Signal masks are per-thread and inherited, and libdispatch blocks
signals on its threads, so omitting the flags gives every child a mask with
SIGTERM, SIGINT and SIGWINCH blocked — a terminal where Ctrl-C does nothing.

## Layer 6: Unicode

A terminal grid is columns, not characters, and the mapping is not 1:1:

- A cell holds a **grapheme cluster**: `e` + U+0301 is one cell. That is why
  the API is `graphemeUTF8` into a caller buffer rather than a `Character`.
- **East Asian Wide** characters occupy two columns, and the second cell is
  *empty* — its glyph belongs to the first. Never paint it.

## Layer 7: Rendering

**CoreText** — Apple's text engine. We need a narrow slice of it: per-grapheme
glyph lookup, font fallback chains (a mono font has no emoji), and
rasterization into an atlas via CoreGraphics. A terminal grid removes the
hardest part of text layout, since glyphs sit at integral cell origins and need
no subpixel horizontal positioning.

This is where the project's real risk lives. Gamma-correct versus
gamma-incorrect blending, minimum contrast, ligatures, and box-drawing glyph
constraints are each a real problem, and reasonable people want different
answers. Minimum contrast is already a setting; blending is likely to
become one.

**Metal** — Apple's GPU API. `CAMetalLayer` for the drawable, instanced quads
for cells, and shaders compiled at runtime through `makeLibrary(source:)`.
Owning the passes is the point: effects that follow content are built
into them, which a shader run over a finished frame could not do, and so
are the surfaces drawn under the cells. Compiling the source at launch keeps the shaders in
Swift source (`Shaders.swift`), which `swift build` handles with no
`.metallib` step.
