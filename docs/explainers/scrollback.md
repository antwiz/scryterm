# Scrollback and its memory

Each pane may keep 50 MB of history: about 48,000 lines at 120 columns,
enough for a long build log without a pane costing much at rest.
`scrollback-limit-bytes` changes it for new panes, and 0 keeps none.

The limit is on *uncompressed* grid and is an allowance: pages of about
400 KB are allocated as lines arrive. libghostty-vt's default is a single
page, which is right for an embedder that only wants a screen. Scry ran on
it until 1.0.2, so every pane held a few hundred lines.

## Compression

`ScrollbackCompressor` compresses history while a pane is quiet:

- it starts 250 ms after output stops, then takes one bounded step a
  millisecond apart until there is nothing left;
- every step tries the terminal lock and gives up rather than wait, so it
  cannot hold up output or a frame;
- it starts over whenever the library's activity token has changed;
- between passes there is no timer.

Measured in release mode, for 120-column coloured build output:

| Limit | Lines | Uncompressed | Compressed | Worst step |
| --- | --- | --- | --- | --- |
| one page (before) | 565 | 0.8 MB | 0.4 MB | 0.1 ms |
| 10 MB | 9,300 | 9.6 MB | 0.7 MB | 0.1 ms |
| 50 MB | 48,100 | 48.8 MB | 2.1 MB | 0.2 ms |

Reading history back uncompresses it, so a scroll, closing Find and a resize
each wake the compressor (`noteHistoryRead`). With 48,000 lines, a change of
width reflows in about 10 ms, and a whole Find takes 30 ms, spread over frames.

## Moving through it

**⌘↑ and ⌘↓** go to the previous and next prompt, which lands at the top of
the pane with its command's output below. The shell integration marks the
prompts (OSC 133;A) and libghostty-vt finds them (`Terminal.Scroll.prompt`);
with none marked, nothing moves. Past the last prompt is the bottom.

Typing, pasting or dictating brings a scrolled pane back to the bottom, where
the text is going. Output does not: reading back through a build that is
still printing would be impossible. `TerminalView+Scrollback.swift` has both.

The commands have no target, so over an editor nothing takes them and the
arrows go on moving its insertion point. A menu's arrow key is AppKit's name
for it (`U+F700`): given the character `↑`, the item looks right and never
fires, which is how the pane-focus arrows were broken.
