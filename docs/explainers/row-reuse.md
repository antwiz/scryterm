# Row reuse

Most frames differ from the last by a row: a character typed, a spinner
turning, a clock. Turning a cell into instances costs a handful of calls into
libghostty-vt and a glyph lookup, and doing it for the whole grid made a
keystroke cost what a full redraw does. So the renderer keeps the instances
of a row that has not changed.

## What a row is made from

The render state answers for a row's content: a row with the same id that is
not marked dirty is as it was. Everything else a cell is drawn from has to be
compared, and `BuiltFrame` and `BuiltRow` in `TerminalRenderer` are that list:

- the default colours and the palette;
- the selection and Find's matches on the row;
- the atlas's `generation`, since instances hold places in an atlas that
  another pane can reset or make grow;
- the options, by forgetting the frame whenever they are set.

**Anything new that a cell is drawn from goes in that list**, or a row keeps
its old look until it is next written to.

Two kinds of row are always built: the cursor's, because a block cursor
redraws the glyph under it, and one that is still glowing, because a cell's
age is written into its instance. A row counts as settled once its newest
change is too old to show. Its age then stands still, which can round a
colour one step in 255 away from what building the row would give.

A frame that had to leave glyphs blank, because the atlas is as large as it
gets, is not kept: its blanks are not what the rows hold.

Under a glow this matters most. The frame loop draws thirty times a second
until the glow has faded, so one keystroke is some twenty frames, and all but
the glowing rows are kept in each.

## Whose dirty flags

Flags only say what changed since they were last cleared, so whoever clears
them decides what they mean. The renderer clears them itself once a frame is
built, and `RenderState.cleaning` names that clearing; if someone else has
cleared them since, the next frame is built whole. Do not call `markClean()`
after a draw: it is not wrong on screen, but nothing would ever be reused.

## What does not get faster

Scrolling moves the viewport, and libghostty-vt then marks every row dirty.
So a scroll, a resize and a full-screen redraw build every row, as before.
A program that rewrites most of its rows, as `top` does, gains little for the
same reason. The upload to the GPU is still the whole frame, since each frame in flight has
buffers of its own.

## Testing it

`RowReuseTests` feeds two terminals the same random bytes, selections,
searches, scrolls and resizes, builds one of them whole every time, and
compares every instance. A new input to a cell belongs in its list of steps.
`scripts/bench-replay.py` does it with recordings of real programs: it says
what each saves, and `--check` compares the pixels. Benchmarks that mean to time a whole frame call `forgetFrame()` first.
