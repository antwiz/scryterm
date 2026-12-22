"""The fantasy theme's icons: the scriptorium's things, in its gold and ink.

- container: an oak treasure chest bound in gold, its lock at the middle;
  starting, its lid ajar on a glow; failing, cracked, with a red seal on
  the lock; stopped, the same chest gone dull.
- server: a wizard's tower, its three windows lit in the server's state.
- clock: an hourglass, its sand the hand's colour, running from the top
  bulb to the bottom as the next run comes round.
- run-*: a scrying glass on a stand, the run's state in its glass.
- the commit graph: a cut gem for a commit, a compass star for an agent's,
  a set ring for a merge, a scroll for a file.
- marks: a candle flame for waiting, a star for done, a cross for a
  failure, a turning ring for work, an hourglass for a job.

fantasy.css's page by night is dark leather, so the night sheet lightens the
inks that edge everything; the gold and wood read on either.
"""

from icons import (HAND, LIGHTS, NODE, TONES, circle_spinner, draw, dulled, frames, mark,
                   over, recoloured, ring_spinner, runs, write)

INK = "#24150c"
OAK = "#7a4a22"
OAK_HI = "#9a6430"
OAK_LO = "#553218"
GOLD = "#c0913a"
GOLD_HI = "#e3b862"
GOLD_LO = "#8a6216"
GLOW = "#f7e3a0"
VERMILION = "#a5301b"
STONE = "#8f8270"
STONE_HI = "#b3a58f"
STONE_LO = "#62574a"
ROOF = "#25508c"
ROOF_HI = "#3f72b8"
GLASS = "#cfe0e6"
SAND_GLASS = "#e9dcc0"

CHEST = {"o": INK, "W": OAK_HI, "w": OAK, "k": OAK_LO, "g": GOLD, "G": GOLD_HI, "y": GOLD_LO,
         "*": GLOW, "r": VERMILION}

chest = draw([
    "..oooooooooooooo..",
    ".oGWWWWWWWWWWWWGo.",
    "oGgwwwwwwwwwwwwgGo",
    "oggwwwwwwwwwwwwggo",
    "oyykkkkkkkkkkkkyyo",
    "ooooooooGGoooooooo",
    "oGgWWWWgGGgWWWWgGo",
    "oggwwwwgyygwwwwggo",
    "oggwwwwwggwwwwwggo",
    "oggwwwwwwwwwwwwggo",
    "oyykkkkkkkkkkkkyyo",
    ".oooooooooooooooo.",
    "..oo..........oo..",
], CHEST, "chest")

chest_ajar = draw([
    "..oooooooooooooo..",
    ".oGWWWWWWWWWWWWGo.",
    "oGgwwwwwwwwwwwwgGo",
    "oyykkkkkkkkkkkkyyo",
    ".o**************o.",
    "ooo*****GG*****ooo",
    "oGgWWWWgGGgWWWWgGo",
    "oggwwwwgyygwwwwggo",
    "oggwwwwwggwwwwwggo",
    "oggwwwwwwwwwwwwggo",
    "oyykkkkkkkkkkkkyyo",
    ".oooooooooooooooo.",
    "..oo..........oo..",
], CHEST, "chest ajar")

chest_cracked = over(chest, [
    "....o.....",
    ".....o....",
    "....o.....",
    "..........",
    "..........",
    "...rr.....",
    "...rr...o.",
    ".......o..",
    "......o...",
], CHEST, 4, 1)

TOWER = {"o": INK, "S": STONE_HI, "s": STONE, "k": STONE_LO, "R": ROOF_HI, "r": ROOF, "g": GOLD,
         **LIGHTS}

tower = draw([
    "......og......",
    ".....oRro.....",
    "....oRRrro....",
    "...oRRRrrro...",
    "..oRRRRrrrro..",
    ".oooooooooooo.",
    "..oSssssssko..",
    "..oSsollosko..",
    "..oSsollosko..",
    "..oSssssssko..",
    "..oSsommosko..",
    "..oSsommosko..",
    "..oSssssssko..",
    "..oSsonnosko..",
    "..oSsonnosko..",
    ".oSSsssssssko.",
    ".oooooooooooo.",
], TOWER, "tower")

HOURGLASS = {"o": INK, "g": GOLD, "G": GOLD_HI, "y": GOLD_LO, "-": SAND_GLASS, "h": HAND}


def hourglass(step, steps=8):
    """The glass with `step` of `steps` of its sand run down."""
    top_rows = [3, 4, 5, 6]          # rows of the top bulb, widest first
    bottom_rows = [12, 11, 10, 9]    # of the bottom, widest first
    widths = {3: (3, 9), 4: (3, 9), 5: (4, 8), 6: (5, 7), 9: (5, 7), 10: (4, 8), 11: (3, 9), 12: (3, 9)}
    grid = [
        "GGGGGGGGGGGGG",
        "ygggggggggggy",
        ".o.........o.",
        ".o.-------.o.",
        ".o.-------.o.",
        ".oo.-----.oo.",
        "..oo.---.oo..",
        "...oo.-.oo...",
        "..oo.---.oo..",
        ".oo.-----.oo.",
        ".o.-------.o.",
        ".o.-------.o.",
        ".o.-------.o.",
        ".o.........o.",
        "ygggggggggggy",
        "GGGGGGGGGGGGG",
    ]
    c = draw(grid, HOURGLASS, f"hourglass {step}")
    # Sand settles from the narrowest row of the top bulb first, and fills
    # the bottom from its widest row up.
    left = steps - step
    for row in top_rows[len(top_rows) - round(left * len(top_rows) / steps):]:
        x0, x1 = widths[row]
        for x in range(x0, x1 + 1):
            c.native(x, row, HAND)
    for row in bottom_rows[:round(step * len(bottom_rows) / steps)]:
        x0, x1 = widths[row]
        for x in range(x0, x1 + 1):
            c.native(x, row, HAND)
    if 0 < step < steps:
        c.native(6, 7, HAND)
        c.native(6, 8, HAND)
    return c


MIRROR = {"o": INK, "g": GOLD, "G": GOLD_HI, "y": GOLD_LO, "w": OAK, "k": OAK_LO}

mirror = draw([
    "....GGGGGG....",
    "..GGggggggGG..",
    ".Gg........gG.",
    ".g..........g.",
    ".g..........g.",
    ".g..........g.",
    ".y..........y.",
    ".yy........yy.",
    "..yyyyyyyyyy..",
    "......ww......",
    "......wk......",
    "....wwwwkk....",
    "...kkkkkkkk...",
], MIRROR, "mirror")

parts = [
    ("container", 1, [chest]),
    ("container-starting", 1, [chest_ajar]),
    ("container-failed", 1, [chest_cracked]),
    ("container-stopped", 1, [dulled(chest)]),
    ("server", 1, [tower]),
    ("clock", 1, [hourglass(i) for i in range(8)]),
    *runs(mirror, (3, 2)),
    ("commit", 1, [draw([
        "..a..",
        ".aca.",
        "abbba",
        ".aba.",
        "..a..",
    ], NODE)]),
    ("commit-agent", 1, [draw([
        "...a...",
        "...b...",
        "..aba..",
        "abbcbba",
        "..aba..",
        "...b...",
        "...a...",
    ], NODE)]),
    ("merge", 1, [draw([
        ".aaa.",
        "ab.ba",
        "a.d.a",
        "ab.ba",
        ".aaa.",
    ], NODE)]),
    ("uncommitted", 1, [draw([
        "..a..",
        ".....",
        "a...a",
        ".....",
        "..a..",
    ], NODE)]),
    ("file", 1, [draw([
        "aaaa.",
        "abbba",
        ".bcb.",
        ".bbb.",
        ".bcb.",
        "abbba",
        ".aaaa",
    ], NODE)]),
    ("ci-job", 1, [mark([
        "xxxxxxxxx",
        "xxxxxxxxx",
        "xxxxbxxxx",
        "xxxbbbxxx",
        "xxxxbxxxx",
        "xxxxxxxxx",
        ".xxxxxxx.",
        ".xxxxxxx.",
        "..xxxxx..",
        "...xxx...",
    ])]),
    ("ci-queued", 1, [mark([
        "xxxxxxxxx",
        "x.......x",
        "x.......x",
        "x.......x",
        "x.......x",
        "x.......x",
        ".x.....x.",
        ".x.....x.",
        "..x...x..",
        "...xxx...",
    ])]),
    ("mark-working", 12, circle_spinner()),
    ("mark-waiting", 1, [mark([
        "..x..",
        ".xx..",
        ".xxx.",
        "xxbxx",
        ".xxx.",
    ])]),
    ("mark-done", 1, [mark([
        "..x..",
        "xxxxx",
        ".xxx.",
        ".x.x.",
        "x...x",
    ])]),
    ("mark-activity", 1, [mark([
        ".x.",
        "xxx",
        ".x.",
    ])]),
    ("mark-failed", 1, [mark([
        "x...x",
        ".x.x.",
        "..x..",
        ".x.x.",
        "x...x",
    ])]),
    ("mark-job", 1, frames("mark-job", [
        ["xxxxx", ".xbx.", "..x..", ".x.x.", "xxxxx"],
        ["xxxxx", ".x.x.", "..b..", ".xbx.", "xxxxx"],
        ["xxxxx", ".x.x.", "..x..", ".xbx.", "xxxxx"],
        ["xxxxx", ".x.x.", "..x..", ".bbb.", "xxxxx"],
    ])),
    ("row-working", 8, ring_spinner(3, head=("x", "c"), rest="d")),
    ("row-waiting", 1, [mark([".x.", "xxx", ".x."])]),
    ("row-done", 1, [mark([".x.", "x.x", ".x."])]),
    ("row-failed", 1, [mark(["x.x", ".x.", "x.x"])]),
    ("row-idle", 1, [mark(["x"])]),
]

write("themes/icons/fantasy.sprite", """
The scriptorium's icons: a gold-bound chest, a wizard's tower, an
hourglass, scrying glasses, gems and seals for the commit graph, and its
marks.
""", parts)

write("themes/icons/fantasy-night.sprite", """
The scriptorium's icons by candlelight: the day's drawings, with the inks
that edge them lightened for a dark leather page.
""", parts, recolor=recoloured({
    INK: "#0f0804",
    STONE_LO: "#4a4136",
    GLASS: "#5a6a70",
}))
