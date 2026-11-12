"""The cyberpunk theme's pane sprite: a hover drone with a neon visor."""

import fx
import random

from pixel import Canvas, ellipse, hue_ramp, poly, rect, stroke, write

W, H = 24, 20
CX = 11.5

INK = "#07050d"
HULL = [INK] + hue_ramp("#2a2448", "#c8bcf0", 5, shift=0.05, saturate=0.1)
RIM = "#ff2e88"
TRIM = [INK, "#3a1838", "#7a2a62", "#c23a8a", "#ff6ab0"]
VISOR = ["#062a30", "#0e6670", "#2ec4d0", "#7df9ff", "#e8ffff"]
RED = ["#3a0810", "#8a1424", "#ff3b3b", "#ff8a8a", "#fff0f0"]
GREEN = ["#06301a", "#127a44", "#3cff9a", "#b0ffd8", "#f0fff6"]
ROTOR = "#7df9ff"
ROTOR_DIM = "#3a6a80"
THRUST = ["#c264ff", "#7df9ff", "#e8ffff"]
SPARK = ["#ffe066", "#fff6c0"]


def drone(dy=0, rotor=0, visor=VISOR, look=0, thrust=1, tilt=0, broken=False, eye="scan"):
    c = Canvas(W, H)
    hy = 10 + dy

    # Struts out to the rotors, and the rotors' blur above them.
    for side in (-1, 1):
        hub = (CX + side * 9, hy - 3 + tilt * side)
        c.fill(stroke([(CX + side * 4, hy - 1 + tilt * side * 0.5), hub], 2), HULL[2])
        c.fill(stroke([(CX + side * 4, hy - 1.5 + tilt * side * 0.5), (hub[0], hub[1] - 0.5)]), HULL[3])
        c.paint(rect(round(hub[0]) - 1, round(hub[1]) - 1, 3, 2), [TRIM[1], TRIM[3], TRIM[4]], roundness=1)
        ry = round(hub[1] - 2)
        hx = round(hub[0])
        if broken:
            c.dots(ROTOR_DIM, (hx - 2, ry + 1), (hx - 1, ry), (hx + 2, ry))
        else:
            # Blades as a blur, long on one beat and short on the next.
            span = (3, 1, 2)[(rotor + (side > 0)) % 3]
            for x in range(-span, span + 1):
                c.put(hx + x, ry, ROTOR if abs(x) < span else ROTOR_DIM)
            c.put(hx, ry + 1, HULL[2])

    # The body: a sphere with a seam and a lens.
    body = ellipse(CX, hy, 6.2, 6)
    c.paint(body, HULL, rim=RIM, dither=0.5)
    # Panel lines and a vent, so it reads as machined rather than a ball.
    c.fill(stroke([(CX - 4, hy - 3), (CX - 1, hy - 5)]), HULL[2])
    for x in (CX + 3, CX + 4.5):
        c.fill(stroke([(x, hy + 0.5), (x, hy + 1.5)]), HULL[1])
    c.fill(stroke([(CX - 5, hy + 2.5), (CX + 5, hy + 2.5)]), HULL[1])
    c.dots(HULL[4], (round(CX - 3), round(hy - 4)), (round(CX - 4), round(hy - 3)))

    ex, ey = CX + 0.5, hy - 0.5
    c.paint(ellipse(ex, ey, 3.4, 3.4), [INK, "#1a1628", "#262038"], roundness=2)
    lens = ellipse(ex, ey, 2.4, 2.4)
    if eye == "scan":
        c.paint(lens, [visor[0]] + visor[1:3], outline=True, roundness=2)
        px = round(ex - 0.5 + look)
        c.dots(visor[3], (px, round(ey - 0.5)), (px + 1, round(ey - 0.5)), (px, round(ey + 0.5)), (px + 1, round(ey + 0.5)))
        c.put(px, round(ey - 0.5), visor[4])
    elif eye == "wide":
        c.paint(lens, [visor[1]] + visor[2:5], roundness=2, steps=[0.2, 0.6])
        c.put(round(ex - 1), round(ey - 1), visor[4])
    elif eye == "happy":
        x0, y0 = round(ex - 2), round(ey)
        c.dots(visor[3], (x0, y0 + 1), (x0 + 1, y0), (x0 + 2, y0 - 1), (x0 + 3, y0), (x0 + 4, y0 + 1))
        c.dots(visor[2], (x0 + 1, y0 + 1), (x0 + 3, y0 + 1))
    elif eye == "x":
        x0, y0 = round(ex - 1), round(ey - 1)
        c.dots(visor[2], (x0, y0), (x0 + 2, y0), (x0 + 1, y0 + 1), (x0, y0 + 2), (x0 + 2, y0 + 2))

    # Antenna with a status light.
    c.fill(stroke([(CX - 2, hy - 5), (CX - 3, hy - 8)]), HULL[3])
    c.put(round(CX - 3), round(hy - 9), visor[3])

    # A thruster under the body.
    if thrust:
        c.paint(rect(round(CX) - 1, round(hy + 5), 3, 2), TRIM, roundness=1)
        for i in range(thrust):
            y = round(hy + 7 + i)
            c.put(round(CX), y, THRUST[2] if i == 0 else THRUST[1] if i == 1 else THRUST[0])
            if i == 1:
                c.dots(THRUST[0], (round(CX) - 1, y), (round(CX) + 1, y))
    return c


def sparks(c, seed, count=4):
    rng = random.Random(seed)
    for _ in range(count):
        x, y = rng.randint(4, 19), rng.randint(3, 15)
        c.put(x, y, rng.choice(SPARK))


# Hovering, glancing left and right.
idle = [drone(look=-1), drone(look=-1, dy=1, rotor=1), drone(look=0, rotor=2),
        drone(look=1, dy=1), drone(look=1, rotor=1), drone(look=0, dy=1, rotor=2)]

# Spun up: rotors blurring, the eye sweeping, thruster lit.
working = [drone(rotor=0, look=-1, thrust=3), drone(rotor=1, look=0, thrust=2, dy=-1),
           drone(rotor=2, look=1, thrust=3), drone(rotor=0, look=0, thrust=2, dy=-1)]

# The visor flashes red.
waiting = [drone(visor=RED, eye="wide", thrust=2), drone(visor=VISOR, eye="wide", rotor=1, dy=1, thrust=2)]

# Bouncing, a green smile across the visor.
done = [drone(visor=GREEN, eye="happy", dy=1), drone(visor=GREEN, eye="happy", dy=-2, rotor=1, thrust=3),
        drone(visor=GREEN, eye="happy", dy=0, rotor=2)]

# Shorted out: listing, rotors stopped, sparking.
failed = [drone(visor=RED, eye="x", tilt=1, dy=2, broken=True, thrust=0)]
sparks(failed[0], 3)

# Bursts: exhaust while it works, red alarm pixels while it waits,
# confetti when it is done, sparks when it shorts out.
for f in working:
    f.emit("exhaust", 11, 17)
waiting[0].emit("alarm", 12, 10)
done[1].emit("confetti", 12, 4)
failed[0].emit("sparks", 13, 11)

# More going on in every mood (fx.py's presets).
idle[0].emit("blink", 12, 6)
fx.every(working, "trail", 12, 17, step=2, start=1)
waiting[-1].emit("ripple", 12, 9)
done[-1].emit("sparkle", 12, 7)
failed[-1].emit("smoke", 12, 9)

PARTICLES = {
    "blink": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"], count=2, direction=90, speed=(2, 5), gravity=6, size=(3, 1)),
    "trail": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"], count=3, direction=90, spread=25, speed=(6, 12), gravity=10, size=(3, 1)),
    "ripple": fx.ripple(["#ff2e88", "#c41e66", "#7a1a50"]),
    "sparkle": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"], direction=90, spread=80, speed=(5, 12), gravity=20),
    "smoke": fx.smoke(["#6a5a8a", "#4a3e66", "#2e2648"], direction=10, spread=40),
    "exhaust": {"color": [THRUST[2], THRUST[1], THRUST[0], "#3a2470"], "count": 2, "life": (0.25, 0.45),
                "speed": (14, 24), "direction": 90, "spread": 15, "size": (2, 1), "behind": True},
    "alarm": {"color": [RED[4], RED[3], RED[2]], "count": 6, "life": (0.25, 0.4), "speed": (12, 20),
              "direction": 0, "spread": 180, "size": (1, 1), "jitter": 3},
    "confetti": {"color": [VISOR[3], RIM, GREEN[2], "#ffd166", "#c264ff"], "count": 9, "life": (0.6, 1.1),
                 "speed": (12, 26), "direction": 270, "spread": 75, "gravity": 40, "size": (1, 1), "jitter": 2},
    "sparks": {"color": [SPARK[1], SPARK[0], "#ff8a3a"], "count": 6, "life": (0.3, 0.7), "speed": (10, 24),
               "direction": 270, "spread": 120, "gravity": 45, "size": (1, 1), "jitter": 2},
}

# What it says when clicked, about the pane it hovers over.
SAYS = {
    "idle": [
        "{agent} on standby.",
        "Hovering over {dir}. Battery at 97%.",
        "Scanning for input... none detected.",
        "Standing by on {branch}.",
    ],
    "working": [
        "{agent} processing: {elapsed} elapsed.",
        "{command}: {elapsed} elapsed. Telemetry nominal.",
        "Processing. Please do not swat the drone.",
        "{progress} complete. Rotors spinning.",
        "Task running for {elapsed}. Rotors holding.",
    ],
    "waiting": [
        "{agent} requests operator input.",
        "Alert: {status}.",
        "Operator input required.",
    ],
    "done": [
        "{agent} returned a response. Your move, operator.",
        "{last} complete, exit {exit}. Returning to base.",
        "Mission accomplished. Requesting a firmware treat.",
    ],
    "failed": [
        "Exit {exit}. Recommend percussive maintenance.",
        "{last} failed. Filing incident report.",
    ],
}

write(
    "themes/sprites/drone.sprite",
    """
A hover drone: looks around while idle, spins up while a command runs,
flashes its visor when something waits on you, bounces when it is done,
and shorts out when it failed.
""",
    [("idle", 3, idle), ("working", 10, working), ("waiting", 6, waiting),
     ("done", 6, done), ("failed", 1, failed)],
    particles=PARTICLES,
    bold="#2a1040",
    says=SAYS,
)
