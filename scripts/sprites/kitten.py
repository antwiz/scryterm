"""The cozy theme's window sprite: a hachiware kitten and its ball of yarn.

A hachiware -- grey and white, its grey cap parted down the brow in an
upside-down V -- drawn kawaii: flat colour, a big round head, bead eyes,
an ω mouth, a red collar with a bell. It sits by its yarn, chases the ball
along the bottom of the window while a command runs, meows up at you when
something waits, bats the ball into the air when the work is done, and
ends up tangled in yarn when it failed.
"""

import fx
import math

import pixel
from cozy import (LAMPLIT, GREY_FUR, HEART, INK, PINK, WHITE_FUR, YARN, YARN_LINE, anchor, collar, glyph, heart, neko_head,
                  paint_flat, patch, sakura, sparkle)
from pixel import Canvas, curve, ellipse, poly, rect, stroke, taper, write

# Drawn on the grid below, at 1.5 times the pixels.
pixel.zoom(1.5)

W, H = 38, 24


def yarn(c, x, y, r=3.6, turn=0, strand=None):
    """A ball of yarn whose wraps turn as it rolls; `strand` trails a loose end to a point."""
    if strand:
        c.fill(stroke(curve((x - r * 0.6, y + r * 0.5), ((x + strand[0]) / 2, y + r + 1), strand, steps=10)),
               YARN_LINE)
    paint_flat(c, ellipse(x, y, r, r), YARN)
    # Wraps: arcs across the ball at an angle that turns with it.
    angle = turn * math.pi / 4
    for k in (-1.3, 1.3):
        for step in range(-4, 5):
            t = step / 4 * r * 0.8
            px = x + math.cos(angle) * t - math.sin(angle) * k
            py = y + math.sin(angle) * t + math.cos(angle) * k
            if math.hypot(px - x, py - y) < r - 0.7:
                c.put(round(px), round(py), YARN_LINE)


def hachiware_head(c, x, y, **expression):
    """The grey cap with its white V down the brow."""
    rx, ry = 6.8, 5.4
    # The cap stops above the eyes: bead eyes on grey disappear.
    cap = ellipse(x, y - ry * 0.8, rx + 1, ry * 0.72) - poly((x, y - ry * 0.75), (x - 2.6, y + ry), (x + 2.6, y + ry))
    return neko_head(c, x, y, WHITE_FUR, rx=rx, ry=ry, ear_coats=(GREY_FUR, GREY_FUR), patches=[(cap, GREY_FUR)],
                     **expression)


def sitting(*, tail=0, eyes="open", mouth=None, ears="up", ball=(30, 20), ball_turn=0, tangled=False):
    c = Canvas(W, H)
    cx = 14
    tip = [(24, 13), (23, 11), (25, 12)][tail]
    path = curve((cx + 4, 21), (cx + 11, 21.5), tip, steps=10)
    paint_flat(c, taper(path, 3, 2.6), GREY_FUR)
    # A mochi of a body, grey across the back, white down the front.
    body = ellipse(cx, 17.5, 6.5, 5) - rect(0, 22, W, 3)
    paint_flat(c, body, WHITE_FUR)
    patch(c, body - ellipse(cx, 18.5, 3.6, 4.5), body, GREY_FUR)
    for px in (cx - 2.4, cx + 2.4):
        paint_flat(c, ellipse(px, 21.2, 1.9, 1.3), WHITE_FUR)
    collar(c, cx, 14, 3.6)
    hachiware_head(c, cx, 9.5, eyes=eyes, mouth=mouth, ears=ears)
    if ball:
        yarn(c, *ball, turn=ball_turn)
    if tangled:
        for points in (((3, 12), (12, 19), (24, 13)), ((6, 6), (14, 15), (23, 9)), ((5, 20), (14, 11), (26, 19))):
            c.fill(stroke(curve(*points, steps=14)), YARN[2])
    return c


# Paw positions for a scamper: (front near, front far, back near, back far).
RUN = [
    ((24, 22), (21, 22), (8, 22), (5, 21)),
    ((22, 22), (24, 21), (6, 21), (9, 22)),
    ((20, 21), (25, 20), (5, 19), (10, 21)),
    ((23, 21), (22, 22), (7, 22), (7, 21)),
]


def running(phase):
    c = Canvas(W, H)
    fy = -1 if phase in (1, 3) else 0
    front_near, front_far, back_near, back_far = RUN[phase]
    shoulder, hip = (20, 16 + fy), (9, 16 + fy)
    # Legs are too thin to outline, so they are plain grey strokes, the far
    # pair darker, each ending in a white sock.
    c.paint(stroke([shoulder, front_far], 2), [GREY_FUR[1]], outline=False)
    c.paint(stroke([hip, back_far], 2.2), [GREY_FUR[1]], outline=False)
    wag = phase % 2
    paint_flat(c, taper(curve((6, 14 + fy), (2, 10 + fy + wag), (1, 6 + wag * 2 + fy), steps=8), 3, 2.6),
               GREY_FUR)
    body = ellipse(14.5, 15.5 + fy, 8, 4.2)
    paint_flat(c, body, GREY_FUR)
    patch(c, ellipse(15, 18 + fy, 6, 2.4), body, WHITE_FUR)
    c.paint(stroke([hip, back_near], 2.6), [GREY_FUR[2]], outline=False)
    c.paint(stroke([shoulder, front_near], 2.2), [GREY_FUR[2]], outline=False)
    for paw in (front_near, back_near, front_far, back_far):
        c.put(*paw, WHITE_FUR[2])
    hachiware_head(c, 23, 10 + fy, eyes="wide")
    yarn(c, 33, 20, r=3.4, turn=phase * 2, strand=(25, 21))
    return c


idle = [sitting(tail=0), sitting(tail=1), sitting(tail=2, eyes="closed"), sitting(tail=1)]
working = [running(i) for i in range(4)]

waiting = [sitting(eyes="wide", mouth="meow"), sitting(eyes="wide")]
for f in waiting:
    glyph(f, *anchor(23, 1), INK, [(0, 0), (0, 1), (0, 2), (0, 3), (0, 5)])

done = [sitting(eyes="happy", ball=(28, 14), ball_turn=1), sitting(eyes="happy", ball=(29, 9), ball_turn=2),
        sitting(eyes="happy", ball=(30, 14), ball_turn=3)]
heart(done[1], 21, 0)
sakura(done[0], 4, 4)
sparkle(done[2], 25, 3)

failed = [sitting(eyes="squeeze", mouth="frown", ears="flat", ball=(30, 21), tangled=True),
          sitting(eyes="sad", mouth="frown", ears="flat", ball=(30, 21), tangled=True)]

working[0].emit("fluff", 6, 21)
working[2].emit("fluff", 5, 19)
waiting[0].emit("meow", 22, 6)
done[1].emit("petals", 23, 2)
failed[0].emit("fuzz", 14, 12)

# More going on in every mood (fx.py's presets).
idle[2].emit("snooze", 26, 4)
fx.every(working, "dust", 8, 22, step=2, start=1)
waiting[-1].emit("ripple", 22, 5)
done[0].emit("confetti", 22, 3)
done[-1].emit("hearts", 26, 5)
failed[-1].emit("drizzle", 18, 0)

PARTICLES = {
    "snooze": fx.bubbles(["#ffffff", "#f0e4d8", "#d8c8b8"], count=2),
    "dust": fx.dust(["#efe2cc", "#d8c4a4", "#b8a080"]),
    "ripple": fx.ripple(["#e88aa4", "#f4b0c0", "#fbd6de"]),
    "confetti": fx.confetti(["#f4b0c0", "#e88aa4", "#f2c445", "#8aa878", "#fff6e8"]),
    "hearts": fx.hearts(["#f4b0c0", "#e88aa4", "#c25a78"]),
    "drizzle": fx.drizzle(["#8aa0c4", "#5a6a8a"]),
    "fluff": {"color": [GREY_FUR[2], GREY_FUR[1]], "count": 2, "life": (0.3, 0.6), "speed": (5, 10),
              "direction": 200, "spread": 25, "gravity": -4, "size": (1, 1), "behind": True},
    "meow": {"color": [INK, GREY_FUR[1]], "count": 3, "life": (0.3, 0.5), "speed": (10, 16),
             "direction": 300, "spread": 40, "size": (1, 1)},
    "petals": {"color": ["#fff0f4", "#fbc0d0", "#e88aa4", HEART[1]], "count": 5, "life": (1.0, 1.6),
               "speed": (5, 10), "direction": 270, "spread": 60, "gravity": 3, "size": (2, 1),
               "shape": "diamond"},
    "fuzz": {"color": [YARN[2], YARN[1], YARN_LINE], "count": 5, "life": (0.5, 0.9), "speed": (4, 10),
             "direction": 270, "spread": 120, "gravity": 12, "size": (1, 1), "jitter": 3},
}

# What it says when clicked, from wherever it has rolled its yarn to.
SAYS = {
    "idle": [
        "{agent} and I are napping.",
        "{tabs} tabs open and nobody's playing with me.",
        "This yarn and I are guarding {dir}. Nya.",
        "Is it nap time? It feels like nap time.",
    ],
    "working": [
        "{agent} is chasing it too! {elapsed} so far.",
        "{command}! {elapsed} of chasing and I almost have it.",
        "Busy busy. The yarn won't catch itself.",
        "{progress}! Nearly got it!",
    ],
    "waiting": [
        "Mew! {agent} needs you!",
        "Mew! {status}.",
        "Someone's calling. Was it you? Was it me?",
    ],
    "done": [
        "{agent} answered! Come see, come see!",
        "{last} is done! Exit {exit}! Again, again!",
        "All done. I'm the best kitten.",
    ],
    "failed": [
        "{last} got all tangled up. Exit {exit}.",
        "Exit {exit}. I may have played with the wrong string.",
    ],
}

ANIMATIONS = [("idle", 2, idle), ("working", 10, working), ("waiting", 4, waiting),
     ("done", 5, done), ("failed", 2, failed)]

write(
    "themes/sprites/kitten.sprite",
    """
A hachiware kitten, drawn kawaii, and its ball of yarn: it sits flicking
its tail, chases the ball while a command runs, meows when something
waits on you, bats the yarn into the air when work is done, and ends up
tangled in it when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
)

write(
    "themes/sprites/kitten-night.sprite",
    """
The hachiware kitten with the lamp turned low.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
    recolor=LAMPLIT,
)
