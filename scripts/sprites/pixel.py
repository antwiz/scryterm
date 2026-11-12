"""A small pixel-art kit for drawing the shipped sprites.

The sprites are too detailed to type frame by frame: a 40-pixel creature
with a five-step shading ramp, in a dozen frames, is thousands of
characters that must agree with each other. So each sprite is a script
that builds its frames from shapes, and this module does what a pixel
artist does by hand to each shape:

- shades it from one light, top left, in steps of a colour ramp, using a
  height field raised from the shape's own outline -- any silhouette gets
  a plausible volume, not just circles;
- outlines it in the ramp's darkest colour, so a part drawn over another
  (a wing over a body) separates from it instead of merging.

On top of that, the finer tools a sprite this size can afford:

- `dither` blends neighbouring shades with an ordered checker along their
  border, which reads as a smoother turn of the form than a hard step;
- `texture` is a function of the pixel added to the light before it is
  quantized, so scales, feathers or grain follow the shading instead of
  being stamped over it;
- `hue_ramp` builds a ramp that shifts hue as it darkens, cooler in shadow
  and warmer in light, which is what makes a palette look painted;
- particles: `Canvas.emit` marks a burst on a frame, and `write` takes
  the particles' definitions.

The house style is flat and bold (`FLAT`): whatever ramp a script hands
`paint`, a shape gets four tones -- shadow, body, light, a highlight --
with no dither and no texture, and a dark edge in its own colour. `write`
can then wrap every frame in a second, solid outline (`bold=`), which is
what makes a sprite read as thick and solid at a glance rather than drawn
in thin lines. Five-step shading, dither and feather noise only muddied a
thirty-pixel sprite; the detail goes into shapes, highlights and marks.

The output is an ordinary `.sprite` file, still readable and editable, but
regenerate it from the script rather than editing it: the script is the
source.

Coordinates are pixel centres: pixel (x, y) is the point (x, y), so a
shape centred on 7.5 is symmetric across a 16-pixel-wide canvas.
"""

import colorsys
import math
import os

_n = math.sqrt(0.45**2 + 0.65**2 + 0.62**2)
LIGHT = (-0.45 / _n, -0.65 / _n, 0.62 / _n)

# The flat house style; see the module's docstring. Off brings back the
# full ramps, dither and texture each script asks for.
FLAT = True

# Scales every shape, canvas and placement a script makes, so a sprite
# drawn for one size can be drawn larger: its silhouettes and shading gain
# resolution, and the script adds finer detail at the new size with
# `native` coordinates. One pixel, `put`, becomes the block it covers.
ZOOM = 1.0


def zoom(z):
    global ZOOM
    ZOOM = z


def light_from_right():
    """Lights from the top right: for a sprite drawn facing one way and
    mirrored to face the other, so it ends up lit from the top left."""
    global LIGHT
    LIGHT = (abs(LIGHT[0]), LIGHT[1], LIGHT[2])


def _z(v):
    """A pixel-centre coordinate, zoomed."""
    return (v + 0.5) * ZOOM - 0.5


def _block(v):
    """The zoomed pixels that pixel `v` covers."""
    return range(math.floor(v * ZOOM + 0.5), max(math.floor(v * ZOOM + 0.5) + 1, math.floor((v + 1) * ZOOM + 0.5)))


N4 = ((1, 0), (-1, 0), (0, 1), (0, -1))
N8 = N4 + ((1, 1), (1, -1), (-1, 1), (-1, -1))


class Mask:
    """A set of pixels."""

    def __init__(self, points=()):
        self.points = set(points)

    def __or__(self, other):
        return Mask(self.points | other.points)

    def __sub__(self, other):
        return Mask(self.points - other.points)

    def __and__(self, other):
        return Mask(self.points & other.points)

    def __contains__(self, point):
        return point in self.points

    def __iter__(self):
        return iter(self.points)

    def __bool__(self):
        return bool(self.points)

    def shifted(self, dx, dy):
        return Mask((x + dx, y + dy) for x, y in self.points)

    def mirrored(self, width):
        return Mask((width - 1 - x, y) for x, y in self.points)

    def edge(self):
        """Pixels of the mask with a side neighbour outside it."""
        return Mask(
            (x, y) for x, y in self.points
            if any((x + dx, y + dy) not in self.points for dx, dy in N4)
        )

    def grown(self, by=1):
        points = set(self.points)
        for _ in range(by):
            points |= {(x + dx, y + dy) for x, y in points for dx, dy in N4}
        return Mask(points)


def ellipse(cx, cy, rx, ry):
    cx, cy, rx, ry = _z(cx), _z(cy), rx * ZOOM, ry * ZOOM
    points = []
    for y in range(math.floor(cy - ry), math.ceil(cy + ry) + 1):
        for x in range(math.floor(cx - rx), math.ceil(cx + rx) + 1):
            if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                points.append((x, y))
    return Mask(points)


def rect(x, y, w, h):
    if ZOOM != 1:
        xs = range(math.floor(x * ZOOM + 0.5), math.floor((x + w) * ZOOM + 0.5))
        ys = range(math.floor(y * ZOOM + 0.5), math.floor((y + h) * ZOOM + 0.5))
        return Mask((i, j) for i in xs for j in ys)
    return Mask((x + i, y + j) for i in range(w) for j in range(h))


def poly(*vertices):
    """Pixels whose centre lies inside the polygon, edges included."""
    vertices = [(_z(x), _z(y)) for x, y in vertices]
    xs = [v[0] for v in vertices]
    ys = [v[1] for v in vertices]
    points = []
    n = len(vertices)
    for y in range(math.floor(min(ys)), math.ceil(max(ys)) + 1):
        for x in range(math.floor(min(xs)), math.ceil(max(xs)) + 1):
            if _inside(x, y, vertices, n) or _on_edge(x, y, vertices, n):
                points.append((x, y))
    return Mask(points)


def _inside(x, y, v, n):
    inside = False
    j = n - 1
    for i in range(n):
        xi, yi = v[i]
        xj, yj = v[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


def _on_edge(x, y, v, n):
    for i in range(n):
        x0, y0 = v[i]
        x1, y1 = v[(i + 1) % n]
        if _segment_distance(x, y, x0, y0, x1, y1) < 0.5:
            return True
    return False


def _segment_distance(px, py, x0, y0, x1, y1):
    dx, dy = x1 - x0, y1 - y0
    length = dx * dx + dy * dy
    t = 0 if length == 0 else max(0, min(1, ((px - x0) * dx + (py - y0) * dy) / length))
    return math.hypot(px - (x0 + t * dx), py - (y0 + t * dy))


def stroke(points, width=1.0):
    """A path through `points`, `width` pixels thick."""
    points = [(_z(x), _z(y)) for x, y in points]
    r = width * ZOOM / 2
    out = set()
    for (x0, y0), (x1, y1) in zip(points, points[1:]):
        for y in range(math.floor(min(y0, y1) - r) - 1, math.ceil(max(y0, y1) + r) + 2):
            for x in range(math.floor(min(x0, x1) - r) - 1, math.ceil(max(x0, x1) + r) + 2):
                if _segment_distance(x, y, x0, y0, x1, y1) <= max(r, 0.5):
                    out.add((x, y))
    return Mask(out)


def taper(points, start, end):
    """A path that narrows from `start` pixels wide to `end`, like a tail."""
    out = Mask()
    total = len(points) - 1
    for i, ((x0, y0), (x1, y1)) in enumerate(zip(points, points[1:])):
        w = start + (end - start) * (i + 0.5) / total
        out |= stroke([(x0, y0), (x1, y1)], w)
    return out


def curve(p0, p1, p2, steps=12):
    """Points along a quadratic Bezier, for stroke and taper."""
    out = []
    for i in range(steps + 1):
        t = i / steps
        a = (1 - t) ** 2
        b = 2 * (1 - t) * t
        c = t * t
        out.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))
    return out


def hue_ramp(dark, light, steps, shift=0.0, saturate=0.0):
    """A ramp from `dark` to `light` in `steps`, its hue bent by `shift`.

    Interpolates in HSV. `shift` (in turns, e.g. 0.04) pushes the darks one
    way round the wheel and the lights the other; `saturate` lifts the
    middle tones, which flat interpolation leaves greyish.
    """
    def hsv(h):
        h = h.lstrip("#")
        return colorsys.rgb_to_hsv(*(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)))

    (h0, s0, v0), (h1, s1, v1) = hsv(dark), hsv(light)
    if abs(h1 - h0) > 0.5:
        h1 += -1 if h1 > h0 else 1
    out = []
    for i in range(steps):
        t = i / (steps - 1)
        h = (h0 + (h1 - h0) * t + shift * (0.5 - t)) % 1
        s = min(1, max(0, s0 + (s1 - s0) * t + saturate * math.sin(math.pi * t)))
        v = v0 + (v1 - v0) * t
        out.append("#%02x%02x%02x" % tuple(round(c * 255) for c in colorsys.hsv_to_rgb(h, s, v)))
    return out


def mix(a, b, t=0.5):
    """The colour `t` of the way from `a` to `b`."""
    a, b = a.lstrip("#"), b.lstrip("#")
    ca = [int(a[i:i + 2], 16) for i in (0, 2, 4)]
    cb = [int(b[i:i + 2], 16) for i in (0, 2, 4)]
    return "#%02x%02x%02x" % tuple(round(x + (y - x) * t) for x, y in zip(ca, cb))


# A 4x4 ordered-dither matrix, in sixteenths, centred on zero.
_BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def bayer(x, y):
    return (_BAYER[y % 4][x % 4] + 0.5) / 16 - 0.5


class Canvas:
    def __init__(self, width, height, native=False):
        # A canvas is made at the zoomed size unless asked for in pixels.
        if not native and ZOOM != 1:
            width, height = round(width * ZOOM), round(height * ZOOM)
        self.width = width
        self.height = height
        self.pixels = {}
        # Bursts this frame throws when shown: (particles, x, y).
        self.emits = []

    def copy(self):
        c = Canvas(self.width, self.height, native=True)
        c.pixels = dict(self.pixels)
        c.emits = list(self.emits)
        return c

    def emit(self, name, x, y):
        """Throws a burst of `name` from (x, y) when this frame is shown."""
        self.emits.append((name, round(_z(x)), round(_z(y))))
        return self

    def inside(self, x, y):
        return 0 <= x < self.width and 0 <= y < self.height

    def put(self, x, y, color):
        if ZOOM != 1:
            for px in _block(x):
                for py in _block(y):
                    self.native(px, py, color)
            return
        self.native(x, y, color)

    def native(self, x, y, color):
        """One pixel at the canvas's own resolution, whatever the zoom."""
        if self.inside(x, y):
            if color is None:
                self.pixels.pop((x, y), None)
            else:
                self.pixels[(x, y)] = color

    def get(self, x, y):
        return self.pixels.get((x, y))

    def fill(self, mask, color):
        for x, y in mask:
            self.native(x, y, color)

    def erase(self, mask):
        self.fill(mask, None)

    def dots(self, color, *points):
        for x, y in points:
            self.put(x, y, color)

    def paint(self, mask, ramp, *, outline=True, roundness=None, bulge=1.0,
              light=None, merge=None, lit_outline=False, steps=None, rim=None,
              dither=0.0, texture=None):
        """Fills a shape shaded from `light` in the steps of `ramp`.

        `ramp` runs dark to light; with `outline`, its first colour edges
        the shape and the rest shade it. `roundness` is how many pixels in
        from the edge the shape stops curving (default: all the way, a
        dome). `merge` is a mask whose pixels do not count as outside, so
        a neck drawn into a head is not outlined where they join. `rim`
        replaces the outline on the side away from the light: a neon edge
        is how a dark shape stays visible on a dark background. `dither`
        (0-1, ~0.5 is plenty) checkers the border between shades;
        `texture(x, y)` returns an offset to the light, -0.3 to 0.3 or so.
        """
        points = {p for p in mask if self.inside(*p)}
        if not points:
            return
        # Read at call time, so a script drawing a creature that will be
        # mirrored can light it from the other side first.
        light = light or LIGHT
        lit_x = -1 if light[0] < 0 else 1
        shades = ramp[1:] if outline else ramp
        edge_colour = ramp[0]
        if FLAT:
            texture, dither = None, 0.0
            if len(shades) > 4:
                n = len(shades)
                shades = [shades[round((n - 1) * f)] for f in (0.2, 0.45, 0.72, 1.0)]
                steps = None
            if outline:
                # A dark shade of the part's own colour, not a shared ink:
                # parts stay separate, and the bold ring `write` adds is
                # what holds the silhouette.
                edge_colour = mix(ramp[0], shades[0], 0.15)
        merged = points | (merge.points if merge else set())

        border = {
            (x + dx, y + dy) for x, y in points for dx, dy in N8
            if (x + dx, y + dy) not in points
        }
        distance = {}
        for x, y in points:
            distance[(x, y)] = min(math.hypot(x - bx, y - by) for bx, by in border)
        top = roundness * ZOOM if roundness else max(distance.values())
        height = {}
        for p, d in distance.items():
            t = min(d, top) / top
            height[p] = top * math.sqrt(max(0.0, 1 - (1 - t) ** 2)) * bulge

        def h(x, y):
            return height.get((x, y), 0.0)

        thresholds = steps or _thresholds(len(shades))
        for x, y in points:
            gx = (h(x + 1, y) - h(x - 1, y)) / 2
            gy = (h(x, y + 1) - h(x, y - 1)) / 2
            nx, ny, nz = -gx, -gy, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            lit = (nx * light[0] + ny * light[1] + nz * light[2]) / length
            if texture:
                lit += texture(x, y)
            if dither:
                # Spread across the gap between thresholds, so the checker
                # only appears where two shades meet.
                gap = 1.0 / (len(shades) + 1)
                lit += bayer(x, y) * gap * dither * 2
            shade = sum(1 for t in thresholds if lit > t)
            self.native(x, y, shades[min(shade, len(shades) - 1)])

        if outline:
            for x, y in points:
                outward = [(dx, dy) for dx, dy in N4 if (x + dx, y + dy) not in merged]
                if not outward:
                    continue
                # A side facing the light can take the shadow colour rather
                # than the outline, which keeps a lit edge from looking cut out.
                if lit_outline and all(d in ((lit_x, 0), (0, -1)) for d in outward):
                    self.native(x, y, shades[0] if FLAT else ramp[1])
                elif rim and any(d in ((-lit_x, 0), (0, 1)) for d in outward):
                    self.native(x, y, rim)
                else:
                    self.native(x, y, edge_colour)

    def outline_outside(self, color, only_empty=True):
        """Rings everything drawn so far with `color`, outside it."""
        drawn = set(self.pixels)
        for x, y in list(drawn):
            for dx, dy in N4:
                p = (x + dx, y + dy)
                if p not in drawn and self.inside(*p):
                    self.pixels[p] = color

    def shifted(self, dx, dy):
        """Moved by (dx, dy) pixels, at the canvas's own resolution."""
        c = Canvas(self.width, self.height, native=True)
        for (x, y), color in self.pixels.items():
            c.native(x + dx, y + dy, color)
        c.emits = [(n, x + dx, y + dy) for n, x, y in self.emits]
        return c

    def mirrored(self):
        c = Canvas(self.width, self.height, native=True)
        for (x, y), color in self.pixels.items():
            c.native(self.width - 1 - x, y, color)
        c.emits = [(n, self.width - 1 - x, y) for n, x, y in self.emits]
        return c

    def crop(self, x, y, width, height):
        """The `width` by `height` region at (x, y), as its own canvas."""
        c = Canvas(width, height, native=True)
        for (px, py), color in self.pixels.items():
            if x <= px < x + width and y <= py < y + height:
                c.pixels[(px - x, py - y)] = color
        return c

    def flipped(self):
        """Upside down."""
        c = Canvas(self.width, self.height, native=True)
        for (x, y), color in self.pixels.items():
            c.native(x, self.height - 1 - y, color)
        return c

    def rotated(self):
        """A quarter turn clockwise: a horizontal rule made vertical."""
        c = Canvas(self.height, self.width, native=True)
        for (x, y), color in self.pixels.items():
            c.native(self.height - 1 - y, x, color)
        return c

    def over(self, other):
        """This canvas drawn on top of `other`."""
        c = other.copy()
        c.pixels.update(self.pixels)
        c.emits = other.emits + self.emits
        return c

    def aa(self, strength=0.5):
        """Softens the staircase of an outline.

        Where an outline steps diagonally, the clear pixel tucked into the
        step takes a colour between the outline and nothing -- here, a mix
        toward the fill it touches -- which is how a hand-drawn sprite
        rounds a curve without blurring it. Only inside corners of two
        drawn neighbours qualify, so straight edges stay hard.
        """
        add = {}
        for x in range(self.width):
            for y in range(self.height):
                if (x, y) in self.pixels:
                    continue
                for dx, dy in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
                    a, b = self.pixels.get((x + dx, y)), self.pixels.get((x, y + dy))
                    diagonal = self.pixels.get((x + dx, y + dy))
                    if a and b and diagonal and a == b:
                        # An outline pixel on each side: the step's elbow.
                        add[(x, y)] = mix(a, diagonal, 1 - strength)
                        break
        self.pixels.update(add)
        return self


def tile(build, length, across, horizontal=True):
    """A tile that repeats seamlessly along a rule.

    `build(canvas)` draws a strip three tiles long -- its pattern must
    repeat every `length` pixels -- and the middle tile is kept. Shading
    reads a shape's outline, so a strip drawn one tile long would shade its
    own cut ends as edges and every join would show.
    """
    if horizontal:
        strip = Canvas(length * 3, across)
        build(strip)
        return strip.crop(length, 0, length, across)
    strip = Canvas(across, length * 3)
    build(strip)
    return strip.crop(0, length, across, length)


# Ornaments.
#
# A rule is drawn in (along, across) coordinates and mapped to a canvas,
# so one description serves both directions -- and is painted in place, so
# each is lit correctly.

class Axis:
    def __init__(self, horizontal):
        self.horizontal = horizontal

    def xy(self, u, v):
        return (u, v) if self.horizontal else (v, u)

    def poly(self, *points):
        return poly(*(self.xy(u, v) for u, v in points))

    def ellipse(self, u, v, ru, rv):
        return ellipse(u, v, ru, rv) if self.horizontal else ellipse(v, u, rv, ru)

    def rect(self, u, v, lu, lv):
        return rect(u, v, lu, lv) if self.horizontal else rect(v, u, lv, lu)

    def stroke(self, points, width=1.0):
        return stroke([self.xy(u, v) for u, v in points], width)

    def put(self, c, u, v, color):
        c.put(*self.xy(u, v), color)

    def canvas(self, length, across):
        return Canvas(length, across) if self.horizontal else Canvas(across, length)


def rule_parts(axis_parts):
    """Both directions of a rule, from a function of an `Axis` to its parts."""
    out = []
    for horizontal in (True, False):
        axis = Axis(horizontal)
        name = "horizontal" if horizontal else "vertical"
        for suffix, part in axis_parts(axis):
            out.append((name + suffix, part))
    return out


def sheet(path, comment, parts, recolor=None):
    """Writes an ornament: each part its own one-frame animation, its own size."""
    write(path, comment, [(name, 1, [part]) for name, part in parts], recolor=recolor)



def _thresholds(count):
    # Most of a form sits in its middle tones; the lightest step is kept
    # for the few pixels that face the light squarely.
    return {
        1: [],
        2: [0.55],
        3: [0.42, 0.80],
        4: [0.30, 0.62, 0.90],
        5: [0.25, 0.50, 0.75, 0.94],
        6: [0.20, 0.42, 0.62, 0.80, 0.95],
        7: [0.16, 0.34, 0.52, 0.68, 0.83, 0.96],
    }[count]


# Every printable character but `.` (clear), `#` (a row starting with it
# would read as a comment) and space.
_KEYS = ("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
         "!$%&*+-/:;<=>?@^_~|()[]{},'`\"")


def lit_by(tint, *, edges=None, keep=()):
    """A recolouring, for `write`, that shows a sheet under another light.

    Each channel is scaled by `tint`, except for what makes its own light
    (`keep`: a flame, an eye) and what must stop being dark (`edges`, old
    colour to new: an outline meant for a pale page is lost on a dark one).
    """
    edges = edges or {}
    kept = set(keep)

    def recolor(color):
        if color in kept:
            return color
        if color in edges:
            return edges[color]
        channels = [int(color[i:i + 2], 16) for i in (1, 3, 5)]
        return "#%02x%02x%02x" % tuple(round(c * t) for c, t in zip(channels, tint))

    return recolor


SPEECH_TOPICS = ("idle", "working", "waiting", "done", "failed", "any")


def bolded(frame, colour):
    """`frame` with a solid outline round the creature drawn on it.

    Only round the creature: the largest connected shape, and any other
    nearly as big. A ring round a letter, a puff of smoke or a tongue of
    fire turns it into a dark blob; those are effects, not the sprite.
    """
    drawn = set(frame.pixels)
    seen, parts = set(), []
    for start in drawn:
        if start in seen:
            continue
        part, stack = [], [start]
        seen.add(start)
        while stack:
            x, y = stack.pop()
            part.append((x, y))
            for dx, dy in N4:
                q = (x + dx, y + dy)
                if q in drawn and q not in seen:
                    seen.add(q)
                    stack.append(q)
        parts.append(part)
    if not parts:
        return frame.copy()
    biggest = max(len(part) for part in parts)
    body = {p for part in parts if len(part) >= biggest * 0.25 for p in part}
    out = frame.copy()
    for x, y in body:
        for dx, dy in N4:
            q = (x + dx, y + dy)
            if q not in drawn and out.inside(*q):
                out.pixels[q] = colour
    return out


def write(path, comment, animations, particles=None, says=None, recolor=None, bold=None):
    """Writes `animations` -- (name, fps, [Canvas]) -- as a `.sprite` file.

    `particles` maps a name to its properties, as the `.sprite` format
    spells them, with `color` a list of hex colours rather than keys:
    `{"ember": {"color": ["#fff", ...], "count": 3, "life": (0.4, 0.8)}}`.
    Each animation is the size of its first frame's canvas.

    `says` maps a mood -- or `any` -- to the lines the sprite says when it
    is clicked, each naming facts in braces: `{command}`, `{dir}`.

    `recolor` maps each colour to the one the file says, which leaves the
    frames alone: a sheet drawn for another light cannot drift from its
    original, because it is the same drawing with another palette.
    """
    particles = particles or {}
    says = says or {}
    if bold:
        # Every frame wrapped in a solid ring of `bold`: the second line of
        # a thick outline, the first being each part's own dark edge.
        animations = [(name, fps, [bolded(f, bold) for f in frames]) for name, fps, frames in animations]
    stray = set(says) - set(SPEECH_TOPICS)
    if stray:
        raise ValueError(f"{path}: unknown speech topics {sorted(stray)}")
    colors = []
    for _, _, frames in animations:
        for frame in frames:
            for y in range(frame.height):
                for x in range(frame.width):
                    color = frame.get(x, y)
                    if color and color not in colors:
                        colors.append(color)
    for spec in particles.values():
        for color in spec["color"]:
            if color not in colors:
                colors.append(color)
    if len(colors) > len(_KEYS):
        raise ValueError(f"{path}: {len(colors)} colours, more than the {len(_KEYS)} keys")
    keys = dict(zip(colors, _KEYS))

    lines = []
    script = os.path.relpath(os.path.abspath(_caller()), _root())
    for line in comment.strip().splitlines():
        lines.append(f"# {line}".rstrip())
    lines.append(f"#")
    lines.append(f"# Generated by {script}; change that and rerun it, not this.")
    lines.append("colors")
    for color in colors:
        lines.append(f"  {keys[color]} {recolor(color) if recolor else color}")
    for name, spec in particles.items():
        lines.append("")
        lines.append(f"particles {name}")
        for prop, value in spec.items():
            if prop == "color":
                lines.append("  color " + " ".join(keys[c] for c in value))
            elif value is True:
                lines.append(f"  {prop}")
            elif isinstance(value, (tuple, list)):
                lines.append(f"  {prop} " + " ".join(f"{v:g}" for v in value))
            else:
                lines.append(f"  {prop} {value:g}" if not isinstance(value, str) else f"  {prop} {value}")
    for topic, spoken in says.items():
        lines.append("")
        lines.append(f"says {topic}")
        for line in spoken:
            lines.append(f"  {line}")
    used = {n for _, _, frames in animations for f in frames for n, _, _ in f.emits}
    missing = used - set(particles)
    if missing:
        raise ValueError(f"{path}: frames emit undefined particles {sorted(missing)}")
    for name, fps, frames in animations:
        width, height = frames[0].width, frames[0].height
        lines.append("")
        lines.append(f"animation {name} {fps:g}")
        for i, frame in enumerate(frames):
            if i:
                lines.append("")
            for emitter, x, y in frame.emits:
                lines.append(f"  emit {emitter} {x} {y}")
            for y in range(height):
                row = "".join(keys.get(frame.get(x, y), ".") for x in range(width))
                lines.append("  " + row)
    lines.append("")

    target = os.path.join(_root(), path)
    with open(target, "w") as f:
        f.write("\n".join(lines))
    first = animations[0][2][0]
    print(f"wrote {path}: {first.width}x{first.height}, {len(colors)} colours, "
          + ", ".join(f"{name} {len(frames)}" for name, _, frames in animations)
          + (f", particles {', '.join(particles)}" if particles else "")
          + (f", {sum(map(len, says.values()))} lines" if says else ""))


def _root():
    return os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def _caller():
    """The script that asked, past any helpers in this module."""
    import inspect
    for frame in inspect.stack():
        if os.path.abspath(frame.filename) != os.path.abspath(__file__):
            return frame.filename
    return __file__
