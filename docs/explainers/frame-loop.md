# The frame loop

A pane draws from a `CADisplayLink`, and is idle almost all the time. The
loop used to return early from a tick with nothing to draw, which is cheap
per tick and not cheap at all: on a 120 Hz display it woke the CPU 120 times
a second for as long as a window was on screen, and was nearly all of what
an idle window spent.

So a tick with nothing to draw pauses the link, and whatever wants a frame
next resumes it. A resumed link ticks as soon as one that never stopped, so
the loop sleeps at once rather than lingering in case something follows.

## What wakes it

| Reason | How |
| --- | --- |
| Output | `FrameDemand.noteOutput`, from the pty's read queue |
| Anything the user or the app does: a scroll, a selection, a resize, a theme, Find | setting `needsRedraw` |
| A particle burst | `needsRedraw`, where it is thrown |
| A render hold running out | a timer, set as the loop goes to sleep |
| The next frame of a fading glow | a timer, set as the loop goes to sleep |
| Being put in a window | a new link, which starts running |

Particles in the air do not wake the loop, they keep it from sleeping:
`tick()` counts them as something to draw until the last one ends.

## The glow's pace

What just changed glows and fades over about half a second. An agent's
screen changes some twenty times a second, so its glow never finishes, and
drawn on every beat the fade was most of what the pane cost: five frames of
six showed nothing but a slightly dimmer glow.

So a frame wanted only by the glow comes thirty times a second
(`glowFrameInterval`), and the loop sleeps in between. The pace is the
fade's alone. Output, a key, a scroll or a particle is drawn on the next
beat as ever, and each frame drawn for one of them counts as the glow's too.

One frame is always owed at the end. `isGlowFading` says the last frame
drawn still showed a glow, and stays set until one is drawn after it has
gone, or a trace of it would stay on screen.

**A new reason to draw has to be in that table.** Before, anything `tick()`
checked was noticed within a frame; now a condition nobody announces is a
frozen pane.

## Output and sleep are one decision

Output lands on the pty's read queue while the main thread may be deciding
that there is nothing to draw. Kept apart, the two facts leave a gap: output
arriving after the loop looked and before it slept would wake nobody. So
`FrameDemand` holds both under one lock. The loop may not sleep on output it
has not seen, and output that finds the loop asleep is told so and wakes it.
Only that first write pays for a hop to the main thread; the rest of a burst
finds the loop awake.

The hop is a run loop block in the common modes, not a main-queue one. A
modal alert opened from a main-queue block, or from a `Task` on the main
actor, holds that queue until it closes, and the panes behind it would stop.

## Hidden and covered

AppKit stops a link whose view is hidden or whose window is ordered out, and
starts it again when the view is back. Pausing is separate: a background
tab's pane that printed has a link that is not paused and does not fire, so
the first thing it does when shown is draw. A covered window's link goes on
firing, and its panes draw as usual.

## Measuring it

`proc_pid_rusage` gives a process's instructions and wakeups; take the
difference over a few seconds, on a release build with the window visible
and the screen unlocked. Launch it with a command after `--`, so that it
leaves the saved session alone.
