"""The fantasy theme's pane sprite: a candle in a brass holder."""

import fx
import math
import random

from pixel import Canvas, ellipse, hue_ramp, lit_by, poly, rect, stroke, write

W, H = 16, 28
CX = 7.5

INK = "#2a1a0e"
BRASS = [INK] + hue_ramp("#5a3a10", "#fff0a8", 5, shift=0.05, saturate=0.15)
# Crimson wax: a pale candle disappears against parchment.
WAX = ["#3a120c"] + hue_ramp("#5e1814", "#f49a6a", 5, shift=-0.04, saturate=0.1)
WICK = "#2a1a0e"
EMBER = "#e0602a"
FLAME = ["#c2432a", "#ec7a2c", "#f6b844", "#fbe590", "#fffbe8"]
RED_FLAME = ["#7a1a12", "#c2432a", "#ec5a34", "#f6a070", "#fff0e0"]
BLUE = "#6a8ac0"
SMOKE = ["#5e574c", "#7a7264", "#968e7e"]
GLOW = "#f2dc9a"


def holder(c):
    # A dish with a ring handle, the candle standing in its cup.
    c.paint(ellipse(14, 22.5, 2, 2.5) - ellipse(14, 22.5, 0.9, 1.4), BRASS, roundness=1)
    c.paint(ellipse(CX, 25.3, 7.5, 2.6), BRASS, roundness=1.5, dither=0.5)
    c.paint(ellipse(CX, 24.3, 4, 1.4), BRASS, roundness=1)
    c.dots(BRASS[4], (3, 25), (4, 25))


def candle(c, top=12, drips=((4, 3), (10, 5), (7, 1))):
    body = rect(5, top, 6, 25 - top)
    c.paint(body, WAX, roundness=3, dither=0.5)
    # A pool of melted wax around the wick, and drips running down.
    c.paint(ellipse(CX, top, 3, 1), WAX, roundness=1)
    c.put(round(CX), top, WAX[1])
    for x, length in drips:
        c.fill(rect(x, top, 1, length + 1), WAX[4])
        c.put(x, top + length + 1, WAX[3])


def flame(c, base, height, width, lean=0.0, palette=FLAME, seed=0):
    """A teardrop of flame, hottest at its core, leaning by `lean` pixels at the tip."""
    bx, by = base
    rng = random.Random(seed)
    layers = [(palette[0], 1.0, 1.0), (palette[1], 0.92, 0.8), (palette[2], 0.72, 0.6),
              (palette[3], 0.5, 0.4), (palette[4], 0.28, 0.22)]
    for color, h, w in layers:
        hh = height * h
        ww = width * w
        tip = (bx + lean * h, by - hh)
        pts = []
        steps = 10
        for i in range(steps + 1):
            t = i / steps
            # Round at the bottom, drawn out to a point at the top.
            y = by - hh * t
            r = ww * math.sin(math.pi * min(1, t * 1.25 + 0.1)) * (1 - t) ** 0.4
            pts.append((bx + lean * h * t * t + r, y))
        for i in range(steps, -1, -1):
            t = i / steps
            y = by - hh * t
            r = ww * math.sin(math.pi * min(1, t * 1.25 + 0.1)) * (1 - t) ** 0.4
            pts.append((bx + lean * h * t * t - r, y))
        c.fill(poly(*pts), color)
    c.put(round(bx), round(by), BLUE)


def glow(c, x, y, r):
    # A dithered halo on the page: warmth without a soft edge.
    for py in range(round(y - r), round(y + r) + 1):
        for px in range(round(x - r), round(x + r) + 1):
            d = math.hypot(px - x, py - y)
            if r - 1.5 < d <= r and (px + py) % 2 == 0 and c.get(px, py) is None:
                c.put(px, py, GLOW)


def frame(height=7, width=2.6, lean=0.0, palette=FLAME, halo=True, top=12, lit=True, seed=0):
    c = Canvas(W, H)
    holder(c)
    candle(c, top)
    c.fill(rect(round(CX), top - 2, 1, 2), WICK)
    if lit:
        if halo:
            glow(c, CX, top - 4, 5.5)
        flame(c, (CX, top - 2.5), height, width, lean, palette, seed)
        c.put(round(CX), top - 2, EMBER)
    return c


def puff(c, x, y, r, shade=1):
    c.paint(ellipse(x, y, r, r * 0.85), SMOKE[shade - 1:], outline=False, roundness=r)


def spark(c, x, y, color=FLAME[3]):
    c.dots(color, (x, y - 1), (x - 1, y), (x + 1, y), (x, y + 1))
    c.put(x, y, FLAME[4])


# A steady flame that wavers now and then.
idle = [frame(), frame(height=7.5, lean=0.6), frame(height=6.5, lean=-0.5), frame()]

# Dancing while the page's command runs.
working = [frame(height=8.5, lean=1.5), frame(height=9.5, lean=0.2), frame(height=8.5, lean=-1.5),
           frame(height=9.5, lean=0)]

# Flaring red: something on this page wants you.
waiting = [frame(height=10, width=3.4, palette=RED_FLAME, lean=0.5),
           frame(height=8, width=3, palette=RED_FLAME, lean=-0.5)]
spark(waiting[0], 3, 3, RED_FLAME[2])
spark(waiting[1], 12, 2, RED_FLAME[2])

# A spark leaps up when the work is done.
done = [frame(height=9.5, width=2.8), frame(height=8), frame(height=7)]
spark(done[0], 10, 2)
spark(done[1], 12, 1)
done[1].put(4, 2, FLAME[3])
spark(done[2], 3, 0)

# Guttered out, smoke curling off the wick.
failed = []
for i in range(3):
    f = frame(lit=False)
    f.put(round(CX), 10, "#5a3a24" if i == 0 else WICK)
    puff(f, CX + (i % 2), 8 - i * 2, 1.0 + i * 0.4, 2)
    if i:
        puff(f, CX - 1 + i, 4 - i * 2, 0.9 + i * 0.3, 3)
    failed.append(f)

# Bursts. The candle sits a pixel from the top of its pane, so nothing
# can fly far upward: embers hop and fall back, and smoke drifts aside.
for f in working[::2]:
    f.emit("ember", 7, 3)
for f in waiting:
    f.emit("flare", 7, 2)
done[0].emit("spark", 8, 2)
failed[0].emit("smoke", 7, 8)

# More going on in every mood (fx.py's presets).
waiting[0].emit("ripple", 7, 4)
done[-1].emit("sparkle", 8, 3)
failed[-1].emit("ash", 7, 6)

PARTICLES = {
    "ripple": fx.ripple(["#f2d27a", "#c0913a", "#8a6216"], size=(1, 9)),
    "sparkle": fx.sparkle(["#fff6d8", "#f2d27a", "#c0913a"], direction=90, spread=80, speed=(5, 12), gravity=20),
    "ash": fx.drizzle(["#b4ab98", "#8a8274", "#5e574c"], count=5, speed=(3, 6), gravity=12, sway=1.5),
    "ember": {"color": [FLAME[4], FLAME[3], FLAME[2], FLAME[1], FLAME[0]], "count": 2, "life": (0.5, 0.9),
              "speed": (6, 12), "direction": 270, "spread": 70, "gravity": 28, "size": (1, 1), "jitter": 1},
    "flare": {"color": [RED_FLAME[4], RED_FLAME[3], RED_FLAME[2], RED_FLAME[1]], "count": 3, "life": (0.4, 0.7),
              "speed": (8, 16), "direction": 270, "spread": 90, "gravity": 30, "size": (2, 1)},
    "spark": {"color": [FLAME[4], FLAME[3], FLAME[2]], "count": 6, "life": (0.5, 0.9), "speed": (10, 22),
              "direction": 270, "spread": 100, "gravity": 35, "size": (3, 1), "shape": "plus"},
    "smoke": {"color": [SMOKE[2], SMOKE[1], SMOKE[0]], "count": 3, "life": (1.2, 2.0), "speed": (3, 7),
              "direction": 200, "spread": 30, "gravity": -2, "size": (1, 3), "jitter": 1},
}

# What it says when clicked, about the pane it lights.
SAYS = {
    "idle": [
        "{agent} sits by my light, waiting for a task.",
        "I burn for {dir}. Romantic, isn't it?",
        "The wick is lit; the scroll is blank.",
        "Waiting on your next incantation.",
        "{branch}? A fine name for a quest.",
    ],
    "working": [
        "{agent} has scribed for {elapsed}. I'll keep the wick lit.",
        "{command}, {elapsed} now. My wax is not infinite.",
        "Hush. The spell is being cast.",
        "{command}... I shall flicker encouragingly.",
        "{elapsed} of incantation so far. Steady now.",
    ],
    "waiting": [
        "{agent} awaits your word.",
        "Your scroll requests an answer.",
        "{status}. Don't leave it guttering.",
    ],
    "done": [
        "{agent} has answered. Read it by my light.",
        "It is written. Exit {exit}.",
        "{last}, done. I hardly dripped.",
    ],
    "failed": [
        "{last} burnt the parchment. Exit {exit}.",
        "Exit {exit}. Even I saw that coming, and I'm a candle.",
    ],
}

ANIMATIONS = [("idle", 5, idle), ("working", 8, working), ("waiting", 8, waiting),
     ("done", 6, done), ("failed", 3, failed)]

write(
    "themes/sprites/candle.sprite",
    """
A candle for the corner of a page: it flickers now and then, dances
while a command runs, flares red when something waits on you, throws a
spark when work is done, and gutters out in smoke when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
)

write(
    "themes/sprites/candle-night.sprite",
    """
The scriptorium's candle over a dark page: the flame is the light in the
room, and its brass and wax are lit by it.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
    recolor=lit_by((0.92, 0.82, 0.74), edges={INK: "#8a6a3e"}, keep=FLAME + RED_FLAME + [EMBER, GLOW, BLUE]),
)
