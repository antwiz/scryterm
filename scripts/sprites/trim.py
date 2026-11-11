"""Minimal chrome: frames and rules made of a few flat stripes.

A theme's frame used to be a whole ornament -- a tooled leather band with
clasps, a knitted blanket with buttons, a riveted bezel -- and at eleven
points thick it was the loudest thing in the window. These are the same
materials reduced to lines: a few stripes of colour by depth from the
outer edge, with at most a small mark where they turn a corner. Flat, so
there is no light to get wrong; thin, so the room goes to the panes.

- `frame(stripes, corner=...)` makes the four edges and four corners of a
  window frame. `stripes` lists colours from the outer edge in (None for
  clear); `corner(canvas, size)` may draw a mark over the top-left corner,
  which is turned to fit each of the others.
- `rule(stripes, pattern=..., center=...)` makes both directions of a rule:
  a divider, a seam, a separator. `pattern(depth, along)` may replace a
  stripe's colour along its length -- a running stitch, a dotted trace.

Every part is still a `.sprite` sheet, read by the app and previewed by
`ttysprite` like the old ones.
"""

from pixel import Axis, Canvas, rule_parts

TILE = 4


def _edge(stripes, side, pattern=None):
    n = len(stripes)
    horizontal = side in ("top", "bottom")
    c = Canvas(TILE, n) if horizontal else Canvas(n, TILE)
    for along in range(TILE):
        for depth, colour in enumerate(stripes):
            if pattern:
                colour = pattern(depth, along) or colour
            if colour is None:
                continue
            x, y = {
                "top": (along, depth), "bottom": (along, n - 1 - depth),
                "left": (depth, along), "right": (n - 1 - depth, along),
            }[side]
            c.put(x, y, colour)
    return c


def _corner(stripes, fx, fy, mark=None):
    """The stripes turning a corner: each pixel takes the stripe of its
    depth from the nearer outer edge. `fx`, `fy` are 0 for left or top."""
    n = len(stripes)
    c = Canvas(n, n)
    for x in range(n):
        for y in range(n):
            dx = x if fx == 0 else n - 1 - x
            dy = y if fy == 0 else n - 1 - y
            colour = stripes[min(dx, dy)]
            if colour is not None:
                c.put(x, y, colour)
    if mark:
        # Drawn once for the top left and turned for the rest. These marks
        # are flat, with no light to come from the wrong side.
        drawn = Canvas(n, n)
        mark(drawn, n)
        for (x, y), colour in drawn.pixels.items():
            c.put(n - 1 - x if fx else x, n - 1 - y if fy else y, colour)
    return c


def frame(stripes, corner=None, pattern=None):
    """A window frame's parts: four edges, four corners."""
    parts = [(side, _edge(stripes, side, pattern)) for side in ("top", "bottom", "left", "right")]
    for name, fx, fy in (("top-left", 0, 0), ("top-right", 1, 0), ("bottom-left", 0, 1), ("bottom-right", 1, 1)):
        parts.append((name, _corner(stripes, fx, fy, corner)))
    return parts


def rule(stripes, pattern=None, center=None, length=TILE):
    """Both directions of a rule, `stripes` across it.

    `center(canvas, axis)` may draw a centrepiece on a canvas as long as the
    rule is thick; it should stay inside the stripes, or the rule grows.
    """
    def parts(axis):
        n = len(stripes)
        tile = axis.canvas(length, n)
        for along in range(length):
            for depth, colour in enumerate(stripes):
                if pattern:
                    colour = pattern(depth, along) or colour
                if colour is not None:
                    axis.put(tile, along, depth, colour)
        out = [("", tile)]
        if center:
            piece = axis.canvas(n, n)
            center(piece, axis)
            out.append(("-center", piece))
        return out
    return rule_parts(parts)


def diamond(colour, size, inner=None):
    """A centrepiece: a small diamond filling a square `size` across."""
    def draw(c, axis):
        mid = (size - 1) / 2
        for u in range(size):
            for v in range(size):
                d = abs(u - mid) + abs(v - mid)
                if d <= mid:
                    axis.put(c, u, v, inner if inner and d <= mid - 1 else colour)
    return draw
