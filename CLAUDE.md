# ttyerminal

A macOS terminal on libghostty-vt with its own renderer. Read
`docs/architecture-analysis.md` first — it explains why we own the renderer
instead of embedding libghostty, and what each layer costs.

## Build

`./scripts/bootstrap.sh` then `swift build` / `swift test`.
Never `brew install zig`: the toolchain is pinned in `scripts/versions.sh` and
fetched into `.toolchain/`. See `docs/building.md`.

Every external pin — Zig version and checksums, ghostty commit — lives in
`scripts/versions.sh` and nowhere else.

## Layout

- `Sources/TTYVT` — the only place that talks to libghostty-vt. Keep FFI here
  so a ghostty pin bump breaks one target.
- `Sources/CTTYPty` — C shim, and only for what Swift genuinely cannot reach:
  `ioctl(2)` is variadic, and `openpty(3)` lives in a header the Darwin module
  does not expose. Do not grow it for convenience.
- `Sources/TTYPty` — processes and file descriptors. Independent of TTYVT on
  purpose; it knows nothing about terminal emulation.
- `Sources/TTYSession` — the pty/terminal binding and its locking discipline.
- `Sources/ttyvt-dump` — smoke test on canned input.
- `Sources/ttyrun` — smoke test on a real program; the renderer's corpus.
- `vendor/ghostty` — pinned upstream checkout, gitignored, **read-only**. We
  track upstream unmodified; do not patch it. If a patch seems necessary,
  that is a design discussion, not an edit.

## Working with libghostty-vt

- Its header says the API "is definitely going to change." Pin bumps breaking
  `TTYVT` is expected.
- `GHOSTTY_INIT_SIZED` is a C macro and does not reach Swift. Sized structs
  must have `.size` set before any `get` call — use `SizedStruct.zeroed` and
  add a conformance for new sized structs.
- `GHOSTTY_NO_VALUE` means "absent", not "failed". Map it to `nil` via
  `checkOptional`; do not throw on it.
- Row and cell data is invalidated by the next render-state update. The `Row`
  and `Cell` cursors are only valid inside their traversal closure.
- An empty cell may be the tail of a wide character, whose glyph belongs to the
  preceding cell. Never paint it.
- Dirty state has two independent layers, global and per-row, and an update
  only ever sets them. `markClean()` clears both; clearing one alone is a bug.
- Read the palette once per frame, not per cell — it is 768 bytes.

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
- **A child acquires a controlling terminal by `open`ing the tty itself while
  a session leader.** Inheriting or dup2-ing an already-open descriptor does
  not count. Hence `POSIX_SPAWN_SETSID` plus a file action that opens the
  slave *by path*, rather than dup2 of the parent's descriptor.
- **End-of-file arrives as `EIO`, not a zero-length read**, on some paths.
  Both mean the child closed the tty.
- Signals go to the process group (`kill(-pid, …)`), not the process, so they
  reach the whole foreground job. The child is a session leader, so its pgid
  equals its pid.
- A child can exit with output still buffered in the tty, and the read and
  exit dispatch sources fire in no guaranteed order. Drain before reporting.

## Conventions

- Swift 6 language mode, strict concurrency.
- `Terminal` and `RenderState` are not thread-safe by design. Access to a
  session's terminal goes through `TerminalSession.withTerminal(_:)`, and a
  renderer holds that lock only across `beginUpdate(from:)`.
- Typed input goes to the pty, never to the terminal. Echo is the program's
  decision; local echo is how a terminal leaks a password.
- Comments explain *why*, especially where a C ABI detail or a terminal
  behavior forces the shape of the code. Do not narrate what the code does.
- Tests assert behavior through the public wrapper, not the C API.
