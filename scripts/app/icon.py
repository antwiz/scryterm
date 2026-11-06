"""Draws the app's icon: a hachiware kitten hanging over a terminal's edge.

Pixel art like everything else here, drawn with the kit the cast is drawn
with. The art is forty pixels across, each enlarged twenty times and centred
in the 1024-pixel canvas with the margin macOS expects round an icon, so it
stays pixel art at full size and still reads once it is shrunk for the Dock.

    python3 scripts/app/icon.py AppIcon.png

Only the standard library: a PNG is a header and some deflated rows.
"""

import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sprites"))

from cozy import GREY_FUR, INK, PINK, WHITE_FUR, neko_head  # noqa: E402
from pixel import Canvas, ellipse, poly, rect  # noqa: E402

GRID = 40
ENLARGE = 20
SIZE = 1024

OUTLINE = "#2a1c18"
PAGE = "#33251f"
PAGE_LIT = "#46342c"
PROMPT = "#f0a4ae"
CURSOR = "#f1e4cf"


def rounded(x, y, w, h, r):
    """A rectangle with its corners cut to radius `r`."""
    body = rect(x + r, y, w - 2 * r, h) | rect(x, y + r, w, h - 2 * r)
    for cx in (x + r, x + w - r - 1):
        for cy in (y + r, y + h - r - 1):
            body |= ellipse(cx, cy, r, r)
    return body


def draw():
    c = Canvas(GRID, GRID)

    window = rounded(1, 14, 38, 25, 5)
    c.fill(window, OUTLINE)
    inner = rounded(2, 15, 36, 23, 4)
    c.fill(inner, PAGE)
    # The light on the page falls from the top left, as it does on the cast.
    c.fill(inner & rect(0, 15, GRID, 2), PAGE_LIT)

    # The prompt, and a cursor waiting for you.
    c.fill(poly((7, 21), (15, 26.5), (7, 32), (7, 29), (11, 26.5), (7, 24)), PROMPT)
    c.fill(rect(19, 28, 9, 4), CURSOR)

    # The kitten, head over the edge of the window and paws hooked on it.
    x, y = 20, 9
    rx, ry = 9.0, 6.6
    # The cap stops above the eyes, as the window's kitten does: beads on
    # grey disappear.
    cap = ellipse(x, y - ry, rx + 1, ry * 0.62) - poly((x, y - ry * 0.9), (x - 3, y + ry), (x + 3, y + ry))
    neko_head(c, x, y, WHITE_FUR, rx=rx, ry=ry, ear_coats=(GREY_FUR, GREY_FUR), patches=[(cap, GREY_FUR)],
              eyes="wide", whiskers=False)
    for px in (x - 8, x + 8):
        c.fill(rounded(px - 2, 13, 5, 4, 1), INK)
        c.fill(rect(px - 1, 14, 3, 2), WHITE_FUR[2])
        c.native(px, 15, PINK[1])
    return c


def png(pixels):
    """A 1024-square RGBA PNG of `pixels`, a dict of (x, y) to "#rrggbb"."""
    margin = (SIZE - GRID * ENLARGE) // 2
    rows = bytearray()
    clear = b"\0\0\0\0"
    for y in range(SIZE):
        rows.append(0)
        ay = (y - margin) // ENLARGE if margin <= y < SIZE - margin else None
        for x in range(SIZE):
            ax = (x - margin) // ENLARGE if margin <= x < SIZE - margin else None
            color = pixels.get((ax, ay)) if ax is not None and ay is not None else None
            rows += bytes.fromhex(color[1:]) + b"\xff" if color else clear

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(rows), 9))
            + chunk(b"IEND", b""))


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as f:
        f.write(png(draw().pixels))
