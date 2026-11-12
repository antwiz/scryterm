"""A pane sprite for the cyberpunk variant: a hologram skull, flickering."""

import fx
from pixel import Canvas, ellipse, hue_ramp, poly, rect, stroke, write

W, H = 24, 22
CX = 11.5

INK = "#0a0614"
HOLO = ["#3a0a2a"] + hue_ramp("#6a1450", "#ffb0d8", 4, shift=0.04, saturate=0.1)
RED = ["#33080f", "#8a1424", "#c8283a", "#ff4a4a", "#ffb0b0"]
GREEN = ["#06301a", "#127a44", "#22b066", "#3cff9a", "#b0ffd8"]
CYAN = "#7df9ff"
BEAM = ["#5a1a4a", "#3a1034"]


def skull(jaw=0, holo=HOLO, eyes="glow", grin=False, crack=False, scan=0, flicker=False, dy=0):
    c = Canvas(W, H)
    top = 1 + dy

    # The projector's beam, faint, under it.
    for y in range(17, H):
        spread = (y - 16) * 1.2
        for x in range(round(CX - spread), round(CX + spread) + 1):
            if (x + y) % 2 == 0:
                c.put(x, y, BEAM[(y - 17) // 3 % 2])
    c.paint(rect(round(CX) - 2, H - 2, 5, 2), [INK, "#3a3a48", "#5a5a6a"], roundness=1)
    c.put(round(CX), H - 2, CYAN)

    cranium = ellipse(CX, top + 6, 7, 6.5)
    cheeks = poly((CX - 6.5, top + 7), (CX + 6.5, top + 7), (CX + 5.5, top + 10), (CX + 4, top + 12.5),
                  (CX - 4, top + 12.5), (CX - 5.5, top + 10))
    c.paint(cranium | cheeks, holo, rim=holo[4], dither=0.5)

    # Sockets, and what burns in them.
    for side in (-1, 1):
        sx = CX + side * 3 - 0.5
        socket = ellipse(sx + 0.5, top + 7.5, 2.6, 2.4)
        c.fill(socket, INK)
        if eyes == "glow":
            c.dots(CYAN, (round(sx), top + 8), (round(sx) + 1, top + 8))
        elif eyes == "red":
            c.fill(socket.edge(), RED[2])
            c.dots(RED[4], (round(sx), top + 7), (round(sx) + 1, top + 7), (round(sx), top + 8),
                   (round(sx) + 1, top + 8))
        elif eyes == "happy":
            c.dots(GREEN[4], (round(sx) - 1, top + 8), (round(sx), top + 7), (round(sx) + 1, top + 7),
                   (round(sx) + 2, top + 8))
        elif eyes == "dim":
            c.put(round(sx), top + 8, holo[1])
    # Nose.
    c.fill(poly((CX - 1, top + 11), (CX + 1, top + 11), (CX, top + 9.5)), INK)

    # The jaw, which chatters by dropping away from the skull.
    jy = top + 13 + jaw
    jaw_shape = poly((CX - 4.5, jy), (CX + 4.5, jy), (CX + 3.5, jy + 3.5), (CX - 3.5, jy + 3.5))
    c.paint(jaw_shape, holo, rim=holo[4])
    for x in range(round(CX - 3), round(CX + 4), 2):
        c.put(x, top + 12, INK)
        c.put(x, jy, INK)
    if jaw:
        c.fill(rect(round(CX - 3), top + 13, 7, jaw), INK)
    if grin:
        c.dots(GREEN[3], (round(CX - 4), top + 12), (round(CX + 4), top + 12))

    if crack:
        c.fill(stroke([(CX + 1, top), (CX + 2, top + 3), (CX + 0.5, top + 5), (CX + 2, top + 7)]), INK)
        c.dots(holo[4], (round(CX + 3), top + 3), (round(CX + 2), top + 6))

    # Hologram scanlines, and one bright line that rolls down it.
    for (x, y), color in list(c.pixels.items()):
        if y < 17 and color in holo[2:]:
            if y % 3 == 0:
                c.put(x, y, holo[holo.index(color) - 1])
            if y == scan + top:
                c.put(x, y, holo[4])
    if flicker:
        for (x, y), color in list(c.pixels.items()):
            if y < 17 and (y // 2) % 3 == 1:
                c.put(x + 1, y, color)
    return c


idle = [skull(scan=s) for s in (2, 6, 10, 14)]
working = [skull(jaw=2, scan=3), skull(jaw=0, scan=7), skull(jaw=2, scan=11, flicker=True), skull(jaw=0, scan=15)]
waiting = [skull(holo=RED, eyes="red", scan=4), skull(eyes="red", flicker=True, scan=12)]
done = [skull(holo=GREEN, eyes="happy", grin=True, scan=s, dy=-1 if s == 8 else 0) for s in (4, 8, 12)]
failed = [skull(eyes="dim", crack=True, jaw=1, flicker=True, scan=-5)]

# Bursts: motes rising off the projector, data spilling from the jaw while
# it works, sparks from the crack when it failed.
idle[0].emit("motes", 11, 18)
idle[2].emit("motes", 12, 18)
working[0].emit("data", 11, 17)
working[2].emit("data", 12, 17)
done[1].emit("glee", 11, 3)
failed[0].emit("sparks", 13, 4)

# More going on in every mood (fx.py's presets).
waiting[0].emit("ripple", 12, 9)
done[0].emit("confetti", 12, 4)
done[-1].emit("sparkle", 12, 6)
failed[-1].emit("smoke", 12, 5)

PARTICLES = {
    "ripple": fx.ripple(["#ff2e88", "#c41e66", "#7a1a50"]),
    "confetti": fx.confetti(["#ff2e88", "#7df9ff", "#c264ff", "#ffd166", "#3cff9a"]),
    "sparkle": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"]),
    "smoke": fx.smoke(["#6a5a8a", "#4a3e66", "#2e2648"]),
    "motes": {"color": [HOLO[4], HOLO[3], HOLO[2], HOLO[1]], "count": 2, "life": (0.6, 1.0), "speed": (5, 9),
              "direction": 270, "spread": 25, "size": (1, 1), "jitter": 3, "behind": True},
    "data": {"color": [GREEN[4], GREEN[3], CYAN, HOLO[3]], "count": 4, "life": (0.3, 0.6), "speed": (10, 20),
             "direction": 90, "spread": 50, "gravity": 20, "size": (1, 1), "jitter": 2},
    "glee": {"color": [GREEN[4], GREEN[3], GREEN[2]], "count": 6, "life": (0.5, 0.9), "speed": (8, 18),
             "direction": 270, "spread": 90, "gravity": 25, "size": (3, 1), "shape": "plus"},
    "sparks": {"color": ["#fff6c0", "#ffe066", HOLO[3]], "count": 5, "life": (0.3, 0.6), "speed": (10, 22),
               "direction": 270, "spread": 70, "gravity": 40, "size": (1, 1)},
}

# What it says when clicked, from its pane's corner.
SAYS = {
    "idle": [
        "{agent} rests. As do I. Forever.",
        "Idle in {dir}. Ha ha ha.",
        "Even the dead get bored, choom.",
        "Another night haunting {branch}.",
    ],
    "working": [
        "{agent} has laboured {elapsed}. The grave can wait.",
        "{command}, {elapsed}. I've got all the time in the world.",
        "Rattling my bones at {command}.",
    ],
    "waiting": [
        "{agent} summons you.",
        "Rise and grind: {status}.",
        "Something needs you. Not me. I'm dead.",
    ],
    "done": [
        "{agent} has replied from beyond.",
        "{last}: exit {exit}. Ha!",
        "Clean run. Shame, I love a crash.",
    ],
    "failed": [
        "Exit {exit}! {last} is as dead as I am.",
        "{last} flatlined. Welcome to the club.",
    ],
}

write(
    "themes/sprites/skull.sprite",
    """
A hologram skull, flickering in magenta: it idles with a scanline,
chatters while a command runs, glares red when something waits on you,
grins when work is done, and cracks when it failed.
""",
    [("idle", 4, idle), ("working", 8, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 1, failed)],
    particles=PARTICLES,
    bold="#2a1040",
    says=SAYS,
)
