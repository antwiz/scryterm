# ttyerminal

A macOS terminal with many live terminals and a deeply customizable,
themeable UI — fantasy, sci-fi, cyberpunk skins that make a terminal feel
like a game interface rather than a teleprinter.

It is built on **libghostty-vt**, the terminal emulator extracted from
[Ghostty](https://ghostty.org), and **owns its own renderer**. That is the
whole architectural bet: owning the renderer is the only way per-cell glow,
per-glyph animation, particles, depth and non-rectangular panes are possible
at all.

## Status

Foundation. The data path from bytes to a renderable frame works and is
tested; there is no renderer or app yet.

| | |
| --- | --- |
| ✅ | Pinned toolchain, vendored ghostty, libghostty-vt XCFramework build |
| ✅ | `TTYVT` — Swift wrapper over the terminal and render-state C APIs |
| ✅ | `ttyvt-dump` — render-state smoke test, the data path minus the GPU |
| ⬜ | `TTYPty` — pty spawn and read loop |
| ⬜ | `TTYRender` — CoreText atlas + Metal cell pipeline |
| ⬜ | Panes, tabs, theme document, scripted overlay UI |

## Quick start

```bash
./scripts/bootstrap.sh && swift test && swift run ttyvt-dump
```

`bootstrap.sh` downloads a pinned Zig, fetches the pinned ghostty commit, and
builds libghostty-vt. Details and knobs: [docs/building.md](docs/building.md).

`ttyvt-dump` feeds VT bytes through a terminal and re-emits the resulting frame
as ANSI, exercising styles, 24-bit and palette colors, wide characters,
combining marks and dirty tracking with no GPU involved.

## Layout

```
Package.swift              Swift PM root
Sources/TTYVT/             Swift wrapper: Terminal, RenderState, errors
Sources/ttyvt-dump/        render-state smoke test
Tests/TTYVTTests/          wrapper + render-state behavior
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

What we own, and why it has to be ours:

- **The renderer.** A wider cell vertex, carrying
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
