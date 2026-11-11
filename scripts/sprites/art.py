"""Hand-drawn pixel maps, for sprites too small to build from shapes.

Below about thirty pixels a creature reads by single pixels -- the white
in an eye, the gap between a wing and a spine -- and shapes rasterized
from ellipses put those pixels wherever the arithmetic lands. So these
sprites are drawn the way a pixel artist draws: as maps, one character a
pixel, and animated by swapping parts (eyes, wings, legs, a mouth) rather
than redrawing the creature.

A map is a list of equal-length strings. `.` leaves a pixel alone, `_`
clears it, and any other character is a key in the palette given with it.
`stamp` lays a map onto a `pixel.Canvas` at an offset, so a part can be
drawn once and placed where each frame needs it.
"""

from pixel import Canvas


def stamp(canvas, rows, palette, x=0, y=0):
    """Lays `rows` onto `canvas` with its top-left at (x, y)."""
    for dy, row in enumerate(rows):
        for dx, key in enumerate(row):
            if key == ".":
                continue
            canvas.native(x + dx, y + dy, None if key == "_" else palette[key])
    return canvas


def frame(width, height, *layers):
    """A canvas with each (rows, palette, x, y) layer stamped in order."""
    c = Canvas(width, height, native=True)
    for rows, palette, x, y in layers:
        stamp(c, rows, palette, x, y)
    return c


def check(name, rows):
    """Fails loudly on a ragged map: a short row shifts every pixel after it."""
    widths = {len(r) for r in rows}
    if len(widths) != 1:
        raise ValueError(f"{name}: rows of widths {sorted(widths)}")
    return rows
