"""The cozy theme's tab sprite: a mike-neko -- a calico -- loafed.

Drawn as a Japanese illustrator would draw her: a mochi of a body, a head
as wide as it, flat white with orange and brown patches, a red collar with
a gold bell. She sleeps tucked into a loaf, kneads while her tab's work
runs, raises a paw like a maneki-neko when something there waits on you,
smiles ^ ^ with a heart when the work is done, and sulks flat-eared with
her eyes screwed shut under a rain cloud when it failed.
"""

import fx
import pixel
from cozy import (LAMPLIT, CALICO_BROWN, CALICO_ORANGE, HEART, PINK, WHITE_FUR, collar, heart, neko_head, paint_flat,
                  patch, raincloud, sakura, sparkle, zed)
from pixel import Canvas, curve, ellipse, rect, taper, write

# Drawn on the grid below, at 1.4 times the pixels.
pixel.zoom(1.4)

W, H = 32, 21


def loaf(*, breathe=0.0, eyes="closed", mouth=None, ears="up", head_y=10.0, paws=(0, 0), beckon=None,
         tail=0):
    c = Canvas(W, H)
    # A mochi: rounder and shorter than a real cat would lie.
    body = ellipse(11.5, 14 - breathe * 0.5, 9, 6 + breathe) - rect(0, 20, W, 2)
    paint_flat(c, body, WHITE_FUR)
    patch(c, ellipse(7, 10.5, 5.5, 4), body, CALICO_ORANGE)
    patch(c, ellipse(13.5, 11, 2.8, 2.4), body, CALICO_BROWN)
    patch(c, ellipse(4, 16.5, 2.2, 2.4), body, CALICO_BROWN)

    # The tail curls round the front, orange at its tip.
    tip = [(14, 18.6), (15, 17.8), (13.5, 17.6)][tail]
    path = curve((3, 17), (4.5, 20.2), tip, steps=10)
    paint_flat(c, taper(path, 3.2, 2.8), WHITE_FUR)
    paint_flat(c, taper(path[-4:], 3, 2.8), CALICO_ORANGE)

    # Front paws tucked under, or one lifted to knead.
    for i, px in enumerate((17, 20.5)):
        lift = paws[i]
        paint_flat(c, ellipse(px, 18.8 - lift, 1.9, 1.3), WHITE_FUR)
        if lift:
            c.put(round(px), round(19 - lift), PINK[1])

    collar(c, 22, head_y + 4.6, 3.6)
    left_patch = ellipse(18.2, head_y - 3.4, 3.4, 2.8)
    right_patch = ellipse(26.4, head_y - 2.8, 2.2, 2)
    neko_head(c, 22, head_y, WHITE_FUR, rx=6.6, ry=5.2, ears=ears,
              ear_coats=(CALICO_ORANGE, CALICO_BROWN),
              patches=[(left_patch, CALICO_ORANGE), (right_patch, CALICO_BROWN)],
              eyes=eyes, mouth=mouth)

    # The beckoning paw, raised beside her face: a maneki-neko's.
    if beckon is not None:
        py = head_y - 1.5 - beckon * 2
        paint_flat(c, ellipse(14.5, py, 2.3, 2.5) | rect(13, round(py), 3, 5), WHITE_FUR)
        c.put(14, round(py), PINK[1])
        c.put(15, round(py), PINK[1])
    return c


# Asleep, breathing slowly, her tail tip twitching.
idle = [loaf(), loaf(breathe=0.5, tail=1), loaf(breathe=0.2, tail=2)]
zed(idle[1], 9, 2)
zed(idle[2], 6, 0, CALICO_BROWN[1])

# Kneading -- making biscuits -- while the work goes on.
working = [loaf(eyes="half", paws=(2, 0), breathe=0.2), loaf(eyes="half", paws=(0, 0)),
           loaf(eyes="half", paws=(0, 2), breathe=0.2), loaf(eyes="half", paws=(0, 0))]

# A maneki-neko: one paw raised, beckoning you over.
waiting = [loaf(eyes="open", mouth="meow", head_y=9.5, beckon=1),
           loaf(eyes="open", head_y=9.5, beckon=0)]

# ^ ^ and a heart.
done = []
for rise in range(3):
    f = loaf(eyes="happy", tail=rise % 3)
    heart(f, 7 + rise, 4 - rise, HEART)
    done.append(f)
sakura(done[1], 3, 6)
sparkle(done[2], 3, 5)

# Screwed-shut eyes, flat ears, a cloud of her own.
failed = []
for drops in range(3):
    f = loaf(eyes="squeeze", mouth="frown", ears="flat", tail=0)
    raincloud(f, 9, 2.5, drops)
    failed.append(f)

done[0].emit("petals", 10, 5)
waiting[0].emit("chime", 22, 15)
working[0].emit("fluff", 17, 17)
working[2].emit("fluff", 20, 17)
failed[0].emit("drizzle", 9, 6)

# More going on in every mood (fx.py's presets).
idle[1].emit("snooze", 26, 5)
fx.every(working, "glint", 12, 16, step=2, start=1)
waiting[-1].emit("ripple", 22, 7)
done[-1].emit("confetti", 20, 4)
done[-1].emit("hearts", 25, 5)
failed[-1].emit("puff", 23, 6)

PARTICLES = {
    "snooze": fx.bubbles(["#ffffff", "#f0e4d8", "#d8c8b8"], count=2),
    "glint": fx.sparkle(["#fffaf0", "#f2c445", "#d8a03a"], count=3, size=(3, 1), speed=(4, 10)),
    "ripple": fx.ripple(["#e88aa4", "#f4b0c0", "#fbd6de"]),
    "confetti": fx.confetti(["#f4b0c0", "#e88aa4", "#f2c445", "#8aa878", "#fff6e8"]),
    "hearts": fx.hearts(["#f4b0c0", "#e88aa4", "#c25a78"]),
    "puff": fx.smoke(["#b8aca0", "#8a7f74", "#6a6058"], count=3),
    "petals": {"color": ["#fff0f4", "#fbc0d0", "#e88aa4"], "count": 4, "life": (1.0, 1.6), "speed": (4, 8),
               "direction": 300, "spread": 50, "gravity": 3, "size": (2, 1), "shape": "diamond"},
    # The bell rings as she beckons.
    "chime": {"color": ["#fff2b0", "#f2c445"], "count": 3, "life": (0.3, 0.5), "speed": (8, 14),
              "direction": 90, "spread": 70, "size": (1, 1), "jitter": 1},
    "fluff": {"color": ["#fffaf2", "#f4b070"], "count": 2, "life": (0.4, 0.7), "speed": (3, 6),
              "direction": 270, "spread": 70, "gravity": 10, "size": (1, 1), "jitter": 1},
    "drizzle": {"color": ["#8aa0c4", "#5a6a8a"], "count": 3, "life": (0.4, 0.6), "speed": (10, 14),
                "direction": 90, "spread": 8, "gravity": 20, "size": (1, 1), "jitter": 3},
}

# What she says when clicked. She lives in a tab, so every line reports on
# the tab: a line names a fact, and is only said when that fact is known.
SAYS = {
    "idle": [
        "{agent} is curled up, waiting for you.",
        "Napping in {dir}. Nothing to report. Nya.",
        "{branch} is quiet. Purr.",
        "{last} finished with exit {exit} while I dozed.",
        "{panes} panes, one sunbeam. All calm.",
    ],
    "working": [
        "{agent} has been kneading for {elapsed}.",
        "Kneading {command}. {elapsed} of biscuits so far.",
        "{command} is still going. I'll supervise.",
        "{progress} kneaded.",
        "Busy paws for {elapsed} now.",
    ],
    "waiting": [
        "*beckons* {agent} needs you.",
        "*beckons* {status}.",
        "{command} wants you. Come, come!",
        "Nyaa? {status}.",
    ],
    "done": [
        "{agent} replied. Your turn, nya.",
        "{last} is done. Exit {exit}. Good fortune, as promised.",
        "Done: {status}. Purring.",
    ],
    "failed": [
        "{last} failed. Exit {exit}. I'm not mad, just fluffy.",
        "Exit {exit}. Knocked {last} off the table.",
        "Shaa! {status}.",
    ],
    "any": ["Curled up in {dir}.", "Guarding the {branch} branch from dogs."],
}

ANIMATIONS = [("idle", 1.5, idle), ("working", 5, working), ("waiting", 3, waiting),
     ("done", 4, done), ("failed", 3, failed)]

write(
    "themes/sprites/loaf.sprite",
    """
A mike-neko -- a calico -- loafed, drawn kawaii: she sleeps, kneads while
her tab's work runs, beckons like a maneki-neko when something waits on
you, smiles with a heart when the work is done, and sulks under a rain
cloud when it failed.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold="#5a3a2e",
    says=SAYS,
)

write(
    "themes/sprites/loaf-night.sprite",
    """
The calico with the lamp turned low.
""",
    ANIMATIONS,
    particles=PARTICLES,
    bold="#5a3a2e",
    says=SAYS,
    recolor=LAMPLIT,
)
