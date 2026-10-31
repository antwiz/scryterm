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

The output is an ordinary `.sprite` file, still readable and editable, but
regenerate it from the script rather than editing it: the script is the
source.

Coordinates are pixel centres: pixel (x, y) is the point (x, y), so a
shape centred on 7.5 is symmetric across a 16-pixel-wide canvas.
"""

import math
import os

_n = math.sqrt(0.45**2 + 0.65**2 + 0.62**2)
LIGHT = (-0.45 / _n, -0.65 / _n, 0.62 / _n)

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
    points = []
    for y in range(math.floor(cy - ry), math.ceil(cy + ry) + 1):
        for x in range(math.floor(cx - rx), math.ceil(cx + rx) + 1):
            if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                points.append((x, y))
    return Mask(points)


def rect(x, y, w, h):
    return Mask((x + i, y + j) for i in range(w) for j in range(h))


def poly(*vertices):
    """Pixels whose centre lies inside the polygon, edges included."""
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
    r = width / 2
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


class Canvas:
    def __init__(self, width, height):
        self.width = width
        self.height = height
        self.pixels = {}

    def copy(self):
        c = Canvas(self.width, self.height)
        c.pixels = dict(self.pixels)
        return c

    def inside(self, x, y):
        return 0 <= x < self.width and 0 <= y < self.height

    def put(self, x, y, color):
        if self.inside(x, y):
            if color is None:
                self.pixels.pop((x, y), None)
            else:
                self.pixels[(x, y)] = color

    def get(self, x, y):
        return self.pixels.get((x, y))

    def fill(self, mask, color):
        for x, y in mask:
            self.put(x, y, color)

    def erase(self, mask):
        self.fill(mask, None)

    def dots(self, color, *points):
        for x, y in points:
            self.put(x, y, color)

    def paint(self, mask, ramp, *, outline=True, roundness=None, bulge=1.0,
              light=LIGHT, merge=None, lit_outline=False, steps=None, rim=None):
        """Fills a shape shaded from `light` in the steps of `ramp`.

        `ramp` runs dark to light; with `outline`, its first colour edges
        the shape and the rest shade it. `roundness` is how many pixels in
        from the edge the shape stops curving (default: all the way, a
        dome). `merge` is a mask whose pixels do not count as outside, so
        a neck drawn into a head is not outlined where they join. `rim`
        replaces the outline on the side away from the light: a neon edge
        is how a dark shape stays visible on a dark background.
        """
        points = {p for p in mask if self.inside(*p)}
        if not points:
            return
        shades = ramp[1:] if outline else ramp
        merged = points | (merge.points if merge else set())

        border = {
            (x + dx, y + dy) for x, y in points for dx, dy in N8
            if (x + dx, y + dy) not in points
        }
        distance = {}
        for x, y in points:
            distance[(x, y)] = min(math.hypot(x - bx, y - by) for bx, by in border)
        top = roundness or max(distance.values())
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
            shade = sum(1 for t in thresholds if lit > t)
            self.put(x, y, shades[min(shade, len(shades) - 1)])

        if outline:
            for x, y in points:
                outward = [(dx, dy) for dx, dy in N4 if (x + dx, y + dy) not in merged]
                if not outward:
                    continue
                # A side facing the light can take the shadow colour rather
                # than the outline, which keeps a lit edge from looking cut out.
                if lit_outline and all(d in ((-1, 0), (0, -1)) for d in outward):
                    self.put(x, y, ramp[1])
                elif rim and any(d in ((1, 0), (0, 1)) for d in outward):
                    self.put(x, y, rim)
                else:
                    self.put(x, y, ramp[0])

    def outline_outside(self, color, only_empty=True):
        """Rings everything drawn so far with `color`, outside it."""
        drawn = set(self.pixels)
        for x, y in list(drawn):
            for dx, dy in N4:
                p = (x + dx, y + dy)
                if p not in drawn and self.inside(*p):
                    self.pixels[p] = color

    def shifted(self, dx, dy):
        c = Canvas(self.width, self.height)
        for (x, y), color in self.pixels.items():
            c.put(x + dx, y + dy, color)
        return c

    def mirrored(self):
        c = Canvas(self.width, self.height)
        for (x, y), color in self.pixels.items():
            c.put(self.width - 1 - x, y, color)
        return c

    def over(self, other):
        """This canvas drawn on top of `other`."""
        c = other.copy()
        c.pixels.update(self.pixels)
        return c


def _thresholds(count):
    # Most of a form sits in its middle tones; the lightest step is kept
    # for the few pixels that face the light squarely.
    return {
        1: [],
        2: [0.55],
        3: [0.42, 0.80],
        4: [0.30, 0.62, 0.90],
        5: [0.25, 0.50, 0.75, 0.94],
    }[count]


_KEYS = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"


def write(path, comment, animations):
    """Writes `animations` -- (name, fps, [Canvas]) -- as a `.sprite` file."""
    width = max(c.width for _, _, frames in animations for c in frames)
    height = max(c.height for _, _, frames in animations for c in frames)
    colors = []
    for _, _, frames in animations:
        for frame in frames:
            for y in range(height):
                for x in range(width):
                    color = frame.get(x, y)
                    if color and color not in colors:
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
        lines.append(f"  {keys[color]} {color}")
    for name, fps, frames in animations:
        lines.append("")
        lines.append(f"animation {name} {fps:g}")
        for i, frame in enumerate(frames):
            if i:
                lines.append("")
            for y in range(height):
                row = "".join(keys.get(frame.get(x, y), ".") for x in range(width))
                lines.append("  " + row)
    lines.append("")

    target = os.path.join(_root(), path)
    with open(target, "w") as f:
        f.write("\n".join(lines))
    print(f"wrote {path}: {width}x{height}, {len(colors)} colours, "
          + ", ".join(f"{name} {len(frames)}" for name, _, frames in animations))


def _root():
    return os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def _caller():
    import inspect
    return inspect.stack()[2].filename
