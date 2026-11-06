"""The fantasy theme's window sprite: the scriptorium's owl, facing out."""

import pixel
from pixel import Canvas, ellipse, hue_ramp, lit_by, poly, rect, stroke, write

# Drawn on the 28x26 grid it was designed on, at 1.43 times the pixels.
pixel.zoom(1.43)

W, H = 28, 26
CX = 13.5

INK = "#21170e"
PLUMAGE = [INK] + hue_ramp("#3e2412", "#e8b878", 6, shift=0.05, saturate=0.12)
WING = [INK] + hue_ramp("#2a1a0e", "#b07a40", 5, shift=0.05, saturate=0.1)
CHEST = ["#5a3a1e"] + hue_ramp("#a87e50", "#fbecc8", 4, shift=0.03)
DISC = ["#6e4a26"] + hue_ramp("#c8ac82", "#fff6e0", 4, shift=0.02)
BEAK = ["#3b2a18", "#a87a26", "#d9a840", "#f2d27a"]
IRIS = ["#b8741e", "#e8a33a", "#f6cf6a"]
RED = ["#7a1a12", "#c2432a", "#f06a4a"]
WHITE = "#fffaf0"
SPARK = ["#c0913a", "#f2d27a", "#fff6d8"]


def feathers(x, y):
    """Rows of overlapping feathers, a dark tip under each."""
    row = y // 3
    return -0.15 if y % 3 == 2 and (x + row * 2) % 4 in (0, 1) else 0.04 * (y % 3 == 0)


def barring(x, y):
    """Wing feathers: dark bars across them."""
    return -0.18 if (x + y) % 4 == 0 else 0


def mirror_x(x):
    return 2 * CX - x


def owl(dy=0, eyes="open", wings="rest", beak="shut", puff=0, tufts="up", look=0):
    c = Canvas(W, H)
    by = 15 + dy
    body = ellipse(CX, by, 8.5 + puff, 9 + puff * 0.5)

    # Wings behind the body when raised, so the body overlaps their roots.
    if wings in ("out", "up"):
        for side in (1, -1):
            if wings == "out":
                pts = [(7, by - 4), (1, by - 1), (0, by + 3), (2, by + 4), (3, by + 2), (5, by + 5), (8, by + 3)]
            else:
                pts = [(7, by - 3), (3, by - 9), (0, by - 11), (1, by - 7), (2, by - 4), (3, by - 2), (7, by + 1)]
            if side < 0:
                pts = [(mirror_x(x), y) for x, y in pts]
            c.paint(poly(*pts), WING, roundness=2, texture=barring, dither=0.4)
            # Primary feathers: dark bars across the wing's tip.
            for (x0, y0), (x1, y1) in zip(pts[1:4], pts[2:5]):
                c.put(round((x0 + x1) / 2), round((y0 + y1) / 2), WING[1])

    tuft_lift = 0 if tufts == "up" else 2
    for side in (1, -1):
        pts = [(7, by - 6), (5, by - 11 + tuft_lift), (6.5, by - 11 + tuft_lift), (10, by - 7)]
        if tufts == "droop":
            pts = [(7, by - 6), (4, by - 7.5), (5, by - 8.5), (10, by - 7)]
        if side < 0:
            pts = [(mirror_x(x), y) for x, y in pts]
        c.paint(poly(*pts), PLUMAGE, roundness=1.5)

    c.paint(body, PLUMAGE, texture=feathers, dither=0.5)

    # The chest, barred with small chevrons in rows.
    chest = ellipse(CX, by + 3.5, 5.5 + puff, 5) & body
    c.paint(chest, CHEST, roundness=3)
    for row, y in enumerate(range(round(by + 1), round(by + 8), 2)):
        for x in range(round(CX - 5 + row % 2), round(CX + 5), 3):
            # The chest is a mask at full resolution; these are design pixels.
            if all((round(pixel._z(px)), round(pixel._z(py))) in chest for px, py in ((x, y), (x + 1, y + 1))):
                c.dots(CHEST[1], (x, y), (x + 1, y + 1), (x + 2, y))

    # The facial disc: two pale rounds meeting at the beak.
    disc = ellipse(CX - 3.8, by - 3, 4.3, 3.9) | ellipse(CX + 3.8, by - 3, 4.3, 3.9)
    c.paint(disc, DISC, roundness=2.5, dither=0.5)
    c.fill(stroke([(CX - 1, by - 6), (CX - 0.5, by - 2)]), DISC[0])
    c.fill(stroke([(CX + 1, by - 6), (CX + 0.5, by - 2)]), DISC[0])

    for side in (-1, 1):
        ex = round(CX + side * 3.8 - 0.5)
        ey = round(by - 3)
        if eyes in ("open", "red"):
            ramp = IRIS if eyes == "open" else RED
            c.paint(ellipse(ex + 0.5, ey + 0.5, 2.9, 2.9), [INK] + ramp, roundness=2,
                    steps=None if eyes == "open" else [0.1, 0.5])
            px = ex + look
            if eyes == "open":
                c.dots(INK, (px, ey), (px + 1, ey), (px, ey + 1), (px + 1, ey + 1))
                c.put(px, ey, WHITE)
            else:
                # Glaring: a slit of pupil in a lit red eye.
                c.dots(INK, (px, ey), (px, ey + 1))
                c.dots(WHITE, (px + 1, ey - 1))
        elif eyes == "half":
            c.paint(ellipse(ex + 0.5, ey + 1, 2.9, 1.8), [INK] + IRIS, roundness=1)
            c.fill(stroke([(ex - 2, ey - 0.5), (ex + 3, ey - 0.5)]), DISC[0])
            c.dots(INK, (ex, ey + 1), (ex + 1, ey + 1))
        elif eyes == "closed":
            c.fill(stroke([(ex - 1.5, ey + 0.5), (ex + 2.5, ey + 0.5)]), INK)
        elif eyes == "happy":
            c.dots(INK, (ex - 1, ey + 1), (ex, ey), (ex + 1, ey), (ex + 2, ey + 1))
        elif eyes == "sad":
            c.paint(ellipse(ex + 0.5, ey + 1.5, 2.9, 1.6), [INK] + IRIS, roundness=1)
            c.fill(stroke([(ex - 1.5, ey + side * 0.0 - 0.5 + (1 if side > 0 else 0)),
                           (ex + 2.5, ey - 0.5 + (0 if side > 0 else 1))]), INK)
            c.dots(INK, (ex + (1 if side < 0 else 0), ey + 1))

    if beak == "shut":
        c.paint(poly((CX - 1.5, by - 1.5), (CX + 1.5, by - 1.5), (CX, by + 2)), BEAK, roundness=1)
    else:
        c.paint(poly((CX - 1.5, by - 2), (CX + 1.5, by - 2), (CX, by)), BEAK, roundness=1)
        c.paint(poly((CX - 1, by + 0.5), (CX + 1, by + 0.5), (CX, by + 2.5)), BEAK, roundness=1)
        c.dots("#5a1a14", (round(CX - 0.5), round(by)), (round(CX + 0.5), round(by)))

    if wings == "rest":
        for side in (1, -1):
            pts = [(6.5, by - 4), (3.5, by + 1), (4, by + 6), (6, by + 7.5), (8, by + 4)]
            if side < 0:
                pts = [(mirror_x(x), y) for x, y in pts]
            c.paint(poly(*pts), WING, roundness=2, texture=barring, dither=0.4)
            for i in range(3):
                x = 5 + i if side > 0 else mirror_x(5 + i)
                c.put(round(x), round(by + 5 - i), WING[1])

    # Talons gripping the bottom edge.
    feet_y = min(H - 1, round(by + 9))
    for side in (-1, 1):
        fx = round(CX + side * 3 - 0.5)
        c.paint(rect(fx - 1, feet_y - 1, 3, 2), BEAK, roundness=1)
        c.dots(BEAK[0], (fx - 1, feet_y), (fx, feet_y), (fx + 1, feet_y))
        c.dots(BEAK[2], (fx, feet_y - 1))
    return c


def sparkle(c, x, y):
    c.dots(SPARK[1], (x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1))
    c.put(x, y, SPARK[2])


def note(c, x, y):
    # A hoot, drawn as an eighth note.
    c.fill(rect(x + 2, y, 1, 5), INK)
    c.dots(INK, (x + 3, y), (x + 4, y + 1), (x + 4, y + 2))
    c.fill(ellipse(x + 1, y + 5, 1.5, 1.1), INK)


# Blinking, with a glance aside before it.
idle = [owl(), owl(look=-1), owl(eyes="half"), owl(eyes="closed"), owl(eyes="half"), owl()]

# Flapping along the margin: wings down, out, up, out, the body rising.
working = [owl(dy=1), owl(dy=0, wings="out"), owl(dy=-1, wings="up"), owl(dy=0, wings="out")]

# Hooting, red-eyed and puffed up.
waiting = [owl(eyes="red", beak="open", puff=1), owl(eyes="red", puff=0)]
note(waiting[0], 22, 0)
note(waiting[1], 23, 2)

# A hop of delight.
done = [owl(dy=1, eyes="happy"), owl(dy=-2, eyes="happy", wings="up"),
        owl(dy=-1, eyes="happy", wings="out"), owl(dy=1, eyes="happy")]
sparkle(done[1], 3, 3)
sparkle(done[1], 24, 2)
sparkle(done[2], 2, 5)

# Drooping, a feather drifting down.
failed = [owl(dy=2, eyes="sad", tufts="droop"), owl(dy=2, eyes="sad", tufts="droop")]
for frame, (x, y) in zip(failed, ((23, 6), (24, 10))):
    frame.fill(stroke([(x, y), (x + 2, y + 2)]), PLUMAGE[3])
    frame.put(x + 2, y + 2, PLUMAGE[1])

# Bursts: down shaken loose on the upstroke, gold when it is done, and a
# feather drifting off when it failed.
working[2].emit("down", 4, 9).emit("down", 23, 9)
done[1].emit("sparkle", 13, 2)
done[2].emit("sparkle", 6, 5).emit("sparkle", 21, 5)
failed[0].emit("feather", 20, 10)

PARTICLES = {
    "down": {"color": [DISC[3], DISC[2], PLUMAGE[4], PLUMAGE[3]], "count": 3, "life": (0.9, 1.6),
             "speed": (4, 12), "direction": 90, "spread": 80, "gravity": 8, "size": (2, 1), "jitter": 2},
    "feather": {"color": [PLUMAGE[5], PLUMAGE[4], PLUMAGE[3], PLUMAGE[2]], "count": 2, "life": (1.6, 2.4),
                "speed": (3, 8), "direction": 100, "spread": 40, "gravity": 6, "size": (2, 2), "jitter": 2},
    "sparkle": {"color": ["#fff6d8", "#f2d27a", "#c0913a"], "count": 5, "life": (0.5, 0.9),
                "speed": (8, 20), "direction": 270, "spread": 80, "gravity": 25, "size": (3, 1), "shape": "plus"},
}

# What it says when clicked, keeping watch over the whole window.
SAYS = {
    "idle": [
        "{agent} perches, awaiting a question.",
        "Hoo goes there? Only {dir}.",
        "{tabs} tabs open. I keep watch over them all.",
        "Wisdom is knowing when not to press Return.",
    ],
    "working": [
        "{agent} ponders. {elapsed} of thought.",
        "{command}. {elapsed}. Patience, fledgling.",
        "Something stirs in the ledger.",
    ],
    "waiting": [
        "Whoo? {agent} asks for you.",
        "Someone in this tower needs you: {status}.",
        "Hoo-ever is waiting, it is you they wait for.",
    ],
    "done": [
        "{agent} has answered. Wisely, I trust.",
        "{last} is done. As foretold.",
        "Done. I shall add it to the chronicles.",
    ],
    "failed": [
        "{last} failed with exit {exit}. I have seen worse. Rarely.",
        "Exit {exit}. Read the scroll again, slowly.",
    ],
}

ANIMATIONS = [("idle", 6, idle), ("working", 6, working), ("waiting", 5, waiting),
     ("done", 6, done), ("failed", 1, failed)]

write(
    "themes/sprites/owl.sprite",
    """
The scriptorium's owl: blinks while you work, flaps while a command runs,
hoots red-eyed when something waits on you, hops when it is done, and
droops when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    says=SAYS,
)

write(
    "themes/sprites/owl-night.sprite",
    """
The scriptorium's owl on its night watch: moonlit, its eyes lit, and edged
in moonlight, since a dark outline is lost on a dark page.
""",
    ANIMATIONS,
    particles=PARTICLES,
    says=SAYS,
    recolor=lit_by((0.74, 0.78, 0.94), edges={INK: "#4e5474"}, keep=IRIS + RED + SPARK + [WHITE]),
)
