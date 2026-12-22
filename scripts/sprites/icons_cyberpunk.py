"""The cyberpunk theme's icons: hardware under neon, edged to stand off
the void.

- container: a cargo pod banded in neon, an ice lamp at its door;
  starting, drawn in wireframe from the band up; failing, its band gone
  red and its top half slipped a pixel, a glitch; stopped, dark.
- server: a rack of three blades, an LED on each in the server's state.
- clock: a holographic dial, ticks at the quarters and the hand in its
  colour.
- run-*: a CRT with a neon bezel and underglow, the run in its screen.
- the commit graph: a chip for a commit, a bolt for an agent's, a socket
  for a merge, a card for a file.
- marks: a glowing diamond for waiting, a tick for done, a cross for a
  failure, a light running round a square for work.

A dark page loses a dark outline, so these are edged in violet, as the
theme's sprites are rimmed in neon. cyberpunk.css's page by day is pale: the
day sheet takes its deeper neon and ice.
"""

from icons import (HAND, LIGHTS, NODE, TONES, draw, dulled, frames, hand_frames, mark, over,
                   recoloured, ring_spinner, runs, write)

EDGE = "#6b4aa8"
METAL_HI = "#463a68"
METAL = "#2e2448"
METAL_LO = "#1c1530"
NEON = "#ff2e88"
ICE = "#7df9ff"
ULTRA = "#c264ff"
RED = "#ff3b3b"

POD = {"e": EDGE, "H": METAL_HI, "m": METAL, "k": METAL_LO, "N": NEON, "I": ICE, "r": RED}

pod_rows = [
    "..eeeeeeeeeeeeee..",
    ".eHHHHHHHHHHHHHHe.",
    "eHmmmmmmmmmmmmmmHe",
    "eHmkmkmkmkmkmIImHe",
    "eHmkmkmkmkmkmIImHe",
    "eNNNNNNNNNNNNNNNNe",
    "eHmkmkmkmkmkmmmmHe",
    "eHmkmkmkmkmkmmmmHe",
    "eHmmmmmmmmmmmmmmHe",
    ".eeeeeeeeeeeeeeee.",
    "..ee..........ee..",
]
pod = draw(pod_rows, POD, "pod")

pod_wire = draw([
    "..eeeeeeeeeeeeee..",
    ".e..............e.",
    "e................e",
    "e................e",
    "e................e",
    "eNNNNNNNNNNNNNNNNe",
    "eHmkmkmkmkmkmmmmHe",
    "eHmkmkmkmkmkmmmmHe",
    "eHmmmmmmmmmmmmmmHe",
    ".eeeeeeeeeeeeeeee.",
    "..ee..........ee..",
], POD, "pod wireframe")

# The top half slips a pixel right, the band and lamp go red.
pod_glitch = draw(
    [("." + row[:-1]) if i < 5 else row
     for i, row in enumerate(pod_rows)], {**POD, "N": RED, "I": RED}, "pod glitch")

RACK = {"e": EDGE, "H": METAL_HI, "K": METAL_LO, "I": ICE, "N": NEON, **LIGHTS}

rack = draw([
    ".eeeeeeeeee.",
    "eHHHHHHHHHHe",
    "eHKKKKKKKKHe",
    "eHKlKIKIKIHe",
    "eHKKKKKKKKHe",
    "eHHHHHHHHHHe",
    "eHKKKKKKKKHe",
    "eHKmKIKIKIHe",
    "eHKKKKKKKKHe",
    "eHHHHHHHHHHe",
    "eHKKKKKKKKHe",
    "eHKnKIKIKIHe",
    "eHKKKKKKKKHe",
    "eHHHHHHHHHHe",
    ".eeeeeeeeee.",
    ".NN......NN.",
], RACK, "rack")

DIAL = {"e": EDGE, "U": ULTRA, "K": METAL_LO, "I": ICE}

dial = draw([
    ".....eeeee.....",
    "...eeUUUUUee...",
    "..eUUKKIKKUUe..",
    ".eUKKKKKKKKKUe.",
    ".eUKKKKKKKKKUe.",
    "eUKKKKKKKKKKKUe",
    "eUKKKKKKKKKKKUe",
    "eUIKKKKKKKKKIUe",
    "eUKKKKKKKKKKKUe",
    "eUKKKKKKKKKKKUe",
    ".eUKKKKKKKKKUe.",
    ".eUKKKKKKKKKUe.",
    "..eUUKKIKKUUe..",
    "...eeUUUUUee...",
    ".....eeeee.....",
], DIAL, "dial")

CRT = {"e": EDGE, "U": ULTRA, "K": METAL_LO, "N": NEON}

crt = draw([
    "eeeeeeeeeeee",
    "eUUUUUUUUUUe",
    "eU........Ue",
    "eU........Ue",
    "eU........Ue",
    "eU........Ue",
    "eU........Ue",
    "eUUUUUUUNUUe",
    "eeeeeeeeeeee",
    "....eKKe....",
    "...eeeeee...",
    "..NNNNNNNN..",
], CRT, "crt")

# A face for the job mark: a square ring, faint, the hand bright.
job_face = mark(["ccccc", "c...c", "c...c", "c...c", "ccccc"])

parts = [
    ("container", 1, [pod]),
    ("container-starting", 1, [pod_wire]),
    ("container-failed", 1, [pod_glitch]),
    ("container-stopped", 1, [dulled(pod, 0.7, "#2a2733")]),
    ("server", 1, [rack]),
    ("clock", 1, hand_frames(dial, (7, 7), 4)),
    *runs(crt, (2, 2)),
    ("commit", 1, [draw([
        "..a..",
        ".aba.",
        "abcba",
        ".aba.",
        "..a..",
    ], NODE)]),
    ("commit-agent", 1, [draw([
        "...aaa.",
        "..abba.",
        ".abca..",
        "abbbbba",
        "..abba.",
        ".abba..",
        ".aa....",
    ], NODE)]),
    ("merge", 1, [draw([
        "aaaaa",
        "abbba",
        "abdba",
        "abbba",
        "aaaaa",
    ], NODE)]),
    ("uncommitted", 1, [draw([
        "a.a.a",
        ".....",
        "a...a",
        ".....",
        "a.a.a",
    ], NODE)]),
    ("file", 1, [draw([
        ".aaaa",
        "abbba",
        "abcba",
        "abbba",
        "abcba",
        "abbba",
        "aaaaa",
    ], NODE)]),
    ("ci-job", 1, [mark([
        "..xxxxx..",
        ".xxxxxxx.",
        "xxxxxxxxx",
        "xxxbbbxxx",
        "xxxbbbxxx",
        "xxxbbbxxx",
        "xxxxxxxxx",
        ".xxxxxxx.",
        "..xxxxx..",
    ])]),
    ("ci-queued", 1, [mark([
        "..x.x.x..",
        ".........",
        "x.......x",
        ".........",
        "x.......x",
        ".........",
        "x.......x",
        ".........",
        "..x.x.x..",
    ])]),
    ("mark-working", 16, ring_spinner(5, head=("x", "b", "c"), rest="d")),
    ("mark-waiting", 1, [mark([
        "..x..",
        ".xbx.",
        "xbcbx",
        ".xbx.",
        "..x..",
    ])]),
    ("mark-done", 1, [mark([
        "....x",
        "...xx",
        "x.xx.",
        "xxx..",
        ".x...",
    ])]),
    ("mark-activity", 1, [mark([
        ".c.",
        "cxc",
        ".c.",
    ])]),
    ("mark-failed", 1, [mark([
        "x...x",
        ".x.x.",
        "..x..",
        ".x.x.",
        "x...x",
    ])]),
    ("mark-job", 1, hand_frames(job_face, (2, 2), 1, key=TONES["x"])),
    ("row-working", 8, ring_spinner(3, head=("x", "c"), rest="d")),
    ("row-waiting", 1, [mark([".x.", "x.x", ".x."])]),
    ("row-done", 1, [mark(["xxx", "x.x", "xxx"])]),
    ("row-failed", 1, [mark(["x.x", ".x.", "x.x"])]),
    ("row-idle", 1, [mark(["x"])]),
]

write("themes/icons/cyberpunk.sprite", """
The cyberpunk theme's icons: a neon-banded cargo pod, a rack of blades, a
holographic dial, CRTs, chips and bolts for the commit graph, and its
marks, edged in violet against the void.
""", parts)

write("themes/icons/cyberpunk-day.sprite", """
The cyberpunk theme's icons on a pale page: the night's drawings, in the
day's deeper neon, ice and ultraviolet.
""", parts, recolor=recoloured({
    NEON: "#c20f6a",
    ICE: "#05707e",
    ULTRA: "#6f2bc4",
    EDGE: "#3b2a66",
}))
