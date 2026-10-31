"""The fantasy theme's tab sprite: a dragon whelp, facing right."""

import math
import random

from pixel import Canvas, curve, ellipse, poly, rect, stroke, taper, write

W, H = 44, 24

SCALE = ["#1b1d12", "#2c5238", "#3d7346", "#5c9a52", "#9cc76a"]
SCALE_FAR = ["#1b1d12", "#1f3a2a", "#2c5238", "#3d7346"]
BELLY = ["#4a3216", "#a87a36", "#d4ad5c", "#efd48e"]
WING = ["#2a1410", "#6e2a22", "#9c3d2c", "#c25e3e", "#de8a56"]
WING_FAR = ["#2a1410", "#4e1e18", "#6e2a22", "#8a3628"]
BONE = ["#3b2a18", "#9c8462", "#d6c29a", "#f4e8c8"]
INK = "#1b1d12"
EYE = "#f7ecd0"
IRIS = "#e8a33a"
FIRE = ["#a5301b", "#e0602a", "#f2a540", "#f8d878", "#fff6d8"]
SMOKE = ["#5e574c", "#8a8274", "#b4ab98"]
GOLD = ["#c0913a", "#f2d27a", "#fff6d8"]


def rotate(v, angle, squash=1.0):
    x, y = v
    c, s = math.cos(angle), math.sin(angle)
    return (x * c - y * s, (x * s + y * c) * squash)


def wing(canvas, shoulder, angle, squash, ramp, scale=1.0):
    """A bat wing: bones fanning from a wrist, membrane scalloped between."""
    sx, sy = shoulder
    wrist = (-4.5, -7.5)
    tips = [(-13, -9.5), (-12, -4.5), (-9, -0.5)]

    def at(v):
        x, y = rotate((v[0] * scale, v[1] * scale), angle, squash)
        return (sx + x, sy + y)

    w = at(wrist)
    fingers = [at(t) for t in tips]
    # Scallops: the membrane's trailing edge sags toward the body between
    # fingers, which is what makes a silhouette read as a wing.
    outline = [(sx, sy), w, fingers[0]]
    for a, b in zip(fingers, fingers[1:]):
        mid = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
        outline.append((mid[0] + (sx - mid[0]) * 0.22, mid[1] + (sy - mid[1]) * 0.22))
        outline.append(b)
    outline.append((sx + 2 * scale, sy + 1))
    canvas.paint(poly(*outline), ramp, roundness=2, bulge=0.6)
    bone = ramp[1]
    canvas.fill(stroke([(sx, sy), w]), bone)
    for f in fingers:
        canvas.fill(stroke([w, f]), bone)
    canvas.put(round(w[0]), round(w[1]), BONE[2])
    canvas.put(round(fingers[0][0]), round(fingers[0][1]), BONE[1])


def folded_wing(canvas, dy):
    # Folded, a wing is its leading bone along the back with the membrane
    # hanging from it in scallops.
    edge = [(19, 11 + dy), (16, 5 + dy), (8, 8 + dy)]
    shape = poly(edge[0], edge[1], edge[2], (9, 10 + dy), (11, 12 + dy), (13, 11 + dy),
                 (15, 13 + dy), (17, 12 + dy), (20, 14 + dy))
    canvas.paint(shape, WING, roundness=2.5)
    canvas.fill(stroke([(16, 5 + dy), (12, 11 + dy)]), WING[1])
    canvas.fill(stroke([(16, 5 + dy), (16, 12 + dy)]), WING[1])
    canvas.fill(stroke(edge, 1.2), BONE[1])
    canvas.dots(BONE[2], (16, 5 + dy), (17, 6 + dy))
    canvas.put(8, 8 + dy, BONE[2])


def dragon(dy=0, head=0, eye="open", mouth=False, wings="folded", legs="stand", tail=0,
           blush=False):
    c = Canvas(W, H)
    by = 16 + dy
    hy = 9 + dy + head

    if wings != "folded":
        angle = {"up": 0.25, "mid": 0.1, "down": -0.1}[wings]
        squash = {"up": 1.0, "mid": 0.35, "down": -0.75}[wings]
        wing(c, (22, 11 + dy), angle, squash, WING_FAR, scale=0.75)
    if legs in ("stand", "crouch"):
        c.paint(ellipse(22, 21.5, 2.2, 2), SCALE_FAR)
        c.paint(ellipse(13, 21.5, 2.2, 2), SCALE_FAR)

    # A thick tail sweeping back and up, ending in a spade.
    sway = 1 if tail else 0
    points = curve((10, by + 2), (2, by + 4 - sway), (2 + sway, by - 4 - sway), steps=10)
    tail_mask = taper(points, 5.5, 2.2)
    body = ellipse(16.5, by - 0.5, 7.5, 6.2)
    tx, ty = points[-1]
    spade = poly((tx, ty + 1), (tx - 2.5, ty - 1), (tx, ty - 4), (tx + 2.5, ty - 1))
    c.paint(spade, WING, roundness=1.5)
    c.paint(tail_mask, SCALE, merge=body | spade, roundness=2.5)

    neck = poly((19, by - 4), (24, hy + 1), (28, hy + 3), (26, by - 1), (22, by + 1))
    c.paint(body, SCALE, merge=neck | tail_mask)
    belly = (ellipse(19, by + 3.5, 6.5, 3.2) | poly((22, by), (26, hy + 4), (28, hy + 4),
                                                  (26, by + 1))) & (body | neck)
    c.paint(belly, BELLY, roundness=2)
    for x, y in belly:
        if (y - by) % 2 == 0 and c.get(x, y) != BELLY[0]:
            c.put(x, y, BELLY[1])
    c.paint(neck - belly, SCALE, merge=body | belly)

    def leg(x, y_top, foot_y, spread=3.2):
        c.paint(ellipse(x + 2.5, y_top, 3, 2.8), SCALE, roundness=2)
        c.paint(ellipse(x + 3, foot_y, spread, 1.7), SCALE, roundness=1.5)
        c.dots(BONE[3], (x + 3 + round(spread), foot_y), (x + 2 + round(spread), foot_y + 1))
        c.put(x + 1 + round(spread), foot_y + 1, BONE[2])

    if legs == "stand":
        leg(10, 19.5, 22)
        leg(19, 19.5, 22)
    elif legs == "crouch":
        leg(10, 20.5, 22.3, 3.6)
        leg(19, 20.5, 22.3, 3.6)
    elif legs == "tuck":
        c.paint(ellipse(12, by + 4, 3, 2), SCALE, roundness=1.5)
        c.paint(ellipse(21, by + 4.5, 2.5, 1.8), SCALE, roundness=1.5)
        c.dots(BONE[3], (15, by + 5), (24, by + 5), (23, by + 6))

    # The head, big as a whelp's is: skull and snout as one form.
    jaw_drop = 2 if mouth else 0
    skull = ellipse(28.5, hy, 5.8, 5)
    snout = poly((30, hy - 2.5), (35, hy - 1.5), (37, hy), (37, hy + 2.5), (30, hy + 3.5))
    jaw = poly((27, hy + 3), (35, hy + 2.5 + jaw_drop), (35.5, hy + 4 + jaw_drop),
               (28, hy + 5))
    c.paint(jaw, SCALE, roundness=1.5)
    if mouth:
        c.fill(poly((30, hy + 3), (36, hy + 2.5), (35, hy + 2 + jaw_drop)), "#5a1a14")
        c.dots(EYE, (33, hy + 3), (35, hy + 3), (34, hy + 3 + jaw_drop))
    c.paint(skull | snout, SCALE, merge=neck | jaw)
    c.dots(SCALE[4], (26, hy - 3), (27, hy - 4), (25, hy - 2))
    c.put(36, hy + 1, INK)
    c.put(36, hy, SCALE[2])

    # Horns sweep back off the crown.
    for base, tip, w in (((25, hy - 2), (18, hy - 4.5), 3.4), ((28.5, hy - 3.5), (22, hy - 7.5), 3.4)):
        mid = ((base[0] + tip[0]) / 2 + 0.8, (base[1] + tip[1]) / 2 - 1.2)
        c.paint(taper(curve(base, mid, tip, steps=6), w, 1.2), BONE, roundness=1.2, lit_outline=True)

    ex, ey = 31, round(hy - 1)
    if eye == "open":
        c.paint(rect(ex - 1, ey - 1, 3, 3), [INK, EYE], roundness=1)
        c.dots(IRIS, (ex, ey), (ex, ey + 1))
        c.dots(INK, (ex + 1, ey), (ex + 1, ey + 1))
        c.put(ex, ey - 1, EYE)
    elif eye == "closed":
        c.dots(INK, (ex - 1, ey + 1), (ex, ey + 1), (ex + 1, ey + 1), (ex + 2, ey))
    elif eye == "happy":
        c.dots(INK, (ex - 1, ey + 1), (ex, ey), (ex + 1, ey), (ex + 2, ey + 1))
    elif eye == "down":
        c.dots(INK, (ex - 1, ey), (ex, ey), (ex + 1, ey), (ex + 2, ey))
        c.dots(EYE, (ex, ey + 1))
        c.dots(IRIS, (ex + 1, ey + 1))
    c.fill(stroke([(ex - 2, ey - 2), (ex + 2, ey - 2)]), SCALE[1])
    if blush:
        c.dots("#d86a5a", (ex, ey + 3), (ex + 1, ey + 3))

    if wings == "folded":
        folded_wing(c, dy)
    else:
        angle = {"up": 0.2, "mid": 0.05, "down": -0.15}[wings]
        squash = {"up": 1.0, "mid": 0.3, "down": -0.8}[wings]
        wing(c, (18, 11 + dy), angle, squash, WING, scale=1.1)
    return c


def fire(c, origin, reach, seed):
    """A cone of flame that widens away from the mouth, hottest at its core."""
    rng = random.Random(seed)
    ox, oy = origin
    layers = [(FIRE[0], 1.0, 3.6), (FIRE[1], 0.9, 2.6), (FIRE[2], 0.7, 1.7), (FIRE[3], 0.45, 0.9)]
    for color, length, spread in layers:
        tip = ox + reach * length
        shape = poly((ox, oy - 0.6), (tip - 1.5, oy - spread + rng.uniform(-0.5, 0.5)),
                     (tip, oy - spread * 0.4), (tip + 0.3, oy + rng.uniform(-0.6, 0.6)),
                     (tip, oy + spread * 0.5), (tip - 1.5, oy + spread + rng.uniform(-0.5, 0.5)),
                     (ox, oy + 0.6))
        c.fill(shape, color)
    for _ in range(3):
        x = ox + rng.uniform(reach * 0.6, reach)
        y = oy + rng.choice((-1, 1)) * rng.uniform(3, 5)
        c.put(round(x), round(y), rng.choice(FIRE[1:3]))
    c.put(ox, oy, FIRE[4])


def puff(c, x, y, r):
    c.paint(ellipse(x, y, r, r * 0.85), SMOKE, outline=False, roundness=r)


def zed(c, x, y, color=INK):
    c.dots(color, (x, y), (x + 1, y), (x + 2, y), (x + 1, y + 1), (x, y + 2), (x + 1, y + 2), (x + 2, y + 2))


def sparkle(c, x, y, big=False):
    c.dots(GOLD[1], (x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1))
    c.put(x, y, GOLD[2])
    if big:
        c.dots(GOLD[0], (x - 2, y), (x + 2, y), (x, y - 2), (x, y + 2))


# Dozing: breathing slowly, a z rising off the head.
idle = []
for i in range(3):
    f = dragon(dy=0 if i != 1 else 0, eye="closed", head=1, tail=0)
    if i == 1:
        f = dragon(eye="closed", head=1, dy=0, tail=1)
    zed(f, 37 + i, 4 - i * 2, INK)
    if i:
        zed(f, 37, 4, BONE[1])
    idle.append(f)

# Flying: a full wingbeat in four frames, the body rising on the downstroke.
working = [
    dragon(dy=-1, wings="up", legs="tuck", tail=0),
    dragon(dy=-2, wings="mid", legs="tuck", tail=1),
    dragon(dy=-2, wings="down", legs="tuck", tail=1),
    dragon(dy=-1, wings="mid", legs="tuck", tail=0),
]

# Breathing fire, flickering.
waiting = []
for i, reach in enumerate((4, 6.5, 5.5)):
    f = dragon(head=-1, mouth=True, eye="open", legs="crouch", tail=i % 2)
    fire(f, (37, 10), reach, seed=i)
    waiting.append(f)

# Done: a hop with wings flung up, and a glint.
done = [
    dragon(eye="happy", legs="crouch", tail=0),
    dragon(dy=-3, eye="happy", wings="up", legs="tuck", tail=1, blush=True),
    dragon(dy=-2, eye="happy", wings="mid", legs="tuck", tail=1, blush=True),
    dragon(eye="happy", legs="stand", tail=0, blush=True),
]
sparkle(done[1], 40, 4, big=True)
sparkle(done[2], 41, 3)
sparkle(done[2], 38, 1)

# Failed: head hung, smoke curling out of the nostrils.
failed = []
for i in range(3):
    f = dragon(dy=1, head=3, eye="down", legs="crouch", tail=0)
    puff(f, 38, 9 - i * 2, 1.2 + i * 0.4)
    if i:
        puff(f, 39 + i, 6 - i * 2, 0.8 + i * 0.3)
    failed.append(f)

write(
    "themes/sprites/dragon.sprite",
    """
A dragon whelp, facing right: it dozes, flies while a command runs,
breathes fire when something waits on you, hops when work is done, and
sulks in smoke when it failed.
""",
    [("idle", 1.5, idle), ("working", 8, working), ("waiting", 8, waiting),
     ("done", 6, done), ("failed", 3, failed)],
)
