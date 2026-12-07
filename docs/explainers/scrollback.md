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
