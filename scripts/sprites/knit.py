"""The cozy theme's ornaments: a hand-knitted blanket edge and its notions.

- knit-frame: the window's edge, a band of sage stockinette with a cream
  stitched hem, wooden buttons at the corners and sides, a pink heart
  patch on top and a paw patch below;
- knit-cord: the dividers, a knitted cord with a wooden button midway;
- paw: between tabs, a running stitch with a pink paw print;
- stitch: the bar's seam, a running stitch in latte thread.

Stockinette is columns of V stitches, so the band repeats every stitch
across and every row deep: a tile of one stitch is seamless.
"""

from cozy import HEART, INK, LATTE, PINK
from pixel import Canvas, ellipse, hue_ramp, lit_by, mix, poly, rule_parts, sheet, tile

WOOL = ["#3e5236"] + hue_ramp("#5e7a50", "#d4e6c0", 4, shift=0.02)
HEM = "#f3e6cf"
WOOD = ["#5a3a22"] + hue_ramp("#8a5a34", "#e8c08a", 4, shift=0.03)
ROSE = [mix(INK, HEART[0], 0.5)] + HEART

BAND = 9


def knit(c, depth_of, along_of):
    """Stockinette by depth from the outer edge: a dark edge, rows of V
    stitches, a cream hem stitched along the inside."""
    for x in range(c.width):
        for y in range(c.height):
            d, a = depth_of(x, y), along_of(x, y)
            if d < 0 or d >= BAND:
                continue
            if d == 0:
                c.put(x, y, WOOL[0])
            elif d <= 6:
                # Each stitch is four wide and three deep: the V's arms lit,
                # its point and the gap between columns in shadow.
                p, q = a % 4, (d - 1) % 3
                if (p in (0, 3) and q == 0) or (p in (1, 2) and q == 1):
                    colour = WOOL[3] if p < 2 else WOOL[4]
                elif q == 2 and p in (0, 3):
                    colour = WOOL[1]
                else:
                    colour = WOOL[2]
                c.put(x, y, colour)
            elif d == 7:
                # The hem, with a running stitch along it.
                c.put(x, y, WOOL[1] if a % 4 == 3 else HEM)
            else:
                c.put(x, y, mix(HEM, WOOL[1], 0.55))


def edge(side, length=12):
    def build(c):
        w, h = c.width, c.height
        depth = {
            "top": lambda x, y: y, "bottom": lambda x, y: h - 1 - y,
            "left": lambda x, y: x, "right": lambda x, y: w - 1 - x,
        }[side]
        along = (lambda x, y: x) if side in ("top", "bottom") else (lambda x, y: y)
        knit(c, depth, along)
    return tile(build, length, BAND, horizontal=side in ("top", "bottom"))


def button(c, x, y, r=3.4):
    """A wooden button with four holes."""
    c.paint(ellipse(x, y, r, r), WOOD, roundness=r * 0.6, dither=0.3)
    c.paint(ellipse(x, y, r - 1.2, r - 1.2), WOOD[:1] + WOOD[1:4], outline=False, roundness=1)
    for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
        c.put(round(x + dx * 0.8), round(y + dy * 0.8), WOOD[0])


def corner(fx, fy, size=16):
    c = Canvas(size, size)
    X = (lambda x: x) if not fx else (lambda x: size - 1 - x)
    Y = (lambda y: y) if not fy else (lambda y: size - 1 - y)
    knit(c, lambda x, y: min(X(x), Y(y)), lambda x, y: max(X(x), Y(y)))
    # The button sits in the band, where it is painted: lit from the top
    # left whichever corner it is.
    cx = 4.5 if not fx else size - 5.5
    cy = 4.5 if not fy else size - 5.5
    button(c, cx, cy)
    return c


def heart_patch(bottom=False):
    """A pink heart sewn onto the band."""
    w, h = 14, BAND
    c = Canvas(w, h)
    depth = (lambda x, y: h - 1 - y) if bottom else (lambda x, y: y)
    knit(c, depth, lambda x, y: x)
    top = 1 if not bottom else 1
    shape = (ellipse(4.6, top + 2, 2.6, 2.2) | ellipse(8.4, top + 2, 2.6, 2.2)
             | poly((2, top + 2.5), (11, top + 2.5), (6.5, top + 7)))
    c.paint(shape, ROSE, roundness=1.5)
    c.put(4, top + 1, HEART[2])
    return c


def paw_patch(bottom=True):
    w, h = 14, BAND
    c = Canvas(w, h)
    depth = (lambda x, y: h - 1 - y) if bottom else (lambda x, y: y)
    knit(c, depth, lambda x, y: x)
    paw(c, 6.5, 4.5, PINK)
    return c


def paw(c, x, y, ramp=PINK):
    """A paw print: a pad and three toes, centred near (x, y)."""
    c.fill(ellipse(x, y + 1, 1.8, 1.3), ramp[0])
    for tx, ty in ((-2, -1), (0, -2), (2, -1)):
        c.put(round(x + tx), round(y + ty), ramp[0])
    c.put(round(x), round(y + 1), ramp[1])


def side_button(right=False):
    w, h = BAND, 12
    c = Canvas(w, h)
    depth = (lambda x, y: w - 1 - x) if right else (lambda x, y: x)
    knit(c, depth, lambda x, y: y)
    button(c, (w - 1) / 2 - (0.5 if not right else -0.5), 5.5)
    return c


frame_parts = [
    ("top-left", corner(0, 0)), ("top-right", corner(1, 0)),
    ("bottom-left", corner(0, 1)), ("bottom-right", corner(1, 1)),
    ("top", edge("top")), ("bottom", edge("bottom")),
    ("left", edge("left")), ("right", edge("right")),
    ("top-center", heart_patch()), ("bottom-center", paw_patch()),
    ("left-center", side_button()), ("right-center", side_button(right=True)),
]


# MARK: - The cord

CORD = 6


def cord(axis, length=4):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            for v in range(CORD):
                if v in (0, CORD - 1):
                    colour = WOOL[0]
                else:
                    # Knitted cord twists: chevrons running along it.
                    p = (u + abs(v - 2.5) * 1.5) % length
                    colour = WOOL[3] if p < 1.2 else WOOL[2] if p < 2.6 else WOOL[1]
                axis.put(c, u, v, colour)
    return tile(build, length, CORD, axis.horizontal)


def cord_button(axis):
    c = axis.canvas(10, 10)
    button(c, 4.5, 4.5, r=4.2)
    return c


def knot(axis, end=False):
    c = axis.canvas(4, CORD)
    c.paint(axis.ellipse(1.5, 2.5, 1.8, 2.6), WOOL, roundness=1.2)
    return c


cord_parts = rule_parts(lambda a: [("", cord(a)), ("-center", cord_button(a)),
                                   ("-start", knot(a)), ("-end", knot(a, end=True))])


# MARK: - Between tabs

def running_stitch(axis, colour, length=5, across=5):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            if u % length < 3:
                axis.put(c, u, across // 2, colour)
    return tile(build, length, across, axis.horizontal)


def paw_part(axis):
    c = axis.canvas(9, 9)
    paw(c, 4, 4, PINK)
    return c


paw_parts = rule_parts(lambda a: [("", running_stitch(a, LATTE[3], across=9)), ("-center", paw_part(a))])


# MARK: - The seam

def seam(axis, length=6):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            if u % length < 4:
                axis.put(c, u, 1, LATTE[2])
                axis.put(c, u, 2, LATTE[1])
    return tile(build, length, 4, axis.horizontal)


seam_parts = rule_parts(lambda a: [("", seam(a))])


sheet("themes/ornaments/knit-frame.sprite", """
A hand-knitted blanket edge: sage stockinette with a cream stitched hem,
wooden buttons at the corners and sides, a pink heart patch on top and a
paw patch below.
""", frame_parts)
sheet("themes/ornaments/knit-cord.sprite", """
A knitted cord with a wooden button midway, for the dividers.
""", cord_parts)
sheet("themes/ornaments/paw.sprite", """
A running stitch with a pink paw print, between tabs.
""", paw_parts)
sheet("themes/ornaments/stitch.sprite", """
A running stitch in latte thread, along the tab bar's seam.
""", seam_parts)

# The same blanket in a dim room. It is a whole frame's worth of bright wool,
# so it dims further than the cats; the heart and the paw stay warm.
DIM = lit_by((0.50, 0.46, 0.44), keep=HEART + PINK)
sheet("themes/ornaments/knit-frame-night.sprite", """
The hand-knitted blanket edge, in a dim room.
""", frame_parts, recolor=DIM)
sheet("themes/ornaments/knit-cord-night.sprite", """
The knitted cord, in a dim room.
""", cord_parts, recolor=DIM)
sheet("themes/ornaments/paw-night.sprite", """
The running stitch and paw print, in a dim room.
""", paw_parts, recolor=DIM)
sheet("themes/ornaments/stitch-night.sprite", """
The running stitch, in a dim room.
""", seam_parts, recolor=DIM)
