"""The cyberpunk theme's ornaments: gunmetal, neon tube and circuitry.

- neon-frame: the window's edge, a riveted gunmetal bezel with a magenta
  tube inside it, chamfered corner brackets with hazard stripes and a
  status LED, a readout plate on top and a vent grille below;
- neon-tube: the dividers, a magenta tube in clamps with a junction box;
- neon-tick: between tabs, a short ice-blue light bar with a node;
- neon-trace: the bar's seam, a circuit trace with pads.

On a dark background a dark outline vanishes, so these edge themselves in
light instead: the tube's glow, a lit bevel along the metal.
"""

from pixel import Axis, Canvas, Mask, ellipse, hue_ramp, mix, poly, rect, rule_parts, sheet, stroke, tile

INK = "#05040a"
METAL = [INK] + hue_ramp("#15121f", "#6e6890", 4, shift=0.03)
NEON = ["#3a0a24", "#a01c5a", "#ff2e88", "#ff8ac0", "#ffe0ee"]
ICE = ["#0a3038", "#1e8a96", "#7df9ff", "#e8ffff"]
ULTRA = ["#2a1a44", "#6a3aa8", "#c264ff"]
HAZARD = ["#2a2008", "#ffd166"]
GREEN = "#3cff9a"
GLOW = mix("#0a0812", NEON[2], 0.25)

BAND = 10


def band_layers(c, depth_of, along_of):
    """The bezel by depth from the outer edge: metal, a gap, the tube, glow."""
    pixels = [(x, y) for x in range(c.width) for y in range(c.height)]
    plate = Mask(p for p in pixels if 1 <= depth_of(*p) <= 4)
    c.paint(plate, METAL[1:], outline=False, roundness=2, dither=0.5)
    for x, y in pixels:
        d, a = depth_of(x, y), along_of(x, y) % 12
        if d == 0:
            c.put(x, y, INK)
        elif d == 1:
            c.put(x, y, METAL[4])              # the lit bevel on the outer lip
        elif 2 <= d <= 3 and a in (5, 6):
            c.put(x, y, INK)                   # a vent slot
        elif d == 3 and a == 0:
            c.put(x, y, METAL[4])              # a rivet, lit
        elif d == 4 and a == 0:
            c.put(x, y, METAL[1])
        elif d == 5:
            c.put(x, y, INK)
        elif d == 6:
            c.put(x, y, NEON[2])
        elif d == 7:
            c.put(x, y, NEON[4] if a % 6 else NEON[3])
        elif d == 8:
            c.put(x, y, NEON[2])
        elif d == 9 and (x + y) % 2 == 0:
            c.put(x, y, GLOW)                  # the tube lighting the wall


def edge(side, length=12):
    def build(c):
        w, h = c.width, c.height
        depth = {
            "top": lambda x, y: y, "bottom": lambda x, y: h - 1 - y,
            "left": lambda x, y: x, "right": lambda x, y: w - 1 - x,
        }[side]
        along = (lambda x, y: x) if side in ("top", "bottom") else (lambda x, y: y)
        band_layers(c, depth, along)
    return tile(build, length, BAND, horizontal=side in ("top", "bottom"))


def corner(fx, fy, size=26):
    c = Canvas(size, size)
    X = (lambda x: x) if not fx else (lambda x: size - 1 - x)
    Y = (lambda y: y) if not fy else (lambda y: size - 1 - y)
    band_layers(c, lambda x, y: min(X(x), Y(y)), lambda x, y: max(X(x), Y(y)))

    def at(x, y):
        return (size - 1 - x if fx else x, size - 1 - y if fy else y)

    def p(*points):
        return poly(*(at(x, y) for x, y in points))

    # A chamfered bracket over the corner, inside the band: anything
    # reaching further in would cover the pane's corner, which is where a
    # pane's sprite sits. Its diagonal is striped with hazard paint.
    bracket = p((0, 0), (25, 0), (25, 4), (10, 4), (4, 10), (4, 25), (0, 25))
    c.paint(bracket, METAL, roundness=1.5, lit_outline=True, dither=0.4)
    plate = p((1, 1), (9, 1), (1, 9))
    for x, y in plate:
        if not c.inside(x, y):
            continue
        lx, ly = at(x, y)
        c.put(x, y, HAZARD[1] if (lx + ly) // 2 % 2 == 0 else HAZARD[0])
    # Status lights along each arm, and screws at the ends.
    for u in (14, 17):
        for x, y in (at(u, 2), at(2, u)):
            c.put(round(x), round(y), ICE[2] if u == 14 else NEON[3])
    for x, y in (at(23, 2), at(2, 23)):
        c.put(round(x), round(y), METAL[4])
    return c


def readout(bottom=False):
    """A plate astride the top edge: three LEDs and a scrolling bar code."""
    w, h = 40, 14
    c = Canvas(w, h)
    depth = (lambda x, y: h - 1 - y) if bottom else (lambda x, y: y)
    band = Canvas(w, h)
    band_layers(band, lambda x, y: depth(x, y) if depth(x, y) < BAND else 99, lambda x, y: x)
    c.pixels.update({p: v for p, v in band.pixels.items() if depth(*p) < BAND})
    top = 1 if not bottom else h - 12
    shape = poly((4, top), (w - 5, top), (w - 1, top + 4), (w - 1, top + 10), (0, top + 10), (0, top + 4))
    c.paint(shape, METAL, roundness=1.5, lit_outline=True, dither=0.3)
    c.fill(rect(4, top + 3, w - 8, 5), INK)
    if not bottom:
        for i, color in enumerate((ICE[2], NEON[2], GREEN)):
            c.put(6 + i * 3, top + 5, color)
            c.put(6 + i * 3, top + 4, mix(color, "#ffffff", 0.5))
        for x in range(17, w - 6):
            if (x * 7) % 5 < 3:
                c.put(x, top + 4 + (x % 3 == 0), ICE[1])
        c.dots(ICE[2], (w - 7, top + 5), (w - 8, top + 5))
    else:
        # A vent grille: slats lit along their top edge.
        for x in range(6, w - 6, 3):
            c.dots(METAL[2], (x, top + 4), (x + 1, top + 4))
            c.dots(METAL[1], (x, top + 5), (x + 1, top + 5), (x, top + 6), (x + 1, top + 6))
    return c


def connector(right=False):
    """A cable socket on each side edge."""
    w, h = 12, 22
    c = Canvas(w, h)
    depth = (lambda x, y: w - 1 - x) if right else (lambda x, y: x)
    band = Canvas(w, h)
    band_layers(band, lambda x, y: depth(x, y) if depth(x, y) < BAND else 99, lambda x, y: y)
    c.pixels.update({p: v for p, v in band.pixels.items() if depth(*p) < BAND})
    x0 = 1 if not right else w - 10
    c.paint(rect(x0, 2, 9, 18), METAL, roundness=1.5, lit_outline=True)
    for i, y in enumerate(range(5, 18, 4)):
        c.fill(rect(x0 + 2, y, 5, 2), INK)
        c.put(x0 + 3 + i % 3, y, (ICE[2], NEON[2], ULTRA[2])[i % 3])
    return c


frame_parts = [
    ("top-left", corner(0, 0)), ("top-right", corner(1, 0)),
    ("bottom-left", corner(0, 1)), ("bottom-right", corner(1, 1)),
    ("top", edge("top")), ("bottom", edge("bottom")),
    ("left", edge("left")), ("right", edge("right")),
    ("top-center", readout()), ("bottom-center", readout(bottom=True)),
    ("left-center", connector()), ("right-center", connector(right=True)),
]


# MARK: - The tube

TUBE = 7


def tube(axis, length=20):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            for v, color in ((1, GLOW), (2, NEON[2]), (3, NEON[4]), (4, NEON[2]), (5, GLOW)):
                if v in (1, 5) and (u + v) % 2:
                    continue
                axis.put(c, u, v, color)
        # Clamps holding it to the wall.
        for start in range(0, span, length):
            u = start + length // 2
            c.paint(axis.rect(u - 1, 0, 3, TUBE), METAL, roundness=1, lit_outline=True)
            axis.put(c, u, 3, METAL[4])
    return tile(build, length, TUBE, axis.horizontal)


def junction(axis):
    c = axis.canvas(13, 13)
    c.paint(axis.rect(0, 0, 13, 13), METAL, roundness=2, lit_outline=True, dither=0.3)
    c.fill(axis.rect(3, 3, 7, 7), INK)
    c.paint(axis.ellipse(6, 6, 2.6, 2.6), [INK, ICE[1], ICE[2], ICE[3]], roundness=2)
    for u, v in ((1, 1), (11, 1), (1, 11), (11, 11)):
        axis.put(c, u, v, METAL[4])
    return c


def tube_cap(axis, end=False):
    c = axis.canvas(5, TUBE)
    c.paint(axis.rect(0, 0, 5, TUBE), METAL, roundness=1.5, lit_outline=True)
    axis.put(c, 2, 3, NEON[3])
    return c


tube_parts = rule_parts(lambda a: [("", tube(a)), ("-center", junction(a)),
                                   ("-start", tube_cap(a)), ("-end", tube_cap(a, end=True))])


# MARK: - The tick

def tick(axis, length=4):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            axis.put(c, u, 2, ICE[1] if u % length else ICE[2])
    return tile(build, length, 5, axis.horizontal)


def node(axis):
    c = axis.canvas(9, 5)
    c.paint(axis.poly((4, 0), (8, 2), (4, 4), (0, 2)), [ICE[0], ICE[1], ICE[2], ICE[3]], roundness=1.5)
    return c


def tick_cap(axis):
    c = axis.canvas(2, 5)
    axis.put(c, 0, 2, ULTRA[2])
    axis.put(c, 1, 2, ULTRA[1])
    return c


tick_parts = rule_parts(lambda a: [("", tick(a)), ("-center", node(a)),
                                   ("-start", tick_cap(a)), ("-end", tick_cap(a))])


# MARK: - The trace

def trace(axis, length=24):
    def build(c):
        span = c.width if axis.horizontal else c.height
        for u in range(span):
            axis.put(c, u, 2, ULTRA[1])
        for start in range(0, span, length):
            # A pad, and a branch stepping off to a via.
            axis.put(c, start + 3, 1, ULTRA[2])
            axis.put(c, start + 3, 2, NEON[3])
            axis.put(c, start + 3, 3, ULTRA[2])
            axis.put(c, start + 2, 2, ULTRA[2])
            axis.put(c, start + 4, 2, ULTRA[2])
            for i in range(4):
                axis.put(c, start + 12 + i, 3 + (i > 1), ULTRA[0] if i < 3 else ULTRA[1])
            axis.put(c, start + 16, 4, ICE[1])
    return tile(build, length, 5, axis.horizontal)


trace_parts = rule_parts(lambda a: [("", trace(a))])


sheet("themes/ornaments/neon-frame.sprite", """
The sublevel's window frame: a riveted gunmetal bezel round a magenta
tube, chamfered hazard-striped corners with a status light, a readout on
top, a vent grille below and a cable socket on each side.
""", frame_parts)
sheet("themes/ornaments/neon-tube.sprite", """
A magenta neon tube in clamps, with a junction box, for the dividers.
""", tube_parts)
sheet("themes/ornaments/neon-tick.sprite", """
A short ice-blue light bar with a diamond node, between tabs.
""", tick_parts)
sheet("themes/ornaments/neon-trace.sprite", """
A circuit trace with pads and vias, along the tab bar's seam.
""", trace_parts)
