"""The cozy theme's icons: a kitchen's things, in its cream, honey and rose.

- container: a woven picnic basket with a gingham cloth; starting, only
  its lower weave done; failing, gone rose and torn; stopped, faded.
- server: a small dresser, its three drawer knobs lit in the server's
  state.
- clock: a round kitchen clock with cat's ears and pink cheeks, the hand
  in its colour.
- run-*: an embroidery hoop on a ribbon, the run stitched in its cloth.
- the commit graph: a button for a commit, a heart for an agent's, a
  ring for a merge, running stitches for work not yet committed, a recipe
  card for a file.
- marks: a heart for waiting, a ring for done, a soft cross for a
  failure, a light going round for work, a little timer for a job.

cozy.css's page by night is cocoa; the night sheet deepens the outline, which
the day's cream page wants soft, so the basket and the dresser still stand
off it.
"""

from pixel import mix
from icons import (HAND, LIGHTS, NODE, TONES, circle_spinner, draw, dulled, frames, hand_frames, mark, over,
                   recoloured, ring_spinner, runs, write)

COCOA = "#4a3026"
MOCHA = "#7a5640"
LATTE = "#c8a07a"
OAT = "#ead9c0"
OAT_DEEP = "#d8bf9e"
CREAM = "#fffaf2"
HONEY = "#d8a03a"
HONEY_HI = "#ecc060"
ROSE = "#e4919c"
ROSE_DEEP = "#b85c6a"
SAGE = "#8aa878"

BASKET = {"o": COCOA, "M": MOCHA, "L": LATTE, "h": HONEY, "H": HONEY_HI, "R": ROSE, "W": CREAM,
          "D": ROSE_DEEP}

basket_rows = [
    ".....oooooooo.....",
    "....oMMMMMMMMo....",
    "...oMo......oMo...",
    "..oooooooooooooo..",
    ".oRWRWHHHHHHRWRWo.",
    "oLhLhLhLhLhLhLhLho",
    "ohLhLhLhLhLhLhLhLo",
    "oLhLhLhLhLhLhLhLho",
    "ohLhLhLhLhLhLhLhLo",
    "oLhLhLhLhLhLhLhLho",
    ".oMMMMMMMMMMMMMMo.",
    "..oooooooooooooo..",
]
basket = draw(basket_rows, BASKET, "basket")

basket_starting = draw(basket_rows[:5] + [
    "o................o",
    "o................o",
    "oLhLhLhLhLhLhLhLho",
    "ohLhLhLhLhLhLhLhLo",
    "oLhLhLhLhLhLhLhLho",
] + basket_rows[10:], BASKET, "basket starting")

basket_torn = over(draw(basket_rows, {**BASKET, "L": ROSE, "h": ROSE_DEEP}, "basket torn"), [
    "_o..",
    "o_o.",
    ".o_o",
], BASKET, 9, 6)

DRESSER = {"o": COCOA, "T": LATTE, "W": OAT_DEEP, "M": MOCHA, "g": SAGE, "G": "#55704a", **LIGHTS}

dresser = draw([
    "......gg....",
    ".....gGg....",
    ".oooooooooo.",
    "oTTTTTTTTTTo",
    "oooooooooooo",
    "oWWWWWWWWWWo",
    "oWWWWllWWWWo",
    "oMMMMMMMMMMo",
    "oWWWWWWWWWWo",
    "oWWWWmmWWWWo",
    "oMMMMMMMMMMo",
    "oWWWWWWWWWWo",
    "oWWWWnnWWWWo",
    "oMMMMMMMMMMo",
    "oooooooooooo",
    ".oo......oo.",
], DRESSER, "dresser")

CLOCK = {"o": COCOA, "R": ROSE, "C": CREAM, "t": MOCHA, "P": ROSE}

kitchen_clock = draw([
    ".oo.........oo.",
    "oRRo.......oRRo",
    "oRRRoooooooRRRo",
    ".ooCCCCCCCCCoo.",
    ".oCCCCCtCCCCCo.",
    "oCCCCCCCCCCCCCo",
    "oCCCCCCCCCCCCCo",
    "oCCCCCCCCCCCCCo",
    "oCtCCCCCCCCCtCo",
    "oCCCCCCCCCCCCCo",
    "oCCPCCCCCCCPCCo",
    "oCCCCCCCCCCCCCo",
    ".oCCCCCtCCCCCo.",
    "..ooCCCCCCCoo..",
    "....ooooooo....",
    "...oo.....oo...",
], CLOCK, "kitchen clock")

HOOP = {"o": COCOA, "H": LATTE, "M": MOCHA, "R": ROSE, "D": ROSE_DEEP}

hoop = draw([
    "....RDDR....",
    "...ooMMoo...",
    ".ooHHHHHHoo.",
    "oH........Ho",
    "oH........Ho",
    "oH........Ho",
    "oH........Ho",
    "oH........Ho",
    ".ooHHHHHHoo.",
    "...oooooo...",
], HOOP, "hoop")

# The job mark's face: a round timer, faint, its hand bright.
timer_face = mark([".bbb.", "b...b", "b...b", "b...b", ".bbb."])


stopped = dulled(basket, 0.6, "#c9bba8")

parts = [
    ("container", 1, [basket]),
    ("container-starting", 1, [basket_starting]),
    ("container-failed", 1, [basket_torn]),
    ("container-stopped", 1, [stopped]),
    ("server", 1, [dresser]),
    ("clock", 1, hand_frames(kitchen_clock, (7, 8), 3)),
    *runs(hoop, (2, 3)),
    ("commit", 1, [draw([
        ".aaa.",
        "abbba",
        "adbda",
        "abbba",
        ".aaa.",
    ], NODE)]),
    ("commit-agent", 1, [draw([
        ".aa.aa.",
        "abbabba",
        "abcbbba",
        "abbbbba",
        ".abbba.",
        "..aba..",
        "...a...",
    ], NODE)]),
    ("merge", 1, [draw([
        ".aaa.",
        "abbba",
        "abdba",
        "abbba",
        ".aaa.",
    ], NODE)]),
    ("uncommitted", 1, [draw([
        ".a.a.",
        "a...a",
        ".....",
        "a...a",
        ".a.a.",
    ], NODE)]),
    ("file", 1, [draw([
        "aaaaa",
        "abbba",
        "accca",
        "abbba",
        "accca",
        "abbba",
        "aaaaa",
    ], NODE)]),
    ("ci-job", 1, [mark([
        "..xxxxx..",
        ".xxxxxxx.",
        "xxbxxxbxx",
        "xbbbxbbbx",
        "xbbbbbbbx",
        "xxbbbbbxx",
        ".xxbbbxx.",
        "..xxbxx..",
        "...xxx...",
    ])]),
    ("ci-queued", 1, [mark([
        "..xx.xx..",
        ".x.....x.",
        "x.......x",
        ".........",
        "x.......x",
        ".........",
        "x.......x",
        ".x.....x.",
        "..xx.xx..",
    ])]),
    ("mark-working", 12, circle_spinner(head=("x", "b", "b"), rest="c")),
    ("mark-waiting", 1, [mark([
        ".x.x.",
        "xxxxx",
        "xxxxx",
        ".xxx.",
        "..x..",
    ])]),
    ("mark-done", 1, [mark([
        ".xxx.",
        "x...x",
        "x...x",
        "x...x",
        ".xxx.",
    ])]),
    ("mark-activity", 1, [mark([
        "xx",
        "xx",
    ])]),
    ("mark-failed", 1, [mark([
        "x...x",
        ".x.x.",
        "..x..",
        ".x.x.",
        "x...x",
    ])]),
    ("mark-job", 1, hand_frames(timer_face, (2, 2), 1, key=TONES["x"])),
    ("row-working", 8, ring_spinner(3, head=("x", "c"), rest="d")),
    ("row-waiting", 1, [mark(["x.x", "xxx", ".x."])]),
    ("row-done", 1, [mark([".x.", "x.x", ".x."])]),
    ("row-failed", 1, [mark(["x.x", ".x.", "x.x"])]),
    ("row-idle", 1, [mark(["x"])]),
]

write("themes/icons/cozy.sprite", """
The cozy theme's icons: a picnic basket, a dresser, a kitchen clock with
cat's ears, embroidery hoops, buttons and hearts for the commit graph, and
its marks.
""", parts)

write("themes/icons/cozy-night.sprite", """
The cozy theme's icons by lamplight: the day's drawings, with a deeper
outline for the cocoa page.
""", parts, recolor=recoloured({
    COCOA: "#1c120e",
    CREAM: "#f1e4cf",
    # Faded for a stopped container is pale on the day's cream and would be
    # the brightest thing on the cocoa page: at night it fades toward it.
    **{c: mix(c, "#33251f", 0.55) for c in set(stopped.pixels.values()) if c != COCOA},
}))
