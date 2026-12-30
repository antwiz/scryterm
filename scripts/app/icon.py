"""Draws the app's icon: a crystal ball with a prompt in it, standing in mist.

To scry is to look into one. The prompt says what kind of app it is, and the
mist is the website's. No letter in it: the name may change and the mark
should not have to.

Pixel art like everything else here. The art is forty pixels across, each
enlarged twenty times and centred in the 1024-pixel canvas with the margin
macOS expects round an icon, so it stays pixel art at full size and still
reads once it is shrunk for the Dock. Its shading is an ordered dither: a tone
between two colours is a pattern of both, which shrinks to the tone itself.

There is a night and a day, the same drawing in two palettes, as a theme is:

    python3 scripts/app/icon.py AppIcon.png
    python3 scripts/app/icon.py --day AppIconDay.png

`--nightly` turns the violets to teal, so a nightly installed beside the
released app is told apart from it in the Dock.

`scripts/bundle-app.sh` runs it for both. The app's own icon is the night's,
as the window's default is, and `DockIcon` shows the day's while the window
is on a day page. `scripts/site-icons.sh` writes the website's from here.
`site/public/orb.js` is this drawing again, moving; change them together, and
`scripts/site-icons.sh --check` says whether they still agree.

Only the standard library: a PNG is a header and some deflated rows.
"""

import colorsys
import math
import struct
import sys
import zlib

GRID = 40
ENLARGE = 20
SIZE = 1024

# Each list runs from its darkest tone to its lightest. The violets are the
# default theme's (themes/scry.css), as the website's are, so the icon, the
# page and the app at first launch are one family.
NIGHT = {
    "sky": ["#16151d", "#2b2446", "#4a3a96", "#7560d6"],
    "ball": ["#3f2f8a", "#7560d6", "#a690ff", "#cec2ff", "#f4f0ff"],
    "rim": "#3f2f8a",
    "mist": ["#3f2f8a", "#7560d6", "#a690ff", "#cec2ff", "#f4f0ff"],
    "neck": ["#4a4756", "#8e8b9c", "#cfcbdc"],
    "foot": ["#33303f", "#6a6678", "#9a96a8"],
    "prompt": "#16151d",
    "glint": "#ffffff",
}
# By day the light is behind the ball, not in it: a pale sky, white mist, and
# a deeper glass so the ball still stands out.
DAY = {
    "sky": ["#e8e1fc", "#d3c8f8", "#b9a8f6", "#9d86f2"],
    "ball": ["#3f2f8a", "#6a55d2", "#917cf4", "#bbaaff", "#f0ebff"],
    "rim": "#3f2f8a",
    "mist": ["#a898ee", "#c6b9f7", "#ded6fc", "#f4f0ff", "#ffffff"],
    "neck": ["#5a5668", "#8e8b9c", "#cfcbdc"],
    "foot": ["#4a4756", "#7b778a", "#aaa6b8"],
    "prompt": "#16151d",
    "glint": "#ffffff",
    # A line round the tile, or it is lost on a white window.
    "edge": "#a08cf0",
}

# How far round the colour wheel a nightly's icon is turned, violet to teal.
NIGHTLY = -90 / 360

# Where the ball is and how big, in the tile's own units: 0 to 1 each way.
CX, CY, R = 0.5, 0.425, 0.31
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def threshold(x, y):
    return (BAYER[y % 4][x % 4] + 0.5) / 16


def lattice(x, y, seed):
    """A number from 0 to 1 that is always the same for the same point."""
    n = (x * 374761393 + y * 668265263 + seed * 982451653) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535


def noise(x, y, seed):
    a, b = math.floor(x), math.floor(y)
    f, g = x - a, y - b
    f, g = f * f * (3 - 2 * f), g * g * (3 - 2 * g)
    return ((lattice(a, b, seed) * (1 - f) + lattice(a + 1, b, seed) * f) * (1 - g)
            + (lattice(a, b + 1, seed) * (1 - f) + lattice(a + 1, b + 1, seed) * f) * g)


def cloud(x, y, seed):
    return 0.55 * noise(x, y, seed) + 0.3 * noise(2 * x, 2 * y, seed + 1) + 0.15 * noise(4 * x, 4 * y, seed + 2)


def step(a, b, v):
    """0 before `a`, 1 past `b`, eased between; `a` may be the larger."""
    t = min(1, max(0, (v - a) / (b - a)))
    return t * t * (3 - 2 * t)


def dither(tones, v, x, y):
    p = min(1, max(0, v)) * (len(tones) - 1)
    i = min(int(p), len(tones) - 2)
    return tones[i + 1] if p - i > threshold(x, y) else tones[i]


def wisps(u, v, seed):
    """Smoke drawn out sideways, with gaps: 0 between the strands, 1 on a crest."""
    a = cloud(u * 2.4 + seed, v * 3.2, seed)
    b = cloud(u * 3.1, v * 3.6 + seed, seed + 5)
    return step(0.34, 0.66, cloud(u * 2.6 + 2.2 * a, v * 7.5 + 2.6 * b, seed + 9))


def pixel(x, y, tones):
    """The colour of one art pixel, or None outside the tile."""
    u, v = (x + 0.5) / GRID, (y + 0.5) / GRID
    # A superellipse, as macOS's icons are.
    if abs(2 * u - 1) ** 5 + abs(2 * v - 1) ** 5 > 1:
        return None
    away = math.hypot(u - CX, v - CY)
    side = step(0.12, 0.5, abs(u - 0.5))

    # The sky: the ball's light, and mist behind it that keeps off its edge.
    haze = cloud(u * 3 + 1.6 * cloud(u * 2.2, v * 4, 12), v * 7.5, 3)
    halo = 0.42 * step(0.26, 0, away - R) * (0.55 + 0.9 * haze)
    behind = (0.75 * step(0.49 - 0.12 * side, 0.9, v) * (0.12 + 0.95 * wisps(u, v, 23))
              * (0.35 + 0.65 * step(0, 0.09, away - R)))
    color = dither(tones["sky"], halo + behind, x, y)

    gx, gy = u * 40, v * 40
    if 28.2 <= gy < 31 and abs(gx - 20) < 6.5:
        color = dither(tones["neck"], 0.75 - (gx - 14) / 14 - (gy - 28) * 0.05, x, y)
    elif 31 <= gy < 33.5 and abs(gx - 20) < 9.5:
        color = dither(tones["foot"], 0.8 - (gx - 10) / 19, x, y)

    if away < R:
        nx, ny = (u - CX) / R, (v - CY) / R
        lit = -0.52 * nx - 0.6 * ny + 0.6 * math.sqrt(max(0, 1 - nx * nx - ny * ny))
        swirl = cloud(u * 5 + 2.4 * cloud(u * 4, v * 5, 7), v * 9, 9)
        color = dither(tones["ball"], 0.29 + 0.36 * lit + 0.75 * (swirl - 0.5) * step(-0.1, 0.7, ny), x, y)
        if away > R - 1.05 / GRID:
            color = tones["rim"]

    # Mist in front: strands over the stand, climbing at the sides, clear of
    # the prompt and thinner over the ball.
    top = 0.69 - 0.16 * side
    deep = step(top, top + 0.27, v)
    strand = wisps(u, v, 43)
    cover = deep * (0.26 + 0.9 * strand) * step(1.0, 1.5, math.hypot((u - 0.5) / 0.2, (v - 0.45) / 0.13))
    if away < R:
        cover *= 0.75
    if cover > 0.1 and min(1, cover * 1.05) > threshold(x + 1, y + 2):
        color = dither(tones["mist"], 0.06 + deep * (0.16 + 0.62 * strand), x + 2, y + 1)
    return color


def turned(tones, by):
    """The same tones, their lightness kept, `by` of the way round the wheel."""
    def turn(color):
        red, green, blue = (int(color[i:i + 2], 16) / 255 for i in (1, 3, 5))
        hue, light, strength = colorsys.rgb_to_hls(red, green, blue)
        return "#" + "".join(f"{round(c * 255):02x}" for c in colorsys.hls_to_rgb((hue + by) % 1, light, strength))
    return {name: turn(tone) if isinstance(tone, str) else [turn(t) for t in tone] for name, tone in tones.items()}


def draw(tones=NIGHT):
    """The icon, as a dict of (x, y) to "#rrggbb"."""
    art = {}
    for y in range(GRID):
        for x in range(GRID):
            color = pixel(x, y, tones)
            if color:
                art[x, y] = color
    if "edge" in tones:
        for x, y in [p for p in art if not {(p[0] - 1, p[1]), (p[0] + 1, p[1]), (p[0], p[1] - 1), (p[0], p[1] + 1)} <= art.keys()]:
            art[x, y] = tones["edge"]

    def block(left, top, width, height, color):
        for y in range(top, top + height):
            for x in range(left, left + width):
                art[x, y] = color

    # The prompt is flat, so it stays crisp at every size, and so is the glint.
    for i in range(5):
        block(13 + i, 13 + i, 3, 1, tones["prompt"])
        block(13 + i, 21 - i, 3, 1, tones["prompt"])
    block(21, 19, 6, 3, tones["prompt"])
    block(12, 8, 3, 1, tones["glint"])
    block(11, 9, 2, 2, tones["glint"])
    return art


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
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    out = [a for a in sys.argv[1:] if a not in flags][0]
    tones = DAY if "--day" in flags else NIGHT
    if "--nightly" in flags:
        tones = turned(tones, NIGHTLY)
    with open(out, "wb") as f:
        f.write(png(draw(tones)))
