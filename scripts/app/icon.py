"""Draws the app's icon: a prompt seen through a violet lens.

The app is for seeing what is going on without reading it all, so the icon
is a lens held over a terminal. No letter in it: the name may change and
the mark should not have to.

Pixel art like everything else here, drawn with the kit the cast is drawn
with. The art is forty pixels across, each enlarged twenty times and centred
in the 1024-pixel canvas with the margin macOS expects round an icon, so it
stays pixel art at full size and still reads once it is shrunk for the Dock.

    python3 scripts/app/icon.py AppIcon.png

`scripts/bundle-app.sh` runs it for the app. The website's
`site/public/icon.png` (256 pixels) and `site/public/favicon.png` (64) are
its output shrunk with `sips -z`; rewrite them after changing the drawing.

Only the standard library: a PNG is a header and some deflated rows.
"""

import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sprites"))

from pixel import Canvas, Mask, ellipse, rect  # noqa: E402

GRID = 40
ENLARGE = 20
SIZE = 1024

# The palette is the default theme's (themes/scry.css), as the website's
# is, so the icon, the page and the app at first launch are one family.
# The tile, and the light along its top edge: the page and its line.
NIGHT = ("#2a2836", "#16151d")
# Violet light spilling from the rim onto the tile.
HALO = "#211d31"
# The rim, dark to lit, in the accent, plus its glint.
RIM = ("#3f2f8a", "#7560d6", "#a690ff", "#cec2ff")
GLINT = "#f4f0ff"
# The glass, and the sheen across its top left.
GLASS = "#0f0e16"
SHEEN = "#1f1b33"
PROMPT = ("#7560d6", "#cec2ff")
CURSOR = ("#8e8b9c", "#e4e2ec")

CX = CY = 19.5


def tile():
    """A squircle filling the grid: a superellipse, as macOS's icons are."""
    r = GRID / 2
    return Mask(
        (x, y) for x in range(GRID) for y in range(GRID)
        if abs((x + 0.5 - r) / r) ** 5 + abs((y + 0.5 - r) / r) ** 5 <= 1.0
    )


def ring(r_out, r_in):
    return ellipse(CX, CY, r_out, r_out) - ellipse(CX, CY, r_in, r_in)


def lit(points, threshold):
    """The pixels of a shape facing the light, which comes from the top left."""
    return Mask((x, y) for x, y in points if (x - CX) + (y - CY) < -threshold)


def chevron(c, x, y, size, color):
    """A `>` two pixels thick, its point `size` pixels right of `x`."""
    for i in range(size + 1):
        for t in range(2):
            c.native(x + i + t, y + i, color)
            c.native(x + i + t, y + 2 * size - i, color)


def draw():
    c = Canvas(GRID, GRID)

    square = tile()
    c.fill(square, NIGHT[1])
    # A lip of light along the tile's top edge, as on a lit card.
    c.fill((square - square.shifted(0, 1)) & rect(0, 0, GRID, 3), NIGHT[0])

    c.fill(ellipse(CX, CY, 15.5, 15.5), HALO)

    # The rim: lit from the top left, edged a pixel thick inside and out.
    disc = ellipse(CX, CY, 13, 13)
    hole = ellipse(CX, CY, 9.5, 9.5)
    rim = disc - hole
    edge = Mask(p for p in rim if any(
        (p[0] + dx, p[1] + dy) not in rim for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))))
    body = rim - edge
    c.fill(edge, RIM[0])
    c.fill(body, RIM[2])
    c.fill(Mask(p for p in body if (p[0] - CX) + (p[1] - CY) > 8), RIM[1])
    c.fill(lit(body, 6), RIM[3])
    c.fill(Mask({(10, 10), (11, 10), (10, 11)}), GLINT)

    glass = hole
    c.fill(glass, GLASS)
    # A crescent of sheen across the glass's top left.
    c.fill(glass - ellipse(CX + 1.5, CY + 1.5, 9.5, 9.5), SHEEN)

    # The prompt, its shadow a pixel down, and a cursor waiting for you.
    chevron(c, 13, 16, 4, PROMPT[0])
    chevron(c, 13, 15, 4, PROMPT[1])
    c.fill(rect(21, 21, 6, 3), CURSOR[0])
    c.fill(rect(21, 20, 6, 3), CURSOR[1])
    return c


def png(pixels, size=SIZE, enlarge=ENLARGE):
    """A square RGBA PNG of `pixels`, a dict of (x, y) to "#rrggbb"."""
    margin = (size - GRID * enlarge) // 2
    rows = bytearray()
    clear = b"\0\0\0\0"
    for y in range(size):
        rows.append(0)
        ay = (y - margin) // enlarge if margin <= y < size - margin else None
        for x in range(size):
            ax = (x - margin) // enlarge if margin <= x < size - margin else None
            color = pixels.get((ax, ay)) if ax is not None and ay is not None else None
            rows += bytes.fromhex(color[1:]) + b"\xff" if color else clear

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 9))
            + chunk(b"IEND", b""))


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as f:
        f.write(png(draw().pixels))
