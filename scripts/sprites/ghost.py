"""The cyberpunk theme's tab sprite: a glitch ghost that streaks across a tab."""

import fx
import math
import random

import pixel
from pixel import Canvas, ellipse, hue_ramp, poly, rect, write

# Drawn on the 18x16 grid it was designed on, at 1.4 times the pixels: it
# lives in a bar 34 points tall.
pixel.zoom(1.4)

W, H = 18, 16

INK = "#0a0614"
BODY = ["#1a0f33"] + hue_ramp("#3e2478", "#f0e0ff", 5, shift=0.05, saturate=0.1)
RED = ["#33080f", "#8a1424", "#d02a3a", "#ff5a5a", "#ffc0c0"]
CYAN = "#7df9ff"
CYAN_DIM = "#2ec4d0"
TRAIL = ["#5a3a9a", "#3a2470", "#24164a"]
STATIC = ["#7df9ff", "#ff2e88", "#c264ff", "#e8e8ff"]


def ghost(dy=0, wave=0, body=BODY, eyes="open", mouth=None, trail=0, lean=0):
    c = Canvas(W, H)
    x0 = 9.5 + lean
    top = 2 + dy

    # A trail of afterimages behind it while it moves.
    for i in range(trail):
        tx = round(x0 - 7 - i * 2)
        for y in range(top + 3 + i, top + 11 - i, 2):
            c.put(tx, y, TRAIL[min(i, 2)])
            c.put(tx + 1, y + 1, TRAIL[min(i + 1, 2)])

    # A dome over a sheet that hangs in scallops, swaying with `wave`.
    head = ellipse(x0, top + 5, 5.5, 5.5)
    hem = []
    for i in range(23):
        x = x0 - 5.5 + i * 0.5
        hem.append((x, top + 10.5 + 2.5 * abs(((i + wave * 2) % 8) / 4 - 1)))
    sheet = poly((x0 - 5.5, top + 5), (x0 + 5.5, top + 5), *reversed(hem))
    c.paint(head | sheet, body, rim=CYAN, dither=0.5)

    # Scanlines: a hologram, not a sheet.
    for (x, y), color in list(c.pixels.items()):
        if (y + dy) % 3 == 2 and color in body[2:]:
            c.native(x, y, body[body.index(color) - 1])

    ex, ey = round(x0 - 2.5 + lean * 0.5), top + 5
    if eyes == "open":
        for x in (ex, ex + 4):
            c.paint(rect(x, ey - 1, 2, 3), [INK, INK], roundness=1)
            c.put(x + 1, ey - 1, CYAN)
    elif eyes == "wide":
        for x in (ex, ex + 4):
            c.fill(rect(x, ey - 1, 2, 3), INK)
            c.dots(RED[4], (x, ey), (x + 1, ey))
    elif eyes == "happy":
        for x in (ex, ex + 4):
            c.dots(INK, (x - 1, ey + 1), (x, ey), (x + 1, ey), (x + 2, ey + 1))
    elif eyes == "x":
        for x in (ex, ex + 4):
            c.dots(INK, (x, ey - 1), (x + 1, ey), (x, ey + 1), (x - 1, ey), (x - 1, ey - 1), (x + 1, ey + 1),
                   (x + 1, ey - 1), (x - 1, ey + 1))
    if mouth == "smile":
        c.dots(INK, (ex + 1, ey + 3), (ex + 2, ey + 4), (ex + 3, ey + 4), (ex + 4, ey + 3))
    elif mouth == "o":
        c.fill(ellipse(ex + 2.5, ey + 3.5, 1.2, 1.4), INK)
    return c


def static(c, seed, amount=0.35):
    """Breaks the ghost into noise: pixels dropped, shifted and miscoloured."""
    rng = random.Random(seed)
    out = Canvas(c.width, c.height, native=True)
    for (x, y), color in c.pixels.items():
        roll = rng.random()
        if roll < amount * 0.5:
            continue
        if roll < amount:
            out.native(x + rng.choice((-2, -1, 1, 2)), y, rng.choice(STATIC))
        else:
            out.native(x, y, color)
    return out


idle = [ghost(dy=0, wave=0), ghost(dy=1, wave=1), ghost(dy=1, wave=2), ghost(dy=0, wave=3)]
working = [ghost(wave=i, trail=3, lean=1, mouth="o" if i % 2 else None) for i in range(4)]
waiting = [ghost(body=RED, eyes="wide", mouth="o", wave=0), ghost(eyes="wide", wave=2, dy=1)]
done = [ghost(eyes="happy", mouth="smile", wave=0), ghost(eyes="happy", mouth="smile", dy=-1, wave=1),
        ghost(eyes="happy", mouth="smile", wave=2)]
base = ghost(eyes="x", wave=0)
failed = [static(base, 1, 0.2), static(base, 2, 0.45), static(base, 3, 0.7), base]

# Bursts. It paces, and a burst stays where it was thrown, so ectoplasm
# dripped while it works is left behind as a trail.
for f in working:
    f.emit("ecto", 6, 14)
waiting[0].emit("alarm", 9, 7)
failed[1].emit("static", 9, 8)

# More going on in every mood (fx.py's presets).
idle[1].emit("motes", 9, 3)
waiting[1].emit("ripple", 9, 7)
done[-1].emit("confetti", 9, 4)
failed[-1].emit("smoke", 9, 6)

PARTICLES = {
    "motes": fx.bubbles(["#e8ffff", "#7df9ff", "#c264ff"], count=2, size=(1, 2)),
    "ripple": fx.ripple(["#ff2e88", "#c41e66", "#7a1a50"], size=(1, 9)),
    "confetti": fx.confetti(["#ff2e88", "#7df9ff", "#c264ff", "#ffd166", "#3cff9a"], count=10),
    "smoke": fx.smoke(["#6a5a8a", "#4a3e66", "#2e2648"]),
    "ecto": {"color": [BODY[4], BODY[3], BODY[2], TRAIL[2]], "count": 2, "life": (0.5, 0.9),
             "speed": (1, 4), "direction": 90, "spread": 30, "gravity": 12, "size": (2, 1), "jitter": 3,
             "behind": True},
    "alarm": {"color": [RED[4], RED[3], RED[2]], "count": 5, "life": (0.2, 0.4), "speed": (12, 18),
              "direction": 0, "spread": 180, "size": (1, 1), "jitter": 2},
    "static": {"color": STATIC, "count": 8, "life": (0.2, 0.5), "speed": (10, 24), "direction": 0,
               "spread": 180, "size": (1, 1), "jitter": 4},
}

# What it says when clicked. It lives in a tab, so every line reports on
# the tab: a line names a fact, and is only said when that fact is known.
SAYS = {
    "idle": [
        "{agent} haunts this tab, quietly.",
        "Node {dir}: idle. No packets, no problems.",
        "Haunting {branch}. Nobody has pushed in a while.",
        "Last job {last} exited {exit}. Logged it.",
        "{panes} panes on this channel. All dark.",
    ],
    "working": [
        "{agent} has been possessed for {elapsed}.",
        "{command} running: {elapsed} on the clock.",
        "Tracing {command}... {progress}.",
        "{progress} uploaded. Keep the line open.",
        "{command} still in the pipe after {elapsed}.",
        "Job on the wire for {elapsed}. Holding the line.",
    ],
    "waiting": [
        "{agent} calls to you from beyond...",
        "Interrupt: {status}.",
        "{command} is blocked on you, choom.",
        "Ping from the grid: {status}.",
    ],
    "done": [
        "{agent} has whispered its answer.",
        "{last} exited {exit}. Clean run.",
        "Job done: {status}.",
    ],
    "failed": [
        "{last} crashed out. Exit code {exit}.",
        "Exit {exit}. {last} flatlined.",
        "Error on the line: {status}.",
    ],
    "any": [
        "Jacked into {dir}.",
        "Branch {branch}, signal steady.",
    ],
}

write(
    "themes/sprites/ghost.sprite",
    """
A glitch ghost: it bobs while idle, streaks along while a command runs,
flashes red when something waits on you, smiles when work is done, and
breaks up into static when it failed.
""",
    [("idle", 3, idle), ("working", 8, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 8, failed)],
    particles=PARTICLES,
    bold="#2a1040",
    says=SAYS,
)
