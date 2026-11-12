"""The cyberpunk theme's window sprite: a cyber-cat, facing right.

Drawn by hand as pixel maps (`art.py`): a violet cat edged in light -- a
pale rim where the light falls, magenta where it does not -- since a dark
outline vanishes on the void. Cyan eyes, a lit collar and a circuit line
down its flank. It sits, runs on two poses of its own, and bristles when
something waits on you; a failure tears the frame into glitched slices.
"""

import fx
from art import check, stamp
from pixel import Canvas, write

W, H = 28, 22

FUR = ["#2e2450", "#4a3a7a", "#6a58a8", "#8c74e0"]
NEON = ["#0e6670", "#2ec4d0", "#7df9ff", "#e8ffff"]
MAGENTA = ["#7a1a50", "#ff2e88", "#ff8ac0"]
GLITCH = ["#ff2e88", "#7df9ff", "#c264ff"]
HEART = ["#ff2e88", "#ff8ac0"]

P = {"o": FUR[3], "F": FUR[2], "f": FUR[1], "d": FUR[0], "n": MAGENTA[1], "N": MAGENTA[2],
     "c": NEON[2], "C": NEON[1], "k": "#07050d"}

#        0         1         2
#        012345678901234567890123456
SIT = check("sit", [
        "..............o.....o.....",  # 0
        ".............oNo...oNn....",  # 1
        ".............oNFoooFNn....",  # 2
        "............oFFFFFFFFFn...",  # 3
        "............oFfffffffFn...",  # 4
        "............oFfckffckfFn..",  # 5
        "............ofCcfffCcffn..",  # 6
        "............offfffnffffn..",  # 7
        ".............offkfkffdn...",  # 8
        "..............nccccccnn...",  # 9
        ".............ofdfcNcfdfn..",  # 10
        "............oFFffffffdfn..",  # 11
        "...........oFFffffffddfn..",  # 12
        "..........oFffCCCfffdfdn..",  # 13
        "..oo.....oFffffffCffdfdn..",  # 14
        ".oFFo...oFfffffffCfdfdfn..",  # 15
        ".oFn...oFfffffffffCdfdfn..",  # 16
        ".oFn..oFffffffffffdfdfdn..",  # 17
        ".oFfnnFffffffffffddfdfdn..",  # 18
        "..nFffffffffffdddddFdFdn..",  # 19
        "...nnnnnnnnnnnnnnnnnnnnn..",  # 20
])
# Detail laid over the base: glowing cyan whiskers, a dark stripe down
# the back, toes on the front paws and lights along the collar.
DETAIL = [(10, 7, "C"), (11, 7, "C"), (10, 9, "C"), (24, 6, "C"), (25, 6, "C"), (25, 8, "C"),
          (13, 12, "d"), (12, 13, "d"), (11, 15, "d"), (10, 16, "d"),
          (19, 19, "d"), (21, 19, "d"),
          (16, 9, "N"), (18, 9, "N")]
for x, y, key in DETAIL:
    SIT[y] = SIT[y][:x] + key + SIT[y][x + 1:]

# The tail's other places, over its corner of the map (0, 13).
TAILS = [
    None,
    check("tail-mid", ["______", "______", ".oo___", "oFFo__", "oFn___", "oFn___", "oFfnnF"]),
    check("tail-low", ["______", "______", "______", "______", ".ooo__", "oFFFon", ".nnnnF"]),
]
BRISTLED = check("bristled", ["o.o...", "oFo...", "oFFo..", ".oFo..", ".oFn..", ".oFn..", ".oFfnn"])
EYES = {
    "open": ["fckffckf", "CcfffCcf"],
    "happy": ["fcffffcf", "cfcffcfc"],
    "flash": ["fnkffnkf", "NnfffNnf"],
}
HISS = ["fkNNkf"]
EARS_BACK = check("ears-back", ["_______________", "_______________", "_oNNFoooFNNn..."])


def sitting(tail=0, eyes="open", ears_back=False, hiss=False, bristle=False):
    c = Canvas(W, H, native=True)
    stamp(c, SIT, P, 1, 1)
    if TAILS[tail]:
        stamp(c, TAILS[tail], P, 1, 14)
    if bristle:
        stamp(c, BRISTLED, P, 1, 14)
    if ears_back:
        stamp(c, EARS_BACK, P, 13, 1)
    stamp(c, EYES[eyes], P, 15, 6)
    if hiss:
        stamp(c, HISS, P, 15, 9)
    return c


#        0         1         2
#        0123456789012345678901234567
RUN_BODY = check("run", [
        "...................o...o....",  # 0
        "o.................oNo.oNn...",  # 1
        "oo...............oFFFFFFFn..",  # 2
        ".oo..............oFffffckfn.",  # 3
        "..oooooooooooooooFfffffCcfNn",  # 4
        "...oFFFFFFFFFFFFFfffffkfnn..",  # 5
        "...oFfffffffffffffffnccn....",  # 6
        "...oFffCCCffffffffffn.......",  # 7
        "...offfffCffffffffddn.......",  # 8
        "...nffffffCfffffdddnn.......",  # 9
])
RUN_LEGS = [
    check("stretched", [
        "..nnnddnnnnnnnnnddnn........",  # 10
        ".nFn..............nFn.......",  # 11
        "nFn................nFn......",  # 12
        "nn..................nn......",  # 13
    ]),
    check("gathered", [
        "...nnddnnnnnnnnnddnn........",  # 10
        "....nFn........nFn..........",  # 11
        "....nFFn......nFFn..........",  # 12
        ".....nn........nn...........",  # 13
    ]),
]


def running(phase):
    """Four phases on two poses: stretched, gathered and lifted, and again."""
    c = Canvas(W, H, native=True)
    lift = 1 if phase % 2 else 0
    stamp(c, RUN_BODY, P, 0, 7 - lift)
    stamp(c, RUN_LEGS[phase % 2], P, 0, 17 - lift)
    return c


def heart(c, x, y, color=HEART[0]):
    for dx, dy in ((0, 0), (2, 0), (-1, 1), (0, 1), (1, 1), (2, 1), (3, 1), (0, 2), (1, 2), (2, 2), (1, 3)):
        c.native(x + dx, y + dy, color)
    c.native(x, y + 1, HEART[1])


def glitched(c, seed):
    """Tears the frame into horizontal slices, shifted, with colour fringes."""
    out = Canvas(c.width, c.height, native=True)
    shifts = [(0, 0), (2, 1), (-2, 0), (1, 2), (0, 0), (-1, 1)]
    for (x, y), color in c.pixels.items():
        dx, fringe = shifts[(y + seed) // 3 % len(shifts)]
        out.native(x + dx, y, color)
        if fringe and (x + y + seed) % 5 == 0:
            out.native(x + dx - fringe, y, GLITCH[(y + seed) % 3])
    return out


idle = [sitting(tail=0), sitting(tail=1), sitting(tail=2), sitting(tail=1)]
working = [running(i) for i in range(4)]
waiting = [sitting(eyes="flash", ears_back=True, hiss=True, bristle=True),
           sitting(ears_back=True, bristle=True)]

done = [sitting(eyes="happy", tail=1), sitting(eyes="happy", tail=2), sitting(eyes="happy", tail=1)]
# Hearts float off its back, clear of its ears.
heart(done[0], 7, 8)
heart(done[1], 6, 6, HEART[1])
heart(done[2], 7, 7)

base = sitting(ears_back=True, tail=2)
failed = [glitched(base, 0), base, glitched(base, 2), glitched(base, 5)]

# Bursts: dust kicked up by the back paws as it runs, neon hearts when it
# is done, a crackle of sparks when it bristles, and dead pixels when it
# glitches.
working[0].emit("dust", 2, 20)
working[2].emit("dust", 2, 20)
waiting[0].emit("crackle", 17, 4)
done[0].emit("hearts", 8, 8)
failed[0].emit("pixels", 14, 10)
failed[2].emit("pixels", 11, 12)

# More going on in every mood (fx.py's presets).
idle[2].emit("motes", 20, 4)
fx.every(working, "trail", 2, 13, step=2, start=1)
waiting[1].emit("ripple", 19, 4)
done[1].emit("confetti", 18, 3)
done[2].emit("sparkle", 21, 5)
failed[1].emit("smoke", 18, 3)

PARTICLES = {
    "motes": fx.bubbles(["#e8ffff", "#7df9ff", "#c264ff"], count=2, size=(1, 2)),
    "trail": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"], count=3, direction=180, spread=15, speed=(6, 12), gravity=0, size=(3, 1)),
    "ripple": fx.ripple(["#7df9ff", "#2ec4d0", "#0e6670"]),
    "confetti": fx.confetti(["#ff2e88", "#7df9ff", "#c264ff", "#ffd166", "#3cff9a"]),
    "sparkle": fx.sparkle(["#e8ffff", "#7df9ff", "#2ec4d0"]),
    "smoke": fx.smoke(["#6a5a8a", "#4a3e66", "#2e2648"]),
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
command does, bristles with flashing eyes when something waits on you,
purrs when work is done, and glitches when it failed.
""",
    [("idle", 4, idle), ("working", 10, working), ("waiting", 6, waiting),
     ("done", 4, done), ("failed", 6, failed)],
    particles=PARTICLES,
    bold="#3a1440",
    says=SAYS,
)
