"""A window sprite for the fantasy variant: a treasure chest that is not one."""

import fx
import math

import pixel
from pixel import Canvas, ellipse, hue_ramp, lit_by, poly, rect, stroke, write

# Drawn on the 28x28 grid it was designed on, at 1.43 times the pixels.
pixel.zoom(1.43)

W, H = 28, 28

INK = "#1e120a"
WOOD = [INK] + hue_ramp("#3e2010", "#d89458", 6, shift=0.04, saturate=0.1)
IRON = [INK] + hue_ramp("#2a2a36", "#c8c8d4", 5, shift=0.03)
GOLD = [INK] + hue_ramp("#6a4410", "#fff4c0", 5, shift=0.05, saturate=0.15)
MOUTH = "#3a0e0c"
TONGUE = ["#3a0e0c", "#8a2a3a", "#b84a5a", "#de7a86"]
TOOTH = ["#6e6048", "#dccfae", "#fffaf0"]
EYE = ["#3a0e0c", "#c8b23a", "#f2e070", "#fffbd0"]
STAR = ["#c0913a", "#f2d27a", "#fff6d8"]


def grain(x, y):
    """Planks: a dark seam every few rows, and knots and streaks in them."""
    if y % 5 == 4:
        return -0.35
    return -0.12 if (x * 3 + y * 7) % 11 == 0 else 0.05 * ((x + 2 * y) % 7 == 0)


def teeth(c, y, x0, x1, down):
    for x in range(x0, x1, 3):
        if down:
            c.dots(TOOTH[1], (x, y), (x + 1, y), (x, y + 1))
            c.put(x + 1, y + 1, TOOTH[0])
            c.put(x, y, TOOTH[2])
        else:
            c.dots(TOOTH[1], (x, y), (x + 1, y), (x + 1, y - 1))
            c.put(x, y - 1, TOOTH[0])


def chest(gap=0, tilt=0, dy=0, eye=None, tongue=False, base_dy=0, lolling=False):
    """The chest with its lid raised `gap` pixels; `tilt` lifts the lid's right end."""
    c = Canvas(W, H)
    base_top = 17 + dy + base_dy
    lid_bottom = base_top - gap

    # Inside: a mouth, opened as far as the lid is.
    if gap > 0:
        c.fill(rect(3, lid_bottom, 22, gap + 1), MOUTH)
        if tongue:
            c.paint(ellipse(14, base_top, 6, 2.5) & rect(0, 0, W, base_top + 1), TONGUE, roundness=2)
            c.fill(stroke([(14, base_top - 1), (15, base_top)]), TONGUE[1])
    # The base: planks bound in iron, standing on the ground.
    base = rect(2, base_top, 24, H - base_top)
    c.paint(base, WOOD, roundness=3, texture=grain, dither=0.4)
    for y in range(base_top + 3, H - 1, 3):
        c.fill(stroke([(3, y), (24, y)]), WOOD[1])
    for x in (5, 21):
        c.paint(rect(x, base_top, 2, H - base_top), IRON, roundness=1, dither=0.4)
        c.dots(IRON[4], (x, base_top + 2), (x, base_top + 6))
    if gap > 0:
        teeth(c, base_top, 4, 24, down=False)

    # The lid: a barrel top, hinged at the back.
    lid = poly((2, lid_bottom), (2, lid_bottom - 5), (5, lid_bottom - 8 - tilt * 0.3), (22, lid_bottom - 8 - tilt),
               (25, lid_bottom - 5 - tilt), (25, lid_bottom - tilt))
    c.paint(lid, WOOD, roundness=3, texture=grain, dither=0.4)
    c.fill(stroke([(3, lid_bottom - 4), (24, lid_bottom - 4 - tilt * 0.8)]), WOOD[1])
    for x in (5, 21):
        t = tilt * (x - 2) / 23
        c.paint(poly((x, lid_bottom - t), (x, lid_bottom - 7 - t), (x + 2, lid_bottom - 8 - t),
                     (x + 2, lid_bottom - t)), IRON, roundness=1)
    if gap > 0:
        teeth(c, lid_bottom, 4, 24, down=True)
    if gap > 0 and eye:
        ex = 14 + {"left": -2, "center": 0, "right": 2, "shut": 0}[eye]
        ey = lid_bottom + gap / 2 + 0.5
        if eye == "shut":
            c.fill(stroke([(ex - 2, ey), (ex + 2, ey)]), EYE[2])
        else:
            c.paint(ellipse(ex, ey, 3.6, 2.6), [TOOTH[0]] + EYE[1:], roundness=2)
            c.fill(rect(ex, round(ey - 1), 1, 3), INK)
        c.put(ex - 1, round(ey - 1), EYE[3])

    if lolling:
        c.paint(poly((15, base_top - 1), (19, base_top - 1), (19, base_top + 4), (17, base_top + 5),
                     (15, base_top + 3)), TONGUE, roundness=1.5)
        c.put(17, base_top + 1, TONGUE[1])

    # The lock plate, the one honest-looking thing about it.
    lt = tilt * 0.5
    c.paint(rect(12, round(lid_bottom - 3 - lt), 4, 5), GOLD, roundness=1.5)
    c.dots(INK, (13, round(lid_bottom - 1 - lt)), (14, round(lid_bottom - 1 - lt)), (13, round(lid_bottom - lt)))
    return c


def coin(c, x, y, face=True):
    if face:
        c.paint(ellipse(x, y, 2, 2), GOLD, roundness=1.5)
        c.put(round(x), round(y), GOLD[1])
    else:
        c.paint(ellipse(x, y, 0.8, 2), GOLD, roundness=1)


def star(c, x, y):
    c.dots(STAR[1], (x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1))
    c.put(x, y, STAR[2])


# Sitting still, and just once letting its teeth show.
idle = [chest(), chest(), chest(gap=1), chest()]

# Chomping: wide, half, shut with a bounce, half.
working = [chest(gap=6, tongue=True, dy=-1), chest(gap=3, tongue=True), chest(base_dy=0, dy=1),
           chest(gap=3, tongue=True)]

# An eye opens in the dark and looks you over.
waiting = [chest(gap=9, eye="center"), chest(gap=9, eye="left"), chest(gap=9, eye="right"),
           chest(gap=9, eye="shut")]

# Spitting out a coin.
done = [chest(gap=6, tongue=True), chest(gap=4), chest(gap=1), chest()]
coin(done[0], 14, 13)
coin(done[1], 21, 5, face=False)
coin(done[2], 25, 4)
star(done[3], 22, 2)
coin(done[3], 26, 7, face=False)

# Slammed shut, crooked, seeing stars.
failed = [chest(gap=2, lolling=True)]
for x, y in ((5, 3), (14, 1), (22, 3)):
    star(failed[0], x, y)

# Bursts: splinters when it chomps shut, a spray of coins when it is
# done, and drool while it waits.
working[2].emit("splinter", 14, 16)
done[0].emit("coins", 14, 13)
waiting[0].emit("drool", 11, 17)
waiting[2].emit("drool", 17, 17)
failed[0].emit("stars", 14, 6)

# More going on in every mood (fx.py's presets).
idle[2].emit("twinkle", 14, 15)
fx.every(working, "dust", 14, 27, step=2)
waiting[1].emit("ripple", 14, 10)
done[1].emit("confetti", 14, 10)
done[2].emit("sparkle", 14, 12)
failed[-1].emit("smoke", 14, 8)

PARTICLES = {
    "twinkle": fx.sparkle(["#fff6d8", "#f2d27a", "#c0913a"], count=2, speed=(2, 5), gravity=4, size=(3, 1)),
    "dust": fx.dust(["#e2cfa8", "#c4a87a", "#9a7a50"], direction=270, spread=80),
    "ripple": fx.ripple(["#f2d27a", "#c0913a", "#8a6216"]),
    "confetti": fx.confetti(["#f2d27a", "#c0913a", "#a5301b", "#3d6c4f", "#fff6d8"]),
    "sparkle": fx.sparkle(["#fff6d8", "#f2d27a", "#c0913a"]),
    "smoke": fx.smoke(["#b4ab98", "#8a8274", "#5e574c"]),
    "splinter": {"color": [WOOD[5], WOOD[4], WOOD[3]], "count": 4, "life": (0.3, 0.6), "speed": (12, 24),
                 "direction": 270, "spread": 70, "gravity": 60, "size": (1, 1), "jitter": 4},
    "coins": {"color": [GOLD[5], GOLD[4], GOLD[3], GOLD[4], GOLD[2]], "count": 7, "life": (0.8, 1.3),
              "speed": (20, 36), "direction": 270, "spread": 45, "gravity": 70, "size": (2, 2), "jitter": 1},
    "drool": {"color": [TONGUE[3], TONGUE[2], TONGUE[1]], "count": 1, "life": (0.6, 0.9), "speed": (2, 4),
              "direction": 90, "spread": 5, "gravity": 30, "size": (1, 1)},
    "stars": {"color": [STAR[2], STAR[1], STAR[0]], "count": 4, "life": (0.6, 1.0), "speed": (6, 12),
              "direction": 270, "spread": 90, "gravity": 0, "size": (3, 1), "shape": "plus", "jitter": 3},
}

# What it says when clicked. It is definitely just a chest.
SAYS = {
    "idle": [
        "{agent} is in the chest. Probably.",
        "I am definitely a normal chest.",
        "Nothing in {dir} worth eating. Pity.",
        "Open me. I dare you.",
    ],
    "working": [
        "{agent} has rummaged for {elapsed}.",
        "{command}, {elapsed} in. I could eat an adventurer in that time.",
        "Chewing on {command}...",
    ],
    "waiting": [
        "{agent} wants a key. Yours.",
        "Come closer... {status}.",
        "Something needs you. Lean in. Closer.",
    ],
    "done": [
        "{agent} found something. Open me.",
        "{last}: exit {exit}. Tasty.",
        "Delicious. More commands, please.",
    ],
    "failed": [
        "{last} gave me heartburn. Exit {exit}.",
        "Exit {exit}. Spat it right out.",
    ],
}

ANIMATIONS = [("idle", 4, idle), ("working", 6, working), ("waiting", 4, waiting),
     ("done", 6, done), ("failed", 1, failed)]

write(
    "themes/sprites/mimic.sprite",
    """
A treasure chest that is not one: it sits still, chomps while a command
runs, opens an eye on you when something waits, spits a coin when work is
done, and slams shut, dazed, when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
)

write(
    "themes/sprites/mimic-night.sprite",
    """
The mimic after dark: its wood and iron in shadow, edged in candlelight, its
gold and its eye catching what light there is.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold=INK,
    says=SAYS,
    recolor=lit_by((0.70, 0.68, 0.74), edges={INK: "#8a6a3e"}, keep=GOLD[1:] + EYE + STAR),
)
