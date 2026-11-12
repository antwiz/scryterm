"""The cozy theme's pane sprite: a neko mug of coffee, on its saucer.

A white mug with cat ears on its rim, a red collar and bell, and a kawaii
face -- bead eyes, an ω mouth, blush -- drawn flat like the cats.

It dozes with a lazy curl of steam, steams hard and bubbles while the
pane's command runs, wobbles wide-eyed when something waits on you, puffs
a heart of steam when the work is done, and goes cold and spills when it
failed.
"""

import fx
import math

from cozy import (LAMPLIT, COFFEE, CREMA, GLAZE, HEART, LATTE, PINK, STEAM, anchor, collar, face, glyph, heart, paint_flat,
                  raincloud, sakura, sparkle, zed)
import pixel
from pixel import Canvas, ellipse, poly, rect, write

# Drawn on the grid below, at 1.15 times the pixels: any taller and it
# reaches past the pane's padding into the first row of text.
pixel.zoom(1.15)

W, H = 20, 26
CX = 8.0


def mug(c, dx=0, eyes="closed", mouth="smile", cold=False):
    x = CX + dx
    # The handle first, so the body's outline closes over its join.
    paint_flat(c, ellipse(x + 7, 17.5, 3.2, 3.6) - ellipse(x + 7, 17.5, 1.5, 1.9), GLAZE)
    # Cat ears on the rim: a neko mug, as sold in every Japanese gift shop.
    for side in (-1, 1):
        ear = poly((x + side * 6.4, 12), (x + side * 5.6, 7.4), (x + side * 2.6, 11))
        paint_flat(c, ear, GLAZE)
        glyph(c, *anchor(x + side * 5.4, 9.6), PINK[1], [(0, 0), (0, 1)])
    body = rect(round(x - 6), 11, 13, 12) | ellipse(x, 22, 6.5, 2)
    paint_flat(c, body, GLAZE)
    paint_flat(c, ellipse(x, 11, 6.5, 1.8), GLAZE)
    c.fill(ellipse(x, 11, 5, 1.1), COFFEE[0] if cold else COFFEE[2])
    if not cold:
        c.dots(CREMA[1], (round(x - 2), 11), (round(x + 1), 11))
    collar(c, x, 13, 5.6)
    # The face, low on the mug's front, as on a cat.
    face(c, x, 17, 6, 4, eyes=eyes, mouth=mouth, whiskers=False)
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
sakura(done[2], 2, 4)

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

# More going on in every mood (fx.py's presets).
fx.every(working, "bubbles", 9, 9, step=2)
waiting[-1].emit("ripple", 9, 14)
done[-1].emit("confetti", 9, 8)
failed[-1].emit("drizzle", 9, 4)

PARTICLES = {
    "bubbles": fx.bubbles(["#ffffff", "#f0e4d8", "#d8c8b8"], direction=0, spread=80, gravity=6),
    "ripple": fx.ripple(["#e88aa4", "#f4b0c0", "#fbd6de"]),
    "confetti": fx.confetti(["#f4b0c0", "#e88aa4", "#f2c445", "#8aa878", "#fff6e8"], direction=90, spread=75, speed=(6, 14), gravity=30),
    "drizzle": fx.drizzle(["#8aa0c4", "#5a6a8a"]),
    "puff": {"color": [STEAM[1], STEAM[0]], "count": 2, "life": (0.8, 1.4), "speed": (3, 7),
             "direction": 330, "spread": 40, "gravity": -2, "size": (1, 2), "jitter": 2, "behind": True},
    "hearts": {"color": [HEART[2], HEART[1], HEART[0]], "count": 3, "life": (0.9, 1.3), "speed": (5, 10),
               "direction": 0, "spread": 60, "gravity": -3, "size": (2, 1), "shape": "diamond"},
    "jitter": {"color": [GLAZE[2], GLAZE[1]], "count": 4, "life": (0.2, 0.35), "speed": (10, 16),
               "direction": 0, "spread": 180, "size": (1, 1), "jitter": 6},
    "splash": {"color": [COFFEE[3], COFFEE[2], COFFEE[1]], "count": 5, "life": (0.4, 0.7), "speed": (6, 12),
               "direction": 270, "spread": 70, "gravity": 30, "size": (1, 1)},
}

# What it says when clicked, about the pane it keeps warm.
SAYS = {
    "idle": [
        "{agent} and I are keeping warm.",
        "Nothing brewing in {dir}. Refill?",
        "Just steeping here on {branch}.",
        "Last up was {last}. Exit {exit}. I stayed warm.",
        "Sip slowly. The prompt can wait.",
    ],
    "working": [
        "{agent} is brewing. {elapsed} so far.",
        "{command} is brewing. {elapsed} so far.",
        "Percolating {command}... don't rush good things.",
        "{progress} poured.",
        "Steaming along for {elapsed}.",
    ],
    "waiting": [
        "{agent} wants you. Sip and see.",
        "Psst, {status}.",
        "{command} wants a word with you.",
        "Someone needs you. I'll keep your seat warm.",
    ],
    "done": [
        "{agent} replied. Freshly brewed.",
        "{last} is done. Exit {exit}. Cheers!",
        "All finished. Time for a biscuit.",
    ],
    "failed": [
        "{last} spilled. Exit {exit}. Happens to the best of us.",
        "Exit {exit}. Let's clean up and brew a fresh one.",
    ],
}

ANIMATIONS = [("idle", 2, idle), ("working", 6, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 3, failed)]

write(
    "themes/sprites/mug.sprite",
    """
A mug of coffee with a face, on its saucer: it dozes with a curl of steam,
steams and bubbles while a command runs, wobbles wide-eyed when something
waits on you, puffs a heart when work is done, and goes cold and spills
when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold="#5a3a2e",
    says=SAYS,
)

write(
    "themes/sprites/mug-night.sprite",
    """
The neko mug with the lamp turned low.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold="#5a3a2e",
    says=SAYS,
    recolor=LAMPLIT,
)
