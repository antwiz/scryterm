"""The cozy theme's pane sprite: a mug of coffee with a face, on its saucer.

It dozes with a lazy curl of steam, steams hard and bubbles while the
pane's command runs, wobbles wide-eyed when something waits on you, puffs
a heart of steam when the work is done, and goes cold and spills when it
failed.
"""

import math

from cozy import (COFFEE, CREMA, EYES, GLAZE, HEART, INK, LATTE, MOUTHS, STEAM, WHITE, anchor, glyph, heart,
                  raincloud, sparkle, zed)
import pixel
from pixel import Canvas, ellipse, rect, write

# Drawn on the grid below, at 1.15 times the pixels: any taller and it
# reaches past the pane's padding into the first row of text.
pixel.zoom(1.15)

W, H = 20, 26
CX = 8.0


def mug(c, dx=0, eyes="closed", mouth="smile", cold=False):
    x = CX + dx
    # The handle first, so the body's outline closes over its join.
    c.paint(ellipse(x + 7, 17.5, 3.2, 3.6) - ellipse(x + 7, 17.5, 1.5, 1.9), GLAZE, roundness=1.2)
    body = rect(round(x - 6), 11, 13, 12) | ellipse(x, 22, 6.5, 2)
    c.paint(body, GLAZE, roundness=3.5, dither=0.5)
    # A cream band round the middle, and the rim with coffee in it.
    for px in range(round(x - 5), round(x + 6)):
        c.put(px, 13, WHITE[3] if (px % 3) else WHITE[2])
    c.paint(ellipse(x, 11, 6.5, 1.8), GLAZE, roundness=1)
    c.fill(ellipse(x, 11, 5, 1.1), COFFEE[0] if cold else COFFEE[2])
    if not cold:
        c.dots(CREMA[1], (round(x - 2), 11), (round(x + 1), 11))

    # The face, on the mug's front, in native pixels (see `cat_head`).
    ex, ey = anchor(x, 17)
    gap = round(pixel._z(x + 3) - pixel._z(x))
    for px in (ex - gap, ex + gap):
        glyph(c, px, ey, INK, EYES[eyes] if eyes != "open" else [(0, 0), (0, 1)])
        if eyes == "wide":
            c.native(px, ey - 1, "#ffffff")
    c.native(ex - gap - 2, ey + 2, "#f08a96")
    c.native(ex + gap + 2, ey + 2, "#f08a96")
    glyph(c, ex, ey + 2, INK, MOUTHS[mouth])
    if mouth == "open":
        c.native(ex, ey + 4, HEART[0])
    return c


def saucer(c, dx=0):
    c.paint(ellipse(CX + 1 + dx * 0.5, 24, 9.5, 1.8), LATTE, roundness=1)


def steam(c, phase, height=7, wisps=(5, 11), base=9, sway=1.2):
    """Wavy curls of steam rising off the cup, each with a darker underside."""
    for i, wx in enumerate(wisps):
        for step in range(height):
            y = base - step
            t = (step + phase + i * 2) * 0.75
            x = wx + math.sin(t) * sway * min(1, step / 2.5)
            # Steam thins as it rises: a gap now and then near the top.
            if step > height - 3 and (step + phase + i) % 2:
                continue
            c.put(round(x), y, STEAM[1] if step % 3 else STEAM[0])


def frame(dx=0, eyes="closed", mouth="smile", cold=False):
    c = Canvas(W, H)
    saucer(c, dx)
    return mug(c, dx, eyes, mouth, cold)


# Dozing, a lazy curl of steam drifting off.
idle = []
for phase in range(3):
    f = frame()
    steam(f, phase, height=6, wisps=(6, 10), sway=0.8)
    idle.append(f)
zed(idle[1], 14, 3)
zed(idle[2], 15, 0)

# Hard at it: tall steam, and the coffee bubbling.
working = []
for phase in range(4):
    f = frame(eyes="open")
    steam(f, phase * 2, height=9, wisps=(4, 8, 12), sway=1.6)
    for bx in ((5, 9), (7, 11), (6, 10), (8, 4))[phase]:
        f.put(bx, 10 if phase % 2 else 11, CREMA[2])
    working.append(f)

# Wobbling wide-eyed, with an exclamation of steam: something wants you.
waiting = []
for dx in (-1, 1):
    f = frame(dx=dx, eyes="wide", mouth="open")
    ax, ay = anchor(CX + dx, 1)
    glyph(f, ax, ay, STEAM[0], [(0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (0, 6)])
    waiting.append(f)

# A heart of steam rising off it when the work is done.
done = []
for rise in range(3):
    f = frame(eyes="happy")
    steam(f, rise, height=3, wisps=(6, 10), sway=0.5)
    heart(f, 6, 5 - rise * 2, [STEAM[0], HEART[1], HEART[2]])
    done.append(f)
sparkle(done[1], 15, 6)
sparkle(done[2], 2, 4)

# Gone cold, a spill running down its side, a little cloud over it.
failed = []
for drops in range(3):
    f = frame(eyes="sad", mouth="frown", cold=True)
    drip = 13 + drops * 3
    for y in range(12, min(drip, 23)):
        f.put(3, y, COFFEE[1])
    f.paint(ellipse(4, 24, 3 + drops * 0.6, 0.8), COFFEE, outline=False, roundness=1)
    raincloud(f, 9, 2, drops)
    failed.append(f)

# Bursts. It sits a pixel from the top of its pane, so steam drifts aside
# rather than up, and a spill splashes low.
for f in working[::2]:
    f.emit("puff", 8, 2)
done[0].emit("hearts", 8, 4)
waiting[0].emit("jitter", 8, 14)
failed[0].emit("splash", 4, 23)

PARTICLES = {
    "puff": {"color": [STEAM[1], STEAM[0]], "count": 2, "life": (0.8, 1.4), "speed": (3, 7),
             "direction": 330, "spread": 40, "gravity": -2, "size": (1, 2), "jitter": 2, "behind": True},
    "hearts": {"color": [HEART[2], HEART[1], HEART[0]], "count": 3, "life": (0.9, 1.3), "speed": (5, 10),
               "direction": 0, "spread": 60, "gravity": -3, "size": (2, 1), "shape": "diamond"},
    "jitter": {"color": [GLAZE[4], GLAZE[3]], "count": 4, "life": (0.2, 0.35), "speed": (10, 16),
               "direction": 0, "spread": 180, "size": (1, 1), "jitter": 6},
    "splash": {"color": [COFFEE[3], COFFEE[2], COFFEE[1]], "count": 5, "life": (0.4, 0.7), "speed": (6, 12),
               "direction": 270, "spread": 70, "gravity": 30, "size": (1, 1)},
}

# What it says when clicked, about the pane it keeps warm.
SAYS = {
    "idle": [
        "Nothing brewing in {dir}. Refill?",
        "Just steeping here on {branch}.",
        "Last up was {last}. Exit {exit}. I stayed warm.",
        "Sip slowly. The prompt can wait.",
    ],
    "working": [
        "{command} is brewing. {elapsed} so far.",
        "Percolating {command}... don't rush good things.",
        "{progress} poured.",
        "Steaming along for {elapsed}.",
    ],
    "waiting": [
        "Psst, {status}.",
        "{command} wants a word with you.",
        "Someone needs you. I'll keep your seat warm.",
    ],
    "done": [
        "{last} is done. Exit {exit}. Cheers!",
        "All finished. Time for a biscuit.",
    ],
    "failed": [
        "{last} spilled. Exit {exit}. Happens to the best of us.",
        "Exit {exit}. Let's clean up and brew a fresh one.",
    ],
}

write(
    "themes/sprites/mug.sprite",
    """
A mug of coffee with a face, on its saucer: it dozes with a curl of steam,
steams and bubbles while a command runs, wobbles wide-eyed when something
waits on you, puffs a heart when work is done, and goes cold and spills
when it failed.
""",
    [("idle", 2, idle), ("working", 6, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 3, failed)],
    particles=PARTICLES,
    says=SAYS,
)
