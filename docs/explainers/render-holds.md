# Render holds

A full-screen program redraws in steps: clear, text, cursor. One that turns
on synchronized output (mode 2026), as Claude Code does, asks for the screen
to be left alone until it finishes. Before this, Scry drew whatever was there
when its frame came round, which could be a cleared line.

libghostty-vt calls back when a hold begins and ends. At the start, the
terminal holds exactly the frame the program wants left up, even if more
follows in the same write, so `FrameState` captures it then and there.
Until the hold ends, frames draw that capture.

Checking the mode before each frame is simpler and wrong twice:

- it leaves up whatever was last drawn, which may be older than the frame the
  program finished;
- a program that lets go and takes hold again between two of our frames never
  seems to let go, and looks frozen.

## The locks

The callback runs inside a terminal write, on the pty's read queue, while the
main thread may be drawing. `FrameState` has its own lock, always taken inside
the terminal's and never the reverse. `nextDrawable`, which can block, is
called with neither held.

## Ending one early

- After a second, the pane clears the mode itself: the terminal has no clock,
  and a program that crashed mid-redraw would freeze the pane. Setting the
  mode again during a hold does not push that back. The frame loop sleeps
  through a quiet hold, so a timer wakes it for the end
  ([frame-loop.md](frame-loop.md)).
- A resize ends it; the library does that.
- Scrolling ignores it: the user is asking to see what is there.

Find's matches are not refreshed during a hold, so they agree with what is
drawn.
