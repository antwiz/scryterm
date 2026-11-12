"""The fantasy theme's tab sprite: a dragon whelp.

Drawn by hand as pixel maps (`art.py`): a big round head with a glossy
eye, short horns, a round body with a cream belly, a spaded tail and red
wings that fold on its back. At tab size a whelp built from ellipses was
a long green smudge; drawn pixel by pixel it has a face. Moods swap
parts -- eyes, wings, legs, an open mouth -- rather than redraw it.

Drawn facing right and mirrored at the end, so it faces into its tab: it
sits at the tab's right edge, and fire thrown to the right would leave
the tab at once.
"""

import random

import pixel
import fx
from art import check, stamp
from pixel import Canvas, ellipse, poly, write

W, H = 36, 25
# Where the whelp's map sits on the canvas when it is on the ground: room
# above for a raised wing, and to the right for fire.
X0, Y0 = 1, 3

INK = "#1b1d12"
EYE = "#ffffff"
FIRE = ["#a5301b", "#e0602a", "#f2a540", "#f8d878", "#fff6d8"]
SMOKE = ["#5e574c", "#8a8274", "#b4ab98"]
GOLD = ["#c0913a", "#f2d27a", "#fff6d8"]
BONE = ["#3b2a18", "#b9a47a", "#f1e6c8"]
TEAR = "#7fb4e0"

PALETTE = {
    "o": "#1f3a1e", "g": "#58a23e", "G": "#8fd05c", "d": "#3a7d34",
    "b": "#f4dd9c", "B": "#d9b36a",
    "w": "#d0482c", "W": "#f08050", "r": "#8c2a1c",
    "h": BONE[2], "H": BONE[1], "k": INK, "e": EYE, "p": "#f08a7a", "m": "#5a1410", "t": TEAR,
}

#                0         1         2
#                012345678901234567890123456789
BODY = check("body", [
                "...........hhh..hhh...........",  # 0
                "............hHH..hHH..........",  # 1
                ".............oHH..oHH.........",  # 2
                "...............ooooooooo......",  # 3
                "..............oGGGGGGGGGo.....",  # 4
                ".............oGGgggggggggoo...",  # 5
                ".............oGggggggggggGGo..",  # 6
                ".............ogggggggggggggGo.",  # 7
                ".............oggggggggggggggko",  # 8
                "............ogggggggggggggggo.",  # 9
                "..........oogggggggggggggddo..",  # 10
                ".........oGGggdgggggddoooooo..",  # 11
                "........oGggggggoddddo........",  # 12
                "........oGgggbbbbbbo..........",  # 13
                ".......oGgggbbbbbbbbo.........",  # 14
                ".......oggggbbbbbbbbo.........",  # 15
                "..rr..ogggggBbbbbbbbo.........",  # 16
                ".rWWr.ogggggdBbbbbbo..........",  # 17
                ".rWWwoogggggddBBBBBo..........",  # 18
                "..rwoggggddgdooooooo..........",  # 19
                "...oGgggooGgo.oGggo...........",  # 20
                "....ooooo.ooo.ooooo...........",  # 21
])

DETAIL = [
    # A highlight on the crown and the snout's top.
    (16, 5, "G"), (17, 5, "G"), (15, 6, "G"), (24, 6, "G"), (25, 6, "G"),
    # Shade under the jaw and the cheek.
    (24, 9, "d"), (25, 9, "d"), (26, 9, "d"), (14, 9, "d"), (15, 10, "d"),
    # Scales: a staggered run of dark scallops down the back and flank.
    (10, 13, "d"), (9, 15, "d"), (11, 15, "d"), (8, 17, "d"), (10, 17, "d"),
    # Belly plates.
    (13, 15, "B"), (14, 15, "B"), (15, 15, "B"), (16, 15, "B"), (17, 15, "B"),
    (13, 17, "B"), (14, 17, "B"), (15, 17, "B"),
    # Spines between the horns and down the neck.
    (16, 2, "r"), (16, 1, "w"), (12, 9, "w"), (11, 10, "w"),
    # Bone claws at the front of each foot.
    (8, 21, "h"), (12, 21, "h"), (18, 21, "h"),
]
for x, y, key in DETAIL:
    BODY[y] = BODY[y][:x] + key + BODY[y][x + 1:]

# Flying, the legs tuck up under the belly.
TUCKED = check("tucked", [
                "..rwoggggddgdooooooo..........",  # 19
                "...ooGggoGgoooGgoo............",  # 20
                "....._ooo_ooo_ooo_____........",  # 21
])

FOLDED = check("folded", [
                "......r...",  # 6
                ".....rWr..",  # 7
                "....rWWwr.",  # 8
                "....rWwrwr",  # 9
                "...rWwrwwr",  # 10
                "...rWrwww.",  # 11
                "...rrrrr..",  # 12
])

# A wingbeat, each spread from the shoulder (about 10, 11 on the map).
WING_UP = check("up", [
                "r.........",
                "Wr........",
                "WWr.......",
                "wWWr...r..",
                "wwWWr.rWr.",
                "rwwWWrWWr.",
                ".rwwwWwwr.",
                "..rwwwwwr.",
                "...rrwwwr.",
                ".....rrrr.",
])
WING_MID = check("mid", [
                "rrr.........",
                "rWWWrr......",
                ".rwwWWWrrr..",
                "..rwwwwWWWr.",
                "...rrwwwwwr.",
                "......rrrrr.",
])
WING_DOWN = check("down", [
                "......rrr.",
                "....rrwwr.",
                "..rrwwwwr.",
                ".rWWwwwr..",
                "rWWwwrr...",
                "rWwrr.....",
                "rWr.......",
                "rr........",
])
WINGS = {"folded": (FOLDED, 0, 6), "up": (WING_UP, 1, 2), "mid": (WING_MID, -1, 8), "down": (WING_DOWN, 1, 10)}

# Eyes, four by three, over the eye's place on the head (19, 6); each
# repaints the skin it covers, so a closed eye leaves no hole.
EYES = {
    "open": ["gkek", "kkkk", "gkkk"],
    "closed": ["gggg", "gggg", "kkkk"],
    "happy": ["gkkg", "kggk", "gggg"],
    "down": ["gggg", "kkkk", "gggt"],
}
# The open mouth, for fire: the jaw drops a pixel and shows red.
MOUTH = check("mouth", [
                "gggggmmmmmo",  # 9, from x 18
                "ggggmmmmmmo",  # 10
                "dddoGGgggo_",  # 11
                "...ooooooo.",  # 12
])


def dragon(dy=0, head=0, eye="open", mouth=False, wings="folded", legs="stand", tail=0, blush=False):
    """One frame. `dy` lifts the whole whelp (negative is up); `head`
    lowers just the face's features; `tail` flicks the spade up."""
    c = Canvas(W, H, native=True)
    x, y = X0, Y0 + dy
    wing, wx, wy = WINGS[wings]
    stamp(c, BODY, PALETTE, x, y)
    if tail:
        # The spade lifted a pixel: cleared where it sat, stamped above.
        stamp(c, ["_____", "_____", "_____"], PALETTE, x, y + 16)
        stamp(c, ["..rr.", ".rWWr", ".rWWw", "..rwo"], PALETTE, x, y + 15)
    if legs == "tuck":
        stamp(c, TUCKED, PALETTE, x, y + 19)
    elif legs == "crouch":
        stamp(c, ["____________________"], PALETTE, x, y + 21)
        stamp(c, ["...oGgggooGgo.oGggo."], PALETTE, x, y + 20)
    stamp(c, EYES[eye], PALETTE, x + 19, y + 6 + head)
    if mouth:
        stamp(c, MOUTH, PALETTE, x + 18, y + 9)
    if blush:
        stamp(c, ["pp"], PALETTE, x + 19, y + 10)
    stamp(c, wing, PALETTE, x + wx, y + wy)
    return c


def zed(c, x, y, color=INK):
    """A z four pixels square."""
    for dx, dy in ((0, 0), (1, 0), (2, 0), (3, 0), (2, 1), (1, 2), (0, 3), (1, 3), (2, 3), (3, 3)):
        c.native(x + dx, y + dy, color)


def sparkle(c, x, y, big=False):
    for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
        c.native(x + dx, y + dy, GOLD[1])
    c.native(x, y, GOLD[2])
    if big:
        for dx, dy in ((-2, 0), (2, 0), (0, -2), (0, 2)):
            c.native(x + dx, y + dy, GOLD[0])


def fire(c, origin, reach, seed):
    """A cone of flame widening away from the mouth, hottest at its core."""
    rng = random.Random(seed)
    ox, oy = origin
    for colour, length, spread in ((FIRE[0], 1.0, 3.2), (FIRE[1], 0.85, 2.3), (FIRE[2], 0.65, 1.5), (FIRE[3], 0.4, 0.7)):
        tip = ox + reach * length
        c.fill(poly((ox, oy - 0.5), (tip - 1.2, oy - spread + rng.uniform(-0.4, 0.4)), (tip, oy),
                    (tip - 1.2, oy + spread + rng.uniform(-0.4, 0.4)), (ox, oy + 0.5)), colour)
    c.native(ox, oy, FIRE[4])


def puff(c, x, y, r):
    c.paint(ellipse(x, y, r, r * 0.85), SMOKE, outline=False, roundness=r)


# Dozing: the tail flicking once in its sleep.
idle = [dragon(eye="closed"), dragon(eye="closed", tail=1), dragon(eye="closed")]

# Flying: a wingbeat, the body rising on the downstroke.
working = [
    dragon(dy=-1, wings="up", legs="tuck"),
    dragon(dy=-2, wings="mid", legs="tuck", tail=1),
    dragon(dy=-2, wings="down", legs="tuck", tail=1),
    dragon(dy=-1, wings="mid", legs="tuck"),
]

# Breathing fire, flickering.
MOUTH_AT = (X0 + 29, Y0 + 10)
waiting = []
for i, reach in enumerate((4, 6, 5)):
    f = dragon(mouth=True, legs="crouch", tail=i % 2)
    fire(f, MOUTH_AT, reach, seed=i)
    waiting.append(f)

# Done: a hop with wings flung up, blushing, and a glint.
done = [
    dragon(eye="happy", legs="crouch", blush=True),
    dragon(dy=-3, eye="happy", wings="up", legs="tuck", tail=1, blush=True),
    dragon(dy=-2, eye="happy", wings="mid", legs="tuck", tail=1, blush=True),
    dragon(eye="happy", blush=True),
]
sparkle(done[1], 33, 4, big=True)
sparkle(done[2], 34, 3)
sparkle(done[2], 31, 1)

# Failed: eyes down, a tear, smoke curling from the nostril.
failed = []
for i in range(3):
    f = dragon(dy=1, eye="down", legs="crouch")
    puff(f, 31, 9 - i * 2, 1.1 + i * 0.4)
    if i:
        puff(f, 32 + i, 6 - i * 2, 0.8 + i * 0.3)
    failed.append(f)

# Bursts. Directions are for the finished, mirrored sprite: it faces left,
# so its fire goes left.
for f in waiting:
    f.emit("ember", MOUTH_AT[0] + 2, MOUTH_AT[1])
working[2].emit("gust", 6, 18)
done[1].emit("sparkle", 30, 4)
done[2].emit("sparkle", 28, 3)
for i, f in enumerate(failed):
    if i != 1:
        f.emit("smoke", 30, 12)

# More going on in every mood: a snore of smoke while it dozes, dust and a
# glint trailing as it flies, a ripple of alarm with the fire, confetti and
# hearts when it is done, a drizzle over its smoke when it failed.
idle[1].emit("snore", 29, 11)
fx.every(working, "trail", 6, 18, step=2, start=1)
fx.every(working, "dust", 10, 23, step=2)
waiting[0].emit("ripple", 24, 1)
done[1].emit("confetti", 22, 4)
done[2].emit("hearts", 26, 6)
done[3].emit("sparkle", 24, 8)
for f in failed:
    f.emit("drizzle", 24, 0)

idle, working, waiting, done, failed = ([f.mirrored() for f in frames]
                                        for frames in (idle, working, waiting, done, failed))

# Letters read the same way whichever way the dragon faces.
for i, f in enumerate(idle):
    zed(f, W - 31 - i, 3 - i, INK)

PARTICLES = {
    "snore": fx.steam([SMOKE[2], SMOKE[1], SMOKE[0]], direction=290, count=2),
    "trail": fx.sparkle([GOLD[2], GOLD[1], GOLD[0]], count=3, direction=0, spread=20, speed=(4, 10), gravity=8),
    "dust": fx.dust(["#d8c7a0", "#b8a47a", "#8a7656"], direction=-20),
    "ripple": fx.ripple([FIRE[3], FIRE[2], FIRE[1]]),
    "confetti": fx.confetti([GOLD[1], "#e0602a", "#58a23e", "#f08a7a", "#fff6d8"]),
    "hearts": fx.hearts(["#f08a7a", "#e05a6a", "#c04050"]),
    "drizzle": fx.drizzle([TEAR, "#4a7aa8"]),
    "ember": {"color": [FIRE[4], FIRE[3], FIRE[2], FIRE[1], FIRE[0], SMOKE[0]], "count": 5,
              "life": (0.4, 0.9), "speed": (16, 34), "direction": 195, "spread": 22, "gravity": -14,
              "size": (2, 1), "jitter": 1},
    "smoke": {"color": [SMOKE[1], SMOKE[2], SMOKE[1], SMOKE[0]], "count": 2, "life": (1.0, 1.6),
              "speed": (3, 7), "direction": 250, "spread": 25, "gravity": -5, "size": (1, 3)},
    "sparkle": {"color": [GOLD[2], GOLD[1], GOLD[0]], "count": 6, "life": (0.5, 0.9), "speed": (10, 22),
                "direction": 270, "spread": 75, "gravity": 30, "size": (3, 1), "shape": "plus"},
    "gust": {"color": ["#d8c7a0", "#9c8462"], "count": 3, "life": (0.25, 0.45), "speed": (24, 36),
             "direction": 0, "spread": 10, "size": (1, 1), "jitter": 2, "behind": True},
}

# What it says when clicked. It lives in a tab, so every line reports on
# the tab: a line names a fact, and is only said when that fact is known.
SAYS = {
    "idle": [
        "{agent} slumbers in my hoard.",
        "This lair is {dir}. Quiet. Too quiet.",
        "Guarding the {branch} branch. Nothing stirs.",
        "{last} is done with: exit {exit}. I slept through it.",
        "{panes} panes in this tab, and not one on fire.",
    ],
    "working": [
        "{agent} has toiled for {elapsed}. I guard it.",
        "{command} is still burning: {elapsed} so far.",
        "Brewing {command}. Do not poke the cauldron.",
        "{progress} of the hoard counted.",
        "{elapsed} into {command}. Even dragons wait.",
        "Wings beating for {elapsed} now. Something is being forged.",
    ],
    "waiting": [
        "{agent} demands your judgement, mortal.",
        "A summons! {status}.",
        "{command} awaits your word, mortal.",
        "Something in here wants you: {status}.",
    ],
    "done": [
        "{agent} has spoken. Heed it.",
        "{last} is slain. Exit {exit}, clean as a bone.",
        "Victory: {status}.",
        "{last} finished. I claim its gold.",
    ],
    "failed": [
        "{last} fell in battle: exit {exit}.",
        "Exit {exit}. {last} met a foe it could not best.",
        "Smoke and ruin: {status}.",
    ],
    "any": [
        "This lair is {dir}.",
        "Still on the {branch} branch.",
    ],
}

write(
    "themes/sprites/dragon.sprite",
    """
A dragon whelp, facing right: it dozes, flies while a command runs,
breathes fire when something waits on you, hops when work is done, and
sulks in smoke when it failed.
""",
    [("idle", 1.5, idle), ("working", 8, working), ("waiting", 8, waiting),
     ("done", 6, done), ("failed", 3, failed)],
    particles=PARTICLES,
    says=SAYS,
    bold="#14180f",
)
