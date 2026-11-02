"""The cozy theme's window sprite: a grey kitten and its ball of yarn.

It sits by its yarn flicking its tail, chases the ball along the bottom of
the window while a command runs, meows up at you when something waits,
bats the ball into the air when the work is done, and ends up tangled in
yarn when it failed.
"""

import math

from cozy import GREY, GREY_STRIPE, HEART, INK, WHITE, YARN, anchor, cat_head, fur_stripes, glyph, heart, sparkle
import pixel
from pixel import Canvas, curve, ellipse, poly, rect, stroke, taper, write

# Drawn on the grid below, at 1.5 times the pixels.
pixel.zoom(1.5)

W, H = 38, 24
STRIPES = fur_stripes(GREY_STRIPE, every=4)
FACE_STRIPES = None
LIMB = GREY[1:]
LIMB_FAR = [INK] + GREY[1:4]


def yarn(c, x, y, r=3.6, turn=0, strand=None):
    """A ball of yarn whose wraps turn as it rolls; `strand` trails a loose end to a point."""
    if strand:
        c.fill(stroke(curve((x - r * 0.6, y + r * 0.5), ((x + strand[0]) / 2, y + r + 1), strand, steps=10)),
               YARN[2])
    c.paint(ellipse(x, y, r, r), YARN, roundness=r, dither=0.3)
    # Wraps: arcs across the ball at an angle that turns with it.
    angle = turn * math.pi / 4
    for k in (-1.4, 0, 1.4):
        for step in range(-4, 5):
            t = step / 4 * r * 0.85
            px = x + math.cos(angle) * t - math.sin(angle) * k
            py = y + math.sin(angle) * t + math.cos(angle) * k
            if math.hypot(px - x, py - y) < r - 0.6:
                c.put(round(px), round(py), YARN[1] if k else YARN[4])


def sitting(*, tail=0, eyes="open", mouth=None, ears="up", ball=(29, 20), ball_turn=0, tangled=False):
    c = Canvas(W, H)
    cx = 14
    tip = [(25, 13), (24, 11), (26, 12)][tail]
    # Too thin to outline: an outline would be all of it.
    c.paint(taper(curve((cx + 4, 21), (cx + 11, 21), tip, steps=10), 2.6, 1.8), LIMB, outline=False,
            roundness=1.2, texture=STRIPES)
    c.paint(ellipse(cx, 16.5, 6.5, 5.5) - rect(0, 22, W, 3), GREY, texture=STRIPES, dither=0.4)
    # A white bib and white socks.
    c.paint(ellipse(cx, 16, 3, 3.6), WHITE, outline=False, roundness=2)
    for px in (cx - 2.5, cx + 2.5):
        c.paint(ellipse(px, 21, 1.9, 1.3), WHITE, roundness=1)
    cat_head(c, cx, 9.5, GREY, eyes=eyes, mouth=mouth, ears=ears, r=6, ear=2.2, stripes=FACE_STRIPES)
    if ball:
        yarn(c, *ball, turn=ball_turn)
    if tangled:
        for points in (((3, 12), (12, 19), (24, 13)), ((6, 6), (14, 15), (23, 9)), ((5, 20), (14, 11), (26, 19))):
            c.fill(stroke(curve(*points, steps=14)), YARN[3])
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
    c.paint(stroke([shoulder, front_far], 2), LIMB_FAR[1:], outline=False, roundness=1)
    c.paint(stroke([hip, back_far], 2.2), LIMB_FAR[1:], outline=False, roundness=1)
    wag = phase % 2
    c.paint(taper(curve((6, 14 + fy), (2, 10 + fy + wag), (1, 6 + wag * 2 + fy), steps=8), 2.6, 1.8), LIMB,
            outline=False, roundness=1.2, texture=STRIPES)
    c.paint(ellipse(14.5, 15.5 + fy, 8, 4.2), GREY, texture=STRIPES, dither=0.4)
    c.paint(ellipse(18, 17 + fy, 3, 2.2), WHITE, outline=False, roundness=1.5)
    c.paint(stroke([hip, back_near], 2.6), LIMB, outline=False, roundness=1)
    c.paint(stroke([shoulder, front_near], 2.2), LIMB, outline=False, roundness=1)
    for paw in (front_near, back_near):
        c.put(*paw, WHITE[3])
    cat_head(c, 23, 10 + fy, GREY, eyes="wide", r=5.6, ear=2.2, ears="up")
    # The ball, rolling ahead of it.
    yarn(c, 33, 20, r=3.4, turn=phase * 2, strand=(25, 21))
    return c


idle = [sitting(tail=0), sitting(tail=1), sitting(tail=2, eyes="closed"), sitting(tail=1)]
working = [running(i) for i in range(4)]

waiting = [sitting(eyes="wide", mouth="meow"), sitting(eyes="wide")]
for f in waiting:
    glyph(f, *anchor(24, 1), INK, [(0, 0), (0, 1), (0, 2), (0, 3), (0, 5)])

done = [sitting(eyes="happy", ball=(28, 14), ball_turn=1), sitting(eyes="happy", ball=(29, 9), ball_turn=2),
        sitting(eyes="happy", ball=(30, 14), ball_turn=3)]
heart(done[1], 21, 0)
sparkle(done[2], 25, 3)

failed = [sitting(eyes="half", mouth="frown", ears="flat", ball=(30, 21), tangled=True),
          sitting(eyes="cross", mouth="frown", ears="flat", ball=(30, 21), tangled=True)]

working[0].emit("fluff", 6, 21)
working[2].emit("fluff", 5, 19)
waiting[0].emit("meow", 22, 6)
done[1].emit("hearts", 23, 2)
failed[0].emit("fuzz", 14, 12)

PARTICLES = {
    "fluff": {"color": [GREY[5], GREY[4]], "count": 2, "life": (0.3, 0.6), "speed": (5, 10),
              "direction": 200, "spread": 25, "gravity": -4, "size": (1, 1), "behind": True},
    "meow": {"color": [INK, GREY[3]], "count": 3, "life": (0.3, 0.5), "speed": (10, 16),
             "direction": 300, "spread": 40, "size": (1, 1)},
    "hearts": {"color": [HEART[2], HEART[1], HEART[0]], "count": 4, "life": (0.9, 1.4), "speed": (5, 10),
               "direction": 270, "spread": 50, "gravity": -3, "size": (2, 1), "shape": "diamond"},
    "fuzz": {"color": [YARN[4], YARN[3], YARN[2]], "count": 5, "life": (0.5, 0.9), "speed": (4, 10),
             "direction": 270, "spread": 120, "gravity": 12, "size": (1, 1), "jitter": 3},
}

# What it says when clicked, from wherever it has rolled its yarn to.
SAYS = {
    "idle": [
        "{tabs} tabs open and nobody's playing with me.",
        "This yarn and I are guarding {dir}.",
        "Is it nap time? It feels like nap time.",
    ],
    "working": [
        "{command}! {elapsed} of chasing and I almost have it.",
        "Busy busy. The yarn won't catch itself.",
        "{progress}! Nearly got it!",
    ],
    "waiting": [
        "Mew! {status}.",
        "Someone's calling. Was it you? Was it me?",
    ],
    "done": [
        "{last} is done! Exit {exit}! Again, again!",
        "All done. I'm the best kitten.",
    ],
    "failed": [
        "{last} got all tangled up. Exit {exit}.",
        "Exit {exit}. I may have played with the wrong string.",
    ],
}

write(
    "themes/sprites/kitten.sprite",
    """
A grey kitten with a white bib and its ball of yarn: it sits flicking its
tail, chases the ball while a command runs, meows when something waits on
you, bats the yarn into the air when work is done, and ends up tangled in
it when it failed.
""",
    [("idle", 2, idle), ("working", 10, working), ("waiting", 4, waiting),
     ("done", 5, done), ("failed", 2, failed)],
    particles=PARTICLES,
    says=SAYS,
)
