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

- `Sources/TTYVT` — the only place that talks to the C API. Keep FFI here so a
  ghostty pin bump breaks one target.
- `Sources/ttyvt-dump` — render-state smoke test; the data path with no GPU.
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

## Conventions

- Swift 6 language mode, strict concurrency.
- `Terminal` and `RenderState` are not thread-safe by design. A renderer on
  another thread holds the writer's lock only across `beginUpdate(from:)`.
- Comments explain *why*, especially where a C ABI detail or a terminal
  behavior forces the shape of the code. Do not narrate what the code does.
- Tests assert behavior through the public wrapper, not the C API.
