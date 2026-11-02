"""The cyberpunk theme's window sprite: a cyber-cat, facing right."""

import pixel
from pixel import Canvas, curve, ellipse, hue_ramp, poly, rect, stroke, taper, write

# Drawn on the 32x20 grid it was designed on, at 1.5 times the pixels.
pixel.zoom(1.5)

W, H = 32, 20

INK = "#07050d"
FUR = [INK] + hue_ramp("#2a2048", "#b8a8ec", 5, shift=0.04, saturate=0.1)
FUR_FAR = [INK, "#241c3a", "#30264c", "#3e325e"]
RIM = "#ff2e88"
# Legs and tail are too thin to outline: an outline would be all of them.
LIMB = FUR[1:]
NEON = ["#0e6670", "#2ec4d0", "#7df9ff", "#e8ffff"]
MAGENTA = ["#7a1a50", "#ff2e88", "#ff8ac0"]
GLITCH = ["#ff2e88", "#7df9ff", "#c264ff"]
HEART = ["#ff2e88", "#ff8ac0"]


def fur(x, y):
    """Short strokes of fur, slanting back along the body."""
    return -0.13 if (x + 2 * y) % 5 == 0 else 0.05 * ((x + 2 * y) % 5 == 2)


def head(c, x, y, eyes="open", ears_back=False, eye_color=NEON):
    skull = ellipse(x, y, 4.3, 3.7)
    ear_tilt = 1.5 if ears_back else 0
    for ex in (x - 2.2, x + 1.8):
        ear = poly((ex - 2.4, y - 1.5), (ex - 0.6 - ear_tilt, y - 6.5 + ear_tilt * 0.6), (ex + 2.2, y - 2))
        c.paint(ear, LIMB, outline=False, roundness=1.5)
        c.dots(MAGENTA[0], (round(ex - 0.5 - ear_tilt * 0.5), round(y - 3.5 + ear_tilt * 0.4)),
               (round(ex - 0.5 - ear_tilt * 0.5), round(y - 2.5 + ear_tilt * 0.4)))
    c.paint(skull | poly((x + 2, y), (x + 5.5, y + 0.5), (x + 5, y + 2.5), (x + 2, y + 3)), FUR, rim=RIM)
    # Nose, and a neon stripe down the brow.
    c.put(round(x + 5), round(y + 0.5), MAGENTA[1])
    c.dots(NEON[1], (round(x - 1), round(y - 3)), (round(x - 1), round(y - 2)))
    ex, ey = round(x + 2), round(y - 0.5)
    if eyes == "open":
        c.dots(eye_color[2], (ex, ey), (ex + 1, ey), (ex, ey + 1))
        c.put(ex + 1, ey + 1, INK)
        c.put(ex, ey, eye_color[3])
    elif eyes == "wide":
        c.dots(eye_color[2], (ex - 1, ey), (ex, ey), (ex + 1, ey), (ex, ey - 1), (ex, ey + 1))
        c.put(ex, ey, eye_color[3] if len(eye_color) > 3 else eye_color[2])
    elif eyes == "happy":
        c.dots(eye_color[2], (ex - 1, ey + 1), (ex, ey), (ex + 1, ey + 1))
    # Whiskers.
    c.dots(FUR[4], (round(x + 6), round(y + 2)), (round(x + 7), round(y + 1)), (round(x + 7), round(y + 3)))


def collar(c, x, y):
    c.dots(MAGENTA[1], (x, y), (x + 1, y), (x + 2, y))
    c.put(x + 1, y + 1, NEON[2])


def tail_mask(points, start=2.4, end=1.4):
    return taper(points, start, end)


def sitting(tail=0, eyes="open", ears_back=False):
    c = Canvas(W, H)
    # The tail curls up behind and flicks at its tip.
    tip = [(1, 9), (2, 7), (4, 8)][tail]
    t = tail_mask(curve((10, 17), (2, 18), tip, steps=10))
    c.paint(t, LIMB, outline=False, roundness=1.5)
    c.put(round(tip[0]), round(tip[1]), NEON[2])
    c.paint(ellipse(19, 18, 1.4, 1.5) | rect(18, 13, 2, 6), FUR_FAR[1:], outline=False, roundness=1)
    haunch = ellipse(12.5, 14.5, 6, 4.8)
    chest = poly((14, 17), (16, 8), (21, 8), (22, 14), (21, 18))
    c.paint(haunch | chest, FUR, rim=RIM, texture=fur, dither=0.4)
    c.fill(stroke([(9, 12), (11, 14)]), NEON[1])
    c.fill(stroke([(11, 11), (13, 13)]), NEON[1])
    c.paint(rect(20, 12, 2, 7) | ellipse(21.5, 18.5, 1.8, 1), LIMB, outline=False, roundness=1)
    c.paint(ellipse(10, 18.5, 3, 1.2), FUR, roundness=1, rim=RIM)
    head(c, 21, 6, eyes, ears_back)
    collar(c, 19, 10)
    return c


# Paw positions for a run cycle: (front near, front far, back near, back far).
RUN = [
    ((27, 17), (23, 18), (9, 18), (5, 16)),
    ((24, 18), (26, 16), (6, 17), (9, 18)),
    ((21, 17), (27, 15), (4, 15), (11, 17)),
    ((24, 16), (24, 18), (7, 18), (7, 17)),
]


def running(phase, eyes="open"):
    c = Canvas(W, H)
    fy = -1 if phase in (1, 3) else 0
    front_near, front_far, back_near, back_far = RUN[phase]
    shoulder = (21, 11 + fy)
    hip = (9, 11 + fy)
    c.paint(stroke([shoulder, front_far], 2), FUR_FAR[1:], outline=False, roundness=1)
    c.paint(stroke([hip, back_far], 2.2), FUR_FAR[1:], outline=False, roundness=1)
    t = tail_mask(curve((7, 9 + fy), (3, 6 + fy + phase % 2), (0, 7 + (phase % 2) * 2 + fy), steps=8))
    c.paint(t, LIMB, outline=False, roundness=1.5)
    body = ellipse(15, 10.5 + fy, 9, 3.6)
    c.paint(body, FUR, rim=RIM, texture=fur, dither=0.4)
    for x in (10, 13, 16):
        c.fill(stroke([(x, 8 + fy), (x + 1, 10 + fy)]), NEON[1])
    c.paint(stroke([hip, back_near], 2.6), LIMB, outline=False, roundness=1)
    c.paint(stroke([shoulder, front_near], 2.2), LIMB, outline=False, roundness=1)
    head(c, 25, 7 + fy, eyes, ears_back=True)
    collar(c, 22, 10 + fy)
    return c


def arched(flash):
    c = Canvas(W, H)
    eye = MAGENTA if flash else NEON
    # Tail straight up, fur bristling.
    t = tail_mask([(8, 9), (6, 5), (6, 1)], 3, 1.6)
    c.paint(t, LIMB, outline=False, roundness=1.5)
    for x, y in ((6, 0), (5, 1), (7, 1)):
        c.put(x, y, NEON[2] if flash else NEON[1])
    for x in (10, 21):
        c.paint(rect(x, 10, 2, 9) | ellipse(x + 1, 18.5, 1.6, 1), LIMB, outline=False, roundness=1)
    body = poly((8, 12), (10, 7), (14, 4.5), (19, 5), (23, 9), (22, 12), (16, 10), (11, 12))
    c.paint(body, FUR, rim=RIM, texture=fur, dither=0.4)
    for x in range(10, 21, 2):
        y = 6 if 12 < x < 19 else 7
        c.put(x, y - 2, FUR[3])
        c.put(x + 1, y - 1, FUR[2])
    head(c, 25, 9, "wide", ears_back=True, eye_color=[None, None] + eye[1:3] + eye[2:3])
    # A hiss.
    c.put(30, 11, MAGENTA[1] if flash else MAGENTA[0])
    return c


def heart(c, x, y, color=HEART[0]):
    c.dots(color, (x, y), (x + 2, y), (x - 1, y + 1), (x, y + 1), (x + 1, y + 1), (x + 2, y + 1),
           (x + 3, y + 1), (x, y + 2), (x + 1, y + 2), (x + 2, y + 2), (x + 1, y + 3))
    c.put(x, y + 1, HEART[1])


def glitched(c, seed):
    """Tears the frame into horizontal slices, shifted, with colour fringes."""
    out = Canvas(c.width, c.height, native=True)
    shifts = [(0, 0), (2, 1), (-2, 0), (1, 2), (0, 0), (-1, 1)]
    for (x, y), color in c.pixels.items():
        band = (y + seed) // 3 % len(shifts)
        dx, fringe = shifts[band]
        out.native(x + dx, y, color)
        if fringe and (x + y + seed) % 5 == 0:
            out.native(x + dx - fringe, y, GLITCH[(y + seed) % 3])
    return out


idle = [sitting(tail=0), sitting(tail=1), sitting(tail=2), sitting(tail=1)]
working = [running(i) for i in range(4)]
waiting = [arched(True), arched(False)]

done = [sitting(eyes="happy", tail=1), sitting(eyes="happy", tail=2), sitting(eyes="happy", tail=1)]
heart(done[0], 27, 2)
heart(done[1], 28, 0, HEART[1])
heart(done[2], 27, 1)

base = sitting(ears_back=True, tail=0)
failed = [glitched(base, 0), base, glitched(base, 2), glitched(base, 5)]

# Bursts: dust kicked up by the back paws as it runs, neon hearts when it
# is done, a crackle of sparks when it arches, and dead pixels when it
# glitches.
working[0].emit("dust", 6, 18)
working[2].emit("dust", 5, 16)
waiting[0].emit("crackle", 15, 6)
done[0].emit("hearts", 26, 3)
failed[0].emit("pixels", 15, 10)
failed[2].emit("pixels", 12, 12)

PARTICLES = {
    "dust": {"color": [FUR[3], FUR[2], FUR[1]], "count": 3, "life": (0.3, 0.6), "speed": (6, 14),
             "direction": 200, "spread": 25, "gravity": -6, "size": (2, 1), "behind": True, "jitter": 1},
    "crackle": {"color": [NEON[3], NEON[2], MAGENTA[1]], "count": 5, "life": (0.2, 0.4), "speed": (14, 26),
                "direction": 270, "spread": 100, "size": (1, 1), "jitter": 4},
    "hearts": {"color": [HEART[1], HEART[0], MAGENTA[0]], "count": 3, "life": (0.9, 1.4), "speed": (5, 10),
               "direction": 270, "spread": 35, "gravity": -4, "size": (3, 2), "shape": "diamond"},
    "pixels": {"color": GLITCH + [FUR[2]], "count": 6, "life": (0.3, 0.7), "speed": (8, 22),
               "direction": 0, "spread": 180, "size": (2, 1), "jitter": 5},
}

# What it says when clicked, from wherever it is sitting.
SAYS = {
    "idle": [
        "{agent} is here. I am ignoring it.",
        "{tabs} tabs and not one laser pointer.",
        "Napping on {dir}. It's warm.",
        "I'd knock your config off the table, but it's on disk.",
    ],
    "working": [
        "{agent} has been typing for {elapsed}. I could do that.",
        "{command}. {elapsed}. I'm not impressed yet.",
        "Running? I'll watch. Judgmentally.",
    ],
    "waiting": [
        "{agent} wants you. So do I.",
        "Something meowed for you: {status}.",
        "Your terminal wants attention. Like me. Pet me first.",
    ],
    "done": [
        "{agent} answered. Now pet me.",
        "{last} done. You may pet me now.",
        "Exit {exit}. Purrfect.",
    ],
    "failed": [
        "Exit {exit}. I didn't do it. Probably.",
        "{last} died. Have you tried unplugging the mainframe?",
    ],
}

write(
    "themes/sprites/cat.sprite",
    """
A cyber-cat, facing right: it sits and flicks its tail, runs while a
command does, puffs up with flashing eyes when something waits on you,
purrs when work is done, and glitches when it failed.
""",
    [("idle", 4, idle), ("working", 10, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 6, failed)],
    particles=PARTICLES,
    says=SAYS,
)
