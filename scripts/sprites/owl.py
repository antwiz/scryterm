"""The fantasy theme's window sprite: the scriptorium's owl, facing out.

Drawn by hand as a pixel map (`art.py`), and symmetric, so only its left
half is drawn: a round brown body, pale facial discs with big amber eyes,
ear tufts, a barred chest, folded wings at its sides that open to flap.
Moods swap the eyes, beak, tufts and wings. The old owl was shaded with
feather texture and dither; at this size that read as noise.
"""

import fx
from art import check, stamp
from pixel import Canvas, lit_by, write

W, H = 30, 27
X0, Y0 = 5, 4

INK = "#3a2414"
IRIS = ["#f2b23a", "#c47a1a"]
RED = ["#e0402a", "#a01e14"]
WHITE = "#ffffff"
SPARK = ["#c0913a", "#f2d27a", "#fff6d8"]
PLUMAGE = ["#6e4626", "#9a6a3a", "#c4935a", "#e2c08a"]

P = {
    "o": INK, "d": PLUMAGE[0], "f": PLUMAGE[1], "F": PLUMAGE[2],
    "c": "#f2deb4", "C": "#d4b07a", "w": "#fbf0d6", "W": "#e2cfa8",
    "k": "#1b120a", "e": WHITE, "y": IRIS[0], "Y": IRIS[1], "r": RED[0], "R": RED[1],
    "b": "#e8a83a", "B": "#a8701c",
}


def mirrored(halves):
    """Whole rows from left halves: each row and its reflection."""
    return [half + half[::-1] for half in halves]


#                    left half, ten pixels; the right is its reflection
BODY = check("body", mirrored([
                    "...oo.....",  # 0
                    "...oFo....",  # 1
                    "...oFFoooo",  # 2
                    "....oFFFFF",  # 3
                    "...oFFffff",  # 4
                    "..oFwwwwwf",  # 5
                    "..oWwwwwww",  # 6
                    "..oWwwwwww",  # 7
                    "..oWwwwwww",  # 8
                    "..ofWwwwww",  # 9
                    ".odfWWWWWf",  # 10
                    ".oddfccccc",  # 11
                    "oddffccCcc",  # 12
                    "oddfccccCc",  # 13
                    "oddfcCcccc",  # 14
                    "oddffccccc",  # 15
                    ".oddfcccCc",  # 16
                    ".odddfcccc",  # 17
                    "..odddffff",  # 18
                    "...ooooooo",  # 19
]))
# Detail laid over the base, on both sides at once: brow feathers over the
# discs, a lit crown, and marks along the folded wings' feathers.
DETAIL = [(6, 4, "d"), (7, 4, "d"), (8, 3, "w"), (9, 2, "F"),
          (2, 12, "F"), (3, 13, "f"), (2, 15, "F"), (3, 16, "f"), (2, 17, "F")]
for x, y, key in DETAIL:
    for col in (x, 19 - x):
        BODY[y] = BODY[y][:col] + key + BODY[y][col + 1:]

DROOPED = check("drooped", mirrored([
                    "..........",  # 0
                    "..oo......",  # 1
                    "..oFFooooo",  # 2
]))
FEET = check("feet", ["......b.b..b.b......"])

# Each eye four by four, the same map for both so both catch the light
# from the top left. Left and right only differ when the face is lopsided.
EYES = {
    "open": ["wkkw", "keyk", "kyYk", "wkkw"],
    "look": ["wkkw", "ekyk", "yyYk", "wkkw"],
    "half": ["wwww", "kkkk", "kyYk", "wkkw"],
    "closed": ["wwww", "wwww", "kkkk", "wwww"],
    "happy": ["wwww", "wkkw", "kwwk", "wwww"],
    "red": ["wkkw", "kerk", "krRk", "wkkw"],
}
SAD = (["wwww", "kkkw", "kyYk", "wkkw"], ["wwww", "wkkk", "kyYk", "wkkw"])
BEAK = {"shut": ["bb", "BB"], "open": ["bb", "kk", "BB"]}

L_OUT = check("out", [
                    "....oooo",
                    "..oodddf",
                    ".oddddff",
                    "odddddfo",
                    "oddooddo",
                    ".oo..oo.",
])
L_UP = check("up", [
                    "o.......",
                    "do......",
                    "ddo.....",
                    "dddo....",
                    "fddoo...",
                    "ffddoo..",
                    ".ffdddo.",
                    "..ffddo.",
                    "...oooo.",
])


def owl(dy=0, eyes="open", wings="rest", beak="shut", tufts="up"):
    c = Canvas(W, H, native=True)
    x, y = X0, Y0 + dy
    if wings == "out":
        stamp(c, L_OUT, P, x - 6, y + 10)
        stamp(c, [r[::-1] for r in L_OUT], P, x + 18, y + 10)
    elif wings == "up":
        stamp(c, L_UP, P, x - 5, y + 3)
        stamp(c, [r[::-1] for r in L_UP], P, x + 17, y + 3)
    stamp(c, BODY, P, x, y)
    if tufts == "droop":
        stamp(c, DROOPED, P, x, y)
    if eyes == "sad":
        stamp(c, SAD[0], P, x + 5, y + 6)
        stamp(c, SAD[1], P, x + 11, y + 6)
    else:
        stamp(c, EYES[eyes], P, x + 5, y + 6)
        stamp(c, EYES[eyes], P, x + 11, y + 6)
    stamp(c, BEAK[beak], P, x + 9, y + 9)
    stamp(c, FEET, P, x, y + 20)
    return c


def sparkle(c, x, y):
    for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
        c.native(x + dx, y + dy, SPARK[1])
    c.native(x, y, SPARK[2])


def note(c, x, y):
    """A hoot, as an eighth note."""
    stamp(c, [".kk.", ".k.k", ".k..", "kk..", "kk.."], P, x, y)


# Blinking, with a glance aside before it.
idle = [owl(), owl(eyes="look"), owl(eyes="half"), owl(eyes="closed"), owl(eyes="half"), owl()]

# Flapping along the margin: wings down, out, up, out, the body rising.
working = [owl(dy=1), owl(wings="out"), owl(dy=-1, wings="up"), owl(wings="out")]

# Hooting, red-eyed.
waiting = [owl(eyes="red", beak="open", dy=-1), owl(eyes="red")]
note(waiting[0], 24, 1)
note(waiting[1], 25, 3)

# A hop of delight.
done = [owl(dy=1, eyes="happy"), owl(dy=-2, eyes="happy", wings="up"),
        owl(dy=-1, eyes="happy", wings="out"), owl(dy=1, eyes="happy")]
sparkle(done[1], 2, 2)
sparkle(done[1], 27, 2)
sparkle(done[2], 1, 6)

# Drooping, tufts flat, a feather drifting down.
failed = [owl(dy=2, eyes="sad", tufts="droop"), owl(dy=2, eyes="sad", tufts="droop")]
for frame, (qx, qy) in zip(failed, ((25, 8), (26, 12))):
    for i in range(3):
        frame.native(qx + i, qy + i, PLUMAGE[2])
    frame.native(qx + 2, qy + 2, PLUMAGE[0])

# Bursts: down shaken loose on the upstroke, gold when it is done, and a
# feather drifting off when it failed.
working[2].emit("down", 3, 12).emit("down", 26, 12)
done[1].emit("sparkle", 15, 2)
done[2].emit("sparkle", 6, 6).emit("sparkle", 24, 6)
failed[0].emit("feather", 23, 12)

DISC = ["#a88a5a", "#e2cfa8", "#fbf0d6", "#fffaf0"]
# More going on in every mood (fx.py's presets).
idle[3].emit("twinkle", 26, 3)
fx.every(working, "gust", 15, 25, step=2, start=1)
waiting[0].emit("ripple", 15, 2)
done[0].emit("confetti", 15, 4)
done[3].emit("hearts", 24, 6)
failed[1].emit("drizzle", 15, 0)

PARTICLES = {
    "twinkle": fx.sparkle(["#fff6d8", "#f2d27a", "#c0913a"], count=2, speed=(2, 5), gravity=4, size=(3, 1)),
    "gust": fx.dust(["#e2cfa8", "#c4a87a", "#9a7a50"], direction=90, spread=70),
    "ripple": fx.ripple(["#f2d27a", "#c0913a", "#8a6216"]),
    "confetti": fx.confetti(["#f2d27a", "#c0913a", "#a5301b", "#3d6c4f", "#fff6d8"]),
    "hearts": fx.hearts(["#f08a7a", "#e05a6a", "#a5301b"]),
    "drizzle": fx.drizzle(["#7fb4e0", "#4a7aa8"]),
    "down": {"color": [DISC[3], DISC[2], PLUMAGE[3], PLUMAGE[3]], "count": 3, "life": (0.9, 1.6),
             "speed": (4, 12), "direction": 90, "spread": 80, "gravity": 8, "size": (2, 1), "jitter": 2},
    "feather": {"color": [PLUMAGE[3], PLUMAGE[3], PLUMAGE[3], PLUMAGE[2]], "count": 2, "life": (1.6, 2.4),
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
    bold=INK,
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
    bold=INK,
    says=SAYS,
    recolor=lit_by((0.74, 0.78, 0.94), edges={INK: "#4e5474"}, keep=IRIS + RED + SPARK + [WHITE]),
)
