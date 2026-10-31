"""The fantasy theme's ornaments: a book's gilt and leather binding.

Four sheets, each a set of parts the app tiles along the chrome:

- gilt-frame: the window's edge, a tooled leather band with a gold fillet,
  gold corner brackets set with garnets, and a clasp on the top and bottom;
- gilt-rod: the dividers between pages, a gold rod with collars and a
  rosette at its middle;
- fleuron: between the ledger's entries, a hairline of gold with a printer's
  flower at its centre;
- gilt-cord: the ledger's seam, a twisted gold cord.

Every part is painted where it sits, never mirrored from another: the
light comes from the top left for all of them, and a mirrored corner would
be lit from the wrong side.
"""

import math

from pixel import Axis, Canvas, Mask, ellipse, hue_ramp, mix, poly, rule_parts, sheet, stroke, tile

INK = "#1e120a"
LEATHER = [INK] + hue_ramp("#2a160c", "#7a4e2c", 4, shift=0.02, saturate=0.1)
GOLD = [INK] + hue_ramp("#5a3a12", "#fff0b0", 5, shift=0.05, saturate=0.15)
GARNET = ["#2a0a08"] + hue_ramp("#5a0e10", "#ff9a7a", 4, shift=-0.03, saturate=0.1)
LAPIS = ["#0a1430"] + hue_ramp("#14306a", "#9ac4ff", 4, shift=0.02)

BAND = 11


# MARK: - The frame

def band_layers(c, depth_of, along_of, length):
    """The binding's band, by depth from the window's outer edge.

    `depth_of(x, y)` is how far in a pixel is, `along_of(x, y)` how far
    along; the band is painted layer by layer as masks, so the gold fillet
    is shaded as a rod wherever it runs.
    """
    pixels = [(x, y) for x in range(c.width) for y in range(c.height)]
    leather = [p for p in pixels if 1 <= depth_of(*p) <= 6]
    fillet = [p for p in pixels if 7 <= depth_of(*p) <= 9]
    c.paint(Mask(leather), LEATHER, outline=False, roundness=3, dither=0.6)
    c.paint(Mask(fillet), GOLD[1:], outline=False, roundness=1.5)
    for x, y in pixels:
        d, a = depth_of(x, y), along_of(x, y) % 8
        if d in (0, 10):
            c.put(x, y, INK)
        # Blind tooling: a gold lozenge every eight pixels, dots between,
        # and a fine ruled line inside it, as a binder's roll leaves.
        elif d == 3 and a == 0:
            c.put(x, y, GOLD[4])
        elif (d in (2, 4) and a in (7, 1)) or (d == 3 and a in (6, 2)):
            c.put(x, y, GOLD[2])
        elif d == 3 and a == 4:
            c.put(x, y, LEATHER[1])
        elif d == 6:
            c.put(x, y, LEATHER[1])


def edge(side, length=16):
    """One tile of the band along `side`: top, bottom, left or right."""
    def build(c):
        w, h = c.width, c.height
        depth = {
            "top": lambda x, y: y, "bottom": lambda x, y: h - 1 - y,
            "left": lambda x, y: x, "right": lambda x, y: w - 1 - x,
        }[side]
        along = (lambda x, y: x) if side in ("top", "bottom") else (lambda x, y: y)
        band_layers(c, depth, along, length)
    return tile(build, length, BAND, horizontal=side in ("top", "bottom"))


def corner(fx, fy, size=28):
    """The band turning a corner, and a gold bracket with a garnet over it.

    `fx`, `fy` say which corner: 0 for the left or top, 1 for the right or
    bottom. Geometry is mirrored; light is not.
    """
    c = Canvas(size, size)
    X = (lambda x: x) if not fx else (lambda x: size - 1 - x)
    Y = (lambda y: y) if not fy else (lambda y: size - 1 - y)
    band_layers(c, lambda x, y: min(X(x), Y(y)), lambda x, y: max(X(x), Y(y)), 8)

    def at(x, y):
        return (size - 1 - x if fx else x, size - 1 - y if fy else y)

    def p(*points):
        return poly(*(at(x, y) for x, y in points))

    # A bracket: an L of gold along both edges, with a scroll at each end
    # and a square boss over the corner itself.
    arm = p((1, 1), (23, 1), (25, 3), (23, 5.5), (7, 5.5), (5.5, 7), (5.5, 23), (3, 25), (1, 23))
    c.paint(arm, GOLD, roundness=2, lit_outline=True, dither=0.4)
    # Engraving down each arm, and a scroll curling off its end.
    c.fill(stroke([at(9, 3.2), at(21, 3.2)]), GOLD[2])
    c.fill(stroke([at(3.2, 9), at(3.2, 21)]), GOLD[2])
    for x, y in ((24, 3.5), (3.5, 24)):
        cx, cy = at(x, y)
        c.paint(ellipse(cx, cy, 2.3, 2.3), GOLD, roundness=1.5)
        c.put(round(cx), round(cy), GOLD[1])
    # A leaf on each arm, lying along the fillet rather than reaching in:
    # past the band is a pane's corner, and a pane's sprite sits there.
    for leaf in (p((9, 7), (15, 6.5), (18, 8), (14, 9.5), (10, 9)), p((7, 9), (6.5, 15), (8, 18), (9.5, 14), (9, 10))):
        c.paint(leaf, GOLD, roundness=1.2, lit_outline=True)
    bx, by = at(7, 7)
    c.paint(poly((bx, by - 6.5), (bx + 6.5, by), (bx, by + 6.5), (bx - 6.5, by)), GOLD, roundness=2.5,
            lit_outline=True)
    c.paint(ellipse(bx, by, 3.3, 3.3), GARNET, roundness=2.5)
    c.dots(GARNET[4], (round(bx - 1), round(by - 1)))
    c.dots(mix(GARNET[4], "#ffffff", 0.6), (round(bx - 1.5), round(by - 1.5)))
    return c


def clasp(bottom=False):
    """A gold clasp astride the top or bottom edge, a lapis cabochon in it."""
    w, h = 34, 17
    c = Canvas(w, h)
    # The band runs under it, so the clasp sits on the binding.
    depth = (lambda x, y: h - 1 - y) if bottom else (lambda x, y: y)
    band = Canvas(w, h)
    band_layers(band, lambda x, y: depth(x, y) if depth(x, y) < BAND else 99, lambda x, y: x, 8)
    c.pixels.update({p: v for p, v in band.pixels.items() if depth(*p) < BAND})
    cy = 7.5 if not bottom else h - 8.5
    m = w / 2 - 0.5
    plate = ellipse(m, cy, 15, 4.6) | poly((1, cy), (m, cy - 7.5), (w - 2, cy), (m, cy + 7.5))
    c.paint(plate, GOLD, roundness=3, lit_outline=True, dither=0.4)
    # Engraved scrolls either side of the stone, and a bead at each tip.
    for side in (-1, 1):
        x0 = m + side * 6.5
        c.fill(stroke([(x0, cy - 2.5), (x0 + side * 3.5, cy - 0.5), (x0 + side * 6, cy - 1.5)]), GOLD[1])
        c.fill(stroke([(x0, cy + 2.5), (x0 + side * 3.5, cy + 0.5), (x0 + side * 6, cy + 1.5)]), GOLD[1])
        c.paint(ellipse(m + side * 13.5, cy, 1.5, 1.5), GARNET[1:], outline=False, roundness=1)
    c.paint(ellipse(m, cy, 4.4, 4), LAPIS, roundness=3, dither=0.4)
    c.dots(LAPIS[4], (round(m - 2), round(cy - 2)), (round(m - 1), round(cy - 2)))
    c.dots(mix(LAPIS[4], "#ffffff", 0.7), (round(m - 2), round(cy - 3)))
    return c


def side_boss(right=False):
    """A small rosette on the left and right edges."""
    w, h = 14, 20
    c = Canvas(w, h)
    depth = (lambda x, y: w - 1 - x) if right else (lambda x, y: x)
    band = Canvas(w, h)
    band_layers(band, lambda x, y: depth(x, y) if depth(x, y) < BAND else 99, lambda x, y: y, 8)
    c.pixels.update({p: v for p, v in band.pixels.items() if depth(*p) < BAND})
    cx = 5.5 if not right else w - 6.5
    c.paint(ellipse(cx, 9.5, 5, 8.5), GOLD, roundness=2.5, lit_outline=True, dither=0.4)
    for dy in (-5, 5):
        c.paint(ellipse(cx, 9.5 + dy, 1.6, 1.4), GOLD[1:], outline=False, roundness=1)
    c.paint(ellipse(cx, 9.5, 2.8, 2.8), GARNET, roundness=2)
    c.put(round(cx - 1), 8, GARNET[4])
    return c


frame_parts = [
    ("top-left", corner(0, 0)), ("top-right", corner(1, 0)),
    ("bottom-left", corner(0, 1)), ("bottom-right", corner(1, 1)),
    ("top", edge("top")), ("bottom", edge("bottom")),
    ("left", edge("left")), ("right", edge("right")),
    ("top-center", clasp()), ("bottom-center", clasp(bottom=True)),
    ("left-center", side_boss()), ("right-center", side_boss(right=True)),
]


# MARK: - The rod

ROD = 7


def rod_tile(axis, length=16):
    def build(c):
        span = c.width if axis.horizontal else c.height
        c.paint(axis.rect(0, 2, span, 3), GOLD[1:], outline=False, roundness=1.5)
        for u in range(span):
            axis.put(c, u, 1, INK)
            axis.put(c, u, 5, INK)
        # Collars: a bead every tile, a ring of darker gold either side.
        for start in range(0, span, length):
            u = start + length // 2
            c.paint(axis.ellipse(u, 3, 1.8, 3.2), GOLD, roundness=1.5)
    return tile(build, length, ROD, axis.horizontal)


def rod_cap(axis, end=False):
    length = 7
    c = axis.canvas(length, ROD)
    u0 = 0 if not end else length - 1
    d = 1 if not end else -1
    c.paint(axis.rect(min(u0, u0 + d * 6), 2, 7, 3), GOLD[1:], outline=False, roundness=1.5)
    for i in range(7):
        axis.put(c, u0 + d * i, 1, INK)
        axis.put(c, u0 + d * i, 5, INK)
    knob = axis.poly((u0, 3), (u0 + d * 2, 0), (u0 + d * 4.5, 1.5), (u0 + d * 4.5, 4.5), (u0 + d * 2, 6))
    c.paint(knob, GOLD, roundness=1.5, lit_outline=True)
    return c


def rosette(axis):
    size = 13
    c = axis.canvas(size, size)
    m = size / 2 - 0.5
    for i in range(8):
        a = i * math.pi / 4
        c.paint(ellipse(m + 3.8 * math.cos(a), m + 3.8 * math.sin(a), 1.9, 1.9), GOLD, roundness=1.2)
    c.paint(ellipse(m, m, 3.4, 3.4), GOLD, roundness=2, lit_outline=True)
    c.paint(ellipse(m, m, 2, 2), GARNET, roundness=1.5)
    c.put(round(m - 1), round(m - 1), GARNET[4])
    return c


rod_parts = rule_parts(lambda a: [("", rod_tile(a)), ("-start", rod_cap(a)), ("-end", rod_cap(a, end=True)),
                                  ("-center", rosette(a))])


# MARK: - The fleuron

def hairline(axis, length=6):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            axis.put(c, u, 3, GOLD[4])
            axis.put(c, u, 4, GOLD[2])
            if u % length == 0:
                axis.put(c, u, 1, GOLD[3])
                axis.put(c, u, 6, GOLD[2])
    return tile(build, length, 8, axis.horizontal)


def fleuron(axis):
    """A printer's flower: a diamond with a leaf curling out each side."""
    c = axis.canvas(23, 8)
    for d in (-1, 1):
        leaf = axis.poly((11 + d * 2, 3.5), (11 + d * 6, 0.5), (11 + d * 10, 2.5), (11 + d * 7, 4),
                         (11 + d * 4, 4.5))
        c.paint(leaf, GOLD, roundness=1.2, lit_outline=True)
        axis.put(c, round(11 + d * 7), 2, GOLD[1])
    c.paint(axis.poly((11, 0), (14.5, 3.5), (11, 7), (7.5, 3.5)), GOLD, roundness=1.5, lit_outline=True)
    c.paint(axis.ellipse(11, 3.5, 1.3, 1.3), GARNET[1:], outline=False, roundness=1)
    return c


def finial(axis, end=False):
    c = axis.canvas(5, 8)
    u = 1 if not end else 3
    c.paint(axis.ellipse(u, 3.5, 1.5, 1.5), GOLD, roundness=1)
    axis.put(c, 4 if not end else 0, 3, GOLD[4])
    axis.put(c, 4 if not end else 0, 4, GOLD[2])
    return c


fleuron_parts = rule_parts(lambda a: [("", hairline(a)), ("-center", fleuron(a)),
                                      ("-start", finial(a)), ("-end", finial(a, end=True))])


# MARK: - The cord

def cord(axis, length=4):
    """Two strands twisted: diagonal bands, light on each strand's crown."""
    def build(c):
        span = c.width if axis.horizontal else c.height
        shades = [GOLD[2], GOLD[4], GOLD[3], GOLD[1]]
        for u in range(span):
            for v in range(1, 5):
                axis.put(c, u, v, shades[(u + v) % length])
            axis.put(c, u, 0, INK)
            axis.put(c, u, 5, INK)
    return tile(build, length, 6, axis.horizontal)


cord_parts = rule_parts(lambda a: [("", cord(a))])


sheet("themes/ornaments/gilt-frame.sprite", """
The scriptorium's window frame: a tooled leather band edged with a gold
fillet, gold brackets set with garnets at the corners, a lapis clasp top
and bottom and a rosette on each side.
""", frame_parts)
sheet("themes/ornaments/gilt-rod.sprite", """
A gilt rod with collars and a rosette, for the binding between pages.
""", rod_parts)
sheet("themes/ornaments/fleuron.sprite", """
A gold hairline with a printer's flower at its centre, between the
ledger's entries.
""", fleuron_parts)
sheet("themes/ornaments/gilt-cord.sprite", """
A twisted gold cord along the ledger's seam.
""", cord_parts)
