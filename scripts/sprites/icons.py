"""Icon sheets: a theme's own drawings of the app's small pictures and marks.

An icon sheet is an ordinary `.sprite` file whose animations are the parts
`IconPart` (Sources/TTYTheme/IconSheet.swift) names: the side panel's
container, server, clock and run screens, the commit graph's nodes, a CI
job's mark, and the tab bar's pixel marks. A part the sheet leaves out is
drawn as built in.

Some keys have a role: the app colours them, whatever the sheet says, so
a drawing in the theme's own colours still says what state it is in.
`Role` is such a key; its colour here only previews it in `ttysprite`.
Every other colour keeps the sheet's own, and gets a key no role uses.

    server   l m n         lights, bright to dim
    clock    h             the hand, one frame per position
    run-*    s g           the screen and what it shows
    commit, commit-agent, merge
             a b c d       rim, body, light, the page
    uncommitted a
    file     a b c         colour, faint, the page
    marks    x a b c d     the state's colour, full to faint

These parts are small enough to draw as maps (`art.py`), one character a
pixel, rather than from shapes: at five pixels a mark is its single
pixels. A theme's day and night are one drawing written twice, the night
with its palette mapped (`recolor`), so the two cannot drift; roles need
no mapping, since the app colours them on either page.
"""

import math

from art import check
from pixel import Canvas, _caller, _root

import os


class Role:
    """A key the app colours. Equal by key, so every part's `a` is one
    line of the palette, whatever it previews as."""

    def __init__(self, key, preview):
        self.key = key
        self.preview = preview

    def __eq__(self, other):
        return isinstance(other, Role) and other.key == self.key

    def __hash__(self):
        return hash(("role", self.key))


def roles(keys, preview):
    return {k: Role(k, preview[i % len(preview)]) for i, k in enumerate(keys)}


# A mark's tones, previewed in a neutral grey ramp.
TONES = roles("xabcd", ["#e8e8e8", "#e8e8e8", "#b0b0b0", "#808080", "#404040"])
# A commit's rim, body, light and page.
NODE = {"a": Role("a", "#6a6a8a"), "b": Role("b", "#c0c0d8"), "c": Role("c", "#ffffff"),
        "d": Role("d", "#202028")}
LIGHTS = {"l": Role("l", "#7fd88f"), "m": Role("m", "#5aa86a"), "n": Role("n", "#3a6a45")}
HAND = Role("h", "#a690ff")
SCREEN = Role("s", "#203040")
GLYPH = Role("g", "#7fd88f")

ROLE_KEYS = set("xabcdlmnhsg")
_POOL = [k for k in "efijkopqrtuvwyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789" if k not in ROLE_KEYS]


def draw(rows, legend, name="part"):
    """A canvas from a map: each character a key in `legend`, `.` clear."""
    check(name, rows)
    c = Canvas(len(rows[0]), len(rows), native=True)
    for y, row in enumerate(rows):
        for x, key in enumerate(row):
            if key != ".":
                c.native(x, y, legend[key])
    return c


def mark(rows, name="mark"):
    """A mark: its keys are the tones, written as they are."""
    return draw(rows, TONES, name)


def over(base, rows, legend, x=0, y=0):
    """`base` with a map laid over it at (x, y): `.` keeps, `_` clears."""
    c = base.copy()
    for dy, row in enumerate(rows):
        for dx, key in enumerate(row):
            if key == ".":
                continue
            c.native(x + dx, y + dy, None if key == "_" else legend[key])
    return c


def hand_frames(face, centre, length, steps=8, key=HAND, skip=()):
    """A clock's frames: `face` with a hand `length` pixels from `centre`
    in each of `steps` directions, from twelve, clockwise. Pixels the
    hand would land on in `skip` are left as the face has them."""
    frames = []
    for i in range(steps):
        angle = i / steps * 2 * math.pi - math.pi / 2
        c = face.copy()
        for t in range(1, length + 1):
            x = centre[0] + round(math.cos(angle) * t)
            y = centre[1] + round(math.sin(angle) * t)
            if (x, y) not in skip:
                c.native(x, y, key)
        c.native(centre[0], centre[1], key)
        frames.append(c)
    return frames


def ring_spinner(side, head=("x", "b", "c"), rest="d"):
    """A square ring `side` pixels across with a head running round it and
    a fading tail: one frame per step, as the built-in spinner turns."""
    ring = [(x, 0) for x in range(side)] + [(side - 1, y) for y in range(1, side)]
    ring += [(x, side - 1) for x in range(side - 2, -1, -1)] + [(0, y) for y in range(side - 2, 0, -1)]
    frames = []
    for step in range(len(ring)):
        c = Canvas(side, side, native=True)
        for i, (x, y) in enumerate(ring):
            behind = (step - i) % len(ring)
            tone = head[behind] if behind < len(head) else rest
            if tone:
                c.native(x, y, TONES[tone])
        frames.append(c)
    return frames


def write(path, comment, parts, recolor=None):
    """Writes `parts` -- (name, fps, [Canvas]) -- as an icon sheet.

    Roles keep their keys; every other colour gets a key no role uses, so
    the app never mistakes a theme's gold for a light. `recolor` maps a
    colour to the one this file says, for a night sheet drawn as the day's.
    """
    colours = []
    for _, _, frames in parts:
        for frame in frames:
            for y in range(frame.height):
                for x in range(frame.width):
                    colour = frame.get(x, y)
                    if colour is not None and colour not in colours:
                        colours.append(colour)
    plain = [c for c in colours if not isinstance(c, Role)]
    if len(plain) > len(_POOL):
        raise ValueError(f"{path}: {len(plain)} colours, more than the {len(_POOL)} keys")
    keys = {c: c.key for c in colours if isinstance(c, Role)}
    keys.update(zip(plain, _POOL))

    lines = [f"# {line}".rstrip() for line in comment.strip().splitlines()]
    script = os.path.relpath(os.path.abspath(_caller()), _root())
    lines += ["#", f"# Generated by {script}; change that and rerun it, not this.", "colors"]
    for colour in colours:
        if isinstance(colour, Role):
            lines.append(f"  {colour.key} {colour.preview}")
        else:
            lines.append(f"  {keys[colour]} {recolor(colour) if recolor else colour}")
    for name, fps, frames in parts:
        width, height = frames[0].width, frames[0].height
        lines += ["", f"animation {name} {fps:g}"]
        for i, frame in enumerate(frames):
            if i:
                lines.append("")
            for y in range(height):
                lines.append("  " + "".join(keys.get(frame.get(x, y), ".") for x in range(width)))
    lines.append("")
    with open(os.path.join(_root(), path), "w") as f:
        f.write("\n".join(lines))
    print(f"wrote {path}: {len(parts)} parts, {len(plain)} colours")


def recoloured(mapping):
    """A recolouring for `write`: each colour in `mapping` to its other
    page's, the rest as they are."""
    return lambda colour: mapping.get(colour, colour)


def dulled(canvas, amount=0.75, toward="#7a7a7a"):
    """A canvas with every colour but a role's drained toward grey: a
    container that has stopped."""
    from pixel import mix
    c = canvas.copy()
    for point, colour in list(c.pixels.items()):
        if not isinstance(colour, Role):
            c.pixels[point] = mix(colour, toward, amount)
    return c


# What a run's screen shows, eight by five, as the built-in screens do, so
# a run reads the same in every theme: a tick, a cross, a question, lines
# of output, a skipped mark, a stop and nothing yet.
GLYPHS = {
    "done": ["......g.", ".....g..", ".g..g...", "..gg....", "........"],
    "failed": ["........", "..g..g..", "...gg...", "..g..g..", "........"],
    "waiting": ["...gg...", "..g..g..", "....g...", "........", "....g..."],
    "working": ["g.gggg..", "........", "g.ggg...", "........", "g.g....."],
    "missed": ["........", ".ggg....", "..g..gg.", ".ggg..g.", ".....gg."],
    "stopped": ["........", "........", ".gggggg.", "........", "........"],
    "next": ["........", "........", "........", "........", "........"],
}


def runs(body, at):
    """A run part per state: `body` with its screen, eight by five at
    `at`, showing that state's glyph."""
    legend = {"s": SCREEN, "g": GLYPH}
    return [
        (f"run-{state}", 1, [over(body, [row.replace(".", "s") for row in glyph], legend, *at)])
        for state, glyph in GLYPHS.items()
    ]


def circle_spinner(head=("x", "b", "c"), rest="d"):
    """A five-pixel ring with a head running round it: twelve steps."""
    ring = [(1, 0), (2, 0), (3, 0), (4, 1), (4, 2), (4, 3), (3, 4), (2, 4), (1, 4), (0, 3), (0, 2), (0, 1)]
    frames = []
    for step in range(len(ring)):
        c = Canvas(5, 5, native=True)
        for i, (x, y) in enumerate(ring):
            behind = (step - i) % len(ring)
            tone = head[behind] if behind < len(head) else rest
            if tone:
                c.native(x, y, TONES[tone])
        frames.append(c)
    return frames


def frames(name, rows_list, legend=None):
    """Canvases from a list of maps, one frame each."""
    return [draw(rows, legend or TONES, f"{name} {i}") for i, rows in enumerate(rows_list)]
