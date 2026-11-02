"""The cozy theme's tab sprite: a ginger tabby, loafed.

It sleeps tucked into a loaf, kneads while its tab's work runs, sits up
and meows when something there waits on you, slow-blinks a heart when the
work is done, and sulks flat-eared under a rain cloud when it failed.
"""

from cozy import GINGER, GINGER_STRIPE, HEART, INK, PINK, cat_head, fur_stripes, heart, raincloud, sparkle, zed
import pixel
from pixel import Canvas, curve, ellipse, rect, taper, write

# Drawn on the grid below, at 1.4 times the pixels.
pixel.zoom(1.4)

W, H = 30, 21
STRIPES = fur_stripes(GINGER_STRIPE, every=4)
LIMB = GINGER[1:]


def loaf(*, breathe=0.0, eyes="closed", mouth=None, ears="up", head_y=9.5, paws=(0, 0), tail=0,
         puffed=False):
    c = Canvas(W, H)
    body = ellipse(11.5, 13.6 - breathe * 0.5, 9.5, 6 + breathe) - rect(0, 20, W, 2)
    c.paint(body, GINGER, texture=STRIPES, dither=0.4, roundness=4)
    # Front paws tucked under, or one lifted to knead.
    for i, px in enumerate((16.5, 20)):
        lift = paws[i]
        c.paint(ellipse(px, 18.6 - lift, 1.8, 1.2), GINGER, roundness=1)
        c.put(round(px), round(19 - lift), PINK[2] if lift else GINGER[4])
    # The tail wraps round the front of the loaf, its tip flicking.
    tip = [(14, 18.5), (15, 17.5), (13.5, 17.5)][tail]
    width = 3 if puffed else 2.2
    c.paint(taper(curve((2.5, 16), (4, 20), tip, steps=10), width, width * 0.75), GINGER,
            roundness=1.2, texture=STRIPES)
    # The head barely striped: stripes on a face this small read as dirt.
    cat_head(c, 22.5, head_y, GINGER, eyes=eyes, mouth=mouth, ears=ears, r=5.6, ear=2.2,
             stripes=lambda x, y: -0.2 if y < head_y - 3 and x % 3 == 0 else 0.0)
    return c


# Asleep, breathing slowly, its tail tip twitching.
idle = [loaf(), loaf(breathe=0.5, tail=1), loaf(breathe=0.2, tail=2)]
zed(idle[1], 9, 2)
zed(idle[2], 6, 0, GINGER[1])

# Kneading -- making biscuits -- while the work goes on.
working = [loaf(eyes="half", paws=(2, 0), breathe=0.2), loaf(eyes="half", paws=(0, 0)),
           loaf(eyes="half", paws=(0, 2), breathe=0.2), loaf(eyes="half", paws=(0, 0))]

# Up and asking for you.
waiting = [loaf(eyes="wide", mouth="meow", head_y=8.5), loaf(eyes="wide", head_y=9)]

# A slow blink, a heart.
done = []
for rise in range(3):
    f = loaf(eyes="happy", tail=rise % 3)
    heart(f, 7 + rise, 4 - rise, HEART)
    done.append(f)
sparkle(done[2], 3, 5)

# Flat ears, a frown, a cloud of its own.
failed = []
for drops in range(3):
    f = loaf(eyes="half", mouth="frown", ears="flat", puffed=True, tail=0)
    raincloud(f, 9, 2.5, drops)
    failed.append(f)

done[0].emit("hearts", 10, 5)
waiting[0].emit("meow", 28, 10)
working[0].emit("fluff", 16, 17)
working[2].emit("fluff", 20, 17)
failed[0].emit("drizzle", 9, 6)

PARTICLES = {
    "hearts": {"color": [HEART[2], HEART[1], HEART[0]], "count": 3, "life": (0.9, 1.4), "speed": (4, 9),
               "direction": 300, "spread": 40, "gravity": -3, "size": (2, 1), "shape": "diamond"},
    "meow": {"color": [INK, GINGER[2]], "count": 3, "life": (0.3, 0.5), "speed": (10, 16),
             "direction": 330, "spread": 35, "size": (1, 1)},
    "fluff": {"color": [GINGER[5], GINGER[4]], "count": 2, "life": (0.4, 0.7), "speed": (3, 6),
              "direction": 270, "spread": 70, "gravity": 10, "size": (1, 1), "jitter": 1},
    "drizzle": {"color": ["#8aa0c4", "#5a6a8a"], "count": 3, "life": (0.4, 0.6), "speed": (10, 14),
                "direction": 90, "spread": 8, "gravity": 20, "size": (1, 1), "jitter": 3},
}

# What it says when clicked. It lives in a tab, so every line reports on
# the tab: a line names a fact, and is only said when that fact is known.
SAYS = {
    "idle": [
        "Napping in {dir}. Nothing to report.",
        "{branch} is quiet. Purr.",
        "{last} finished with exit {exit} while I dozed.",
        "{panes} panes, one sunbeam. All calm.",
    ],
    "working": [
        "Kneading {command}. {elapsed} of biscuits so far.",
        "{command} is still going. I'll supervise.",
        "{progress} kneaded.",
        "Busy paws for {elapsed} now.",
    ],
    "waiting": [
        "Mrrp? {status}.",
        "{command} wants you. So do I.",
        "Meow: {status}.",
    ],
    "done": [
        "{last} is done. Exit {exit}. Slow blink of approval.",
        "Done: {status}. Purring.",
    ],
    "failed": [
        "{last} failed. Exit {exit}. I'm not mad, just fluffy.",
        "Exit {exit}. Knocked {last} off the table.",
        "Hiss. {status}.",
    ],
    "any": ["Curled up in {dir}.", "Guarding the {branch} branch from dogs."],
}

write(
    "themes/sprites/loaf.sprite",
    """
A ginger tabby, loafed: it sleeps, kneads while its tab's work runs, sits
up and meows when something waits on you, slow-blinks a heart when the
work is done, and sulks flat-eared under a rain cloud when it failed.
""",
    [("idle", 1.5, idle), ("working", 5, working), ("waiting", 4, waiting),
     ("done", 4, done), ("failed", 3, failed)],
    particles=PARTICLES,
    says=SAYS,
)
