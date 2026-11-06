"""What the cozy theme's cast shares: its palette, and the way it draws a cat.

The cast is drawn the way Japanese illustrators draw cats -- the kawaii
style of a San-X sticker, a Neko Atsume visitor, a maneki-neko on a shop
counter -- rather than as shaded creatures:

- flat colour: a base and one shadow tone, kept to the rim, never a
  rendered form, and no dithering;
- a head wider than it is tall, as big as the body;
- small bead eyes set low and far apart, an ω mouth, round blush marks
  and a few whisker strokes;
- coats from the classic Japanese cats -- mike-neko (calico) and
  hachiware (a cap of colour parted down the brow) -- and a red collar
  with a gold bell.

Faces are drawn in native pixels round a zoomed anchor: a one-pixel eye
zoomed by 1.4 becomes a lopsided block, and a closed eye a scowl.
"""

import pixel
from pixel import ellipse, hue_ramp, lit_by, poly

INK = "#5a3a2e"
CREAM = "#f6ecdc"


def flat(dark, base):
    """An outline, a shadow and a base: all a kawaii drawing needs."""
    return [INK, dark, base]


# Coats. White is warm, so it never reads as the paper showing through.
WHITE_FUR = flat("#e8d8c8", "#fffaf2")
CALICO_ORANGE = flat("#e0904a", "#f4b070")
CALICO_BROWN = flat("#5e4232", "#7a5846")
GREY_FUR = flat("#8a8494", "#a8a2b4")
PINK = ["#d87888", "#f4a8b4", "#ffd0d8"]
BLUSH = "#f6a0a8"
EYE = "#3a2620"
COLLAR = ["#a82e2e", "#e05a4e"]
BELL = ["#b07818", "#f2c445", "#fff2b0"]

# For the things around the cats: the mug, its coffee and steam, the yarn.
WHITE = [INK] + hue_ramp("#c9bfb4", "#fffaf2", 4, shift=0.02)
GLAZE = flat("#ead8d0", "#fffaf4")
COFFEE = ["#2e1a10", "#4a2c1a", "#6e4428", "#9a6a44"]
CREMA = ["#b8875a", "#d8b088", "#f0d8b8"]
STEAM = ["#b9a998", "#d2c4b4"]
# A latte-glazed saucer: white china vanishes on a cream page.
LATTE = [INK] + hue_ramp("#8a6448", "#ecd6b8", 4, shift=0.02)
YARN = flat("#d86a94", "#f4a0c0")
YARN_LINE = "#b84e78"
HEART = ["#d04a5e", "#f07a8a", "#ffc0c8"]
SAKURA = ["#e88aa4", "#fbc0d0", "#fff0f4"]
GOLD = ["#c08a2a", "#f2c45e", "#fff0b8"]
RAIN = ["#5a6a8a", "#8aa0c4"]
CLOUD = ["#6a6474", "#9a94a4", "#c4bfcc"]


# The cast with the lamp turned low. White fur would otherwise be the loudest
# thing in a dark room, and the cocoa outline would sink into the page; what
# shines goes on shining.
LAMPLIT = lit_by((0.80, 0.70, 0.62), edges={INK: "#9a7a68"},
                 keep=HEART + SAKURA + GOLD + BELL + COLLAR + PINK + [BLUSH])


def paint_flat(c, mask, ramp, merge=None):
    """Flat fill: the shadow only on the rim away from the light."""
    c.paint(mask, ramp, roundness=1.4, merge=merge)


def patch(c, mask, body, ramp):
    """A patch of another colour inside `body`, its outline left alone."""
    inside = body - body.edge()
    c.paint(mask & inside, ramp[1:], outline=False, roundness=1.4)


# Native pixel offsets from an anchor, for faces and marks.
EYES = {
    "open": [(0, 0), (0, 1)],
    "wide": [(0, 0), (1, 0), (0, 1), (1, 1)],
    "closed": [(-1, 0), (0, 1), (1, 0)],
    "happy": [(-1, 1), (0, 0), (1, 1)],
    "half": [(-1, 0), (0, 0), (1, 0)],
    "sad": [(-1, 0), (0, 0), (1, 1)],
}
# `>` and `<`: screwed shut.
SQUEEZE = ([(-1, -1), (0, 0), (-1, 1)], [(1, -1), (0, 0), (1, 1)])
MOUTHS = {
    # ω, the cat mouth of every Japanese drawing.
    None: [(-2, 1), (-1, 2), (0, 1), (1, 2), (2, 1)],
    "smile": [(-2, 1), (-1, 2), (0, 1), (1, 2), (2, 1)],
    "meow": [(-1, 1), (1, 1), (-1, 2), (1, 2), (0, 3)],
    "open": [(-1, 1), (0, 1), (1, 1), (-1, 2), (1, 2), (0, 3)],
    "frown": [(-1, 2), (0, 1), (1, 2)],
}


def anchor(x, y):
    """The native pixel a design coordinate lands on."""
    return round(pixel._z(x)), round(pixel._z(y))


def glyph(c, x, y, color, offsets):
    """Native pixels at `offsets` from the native pixel (x, y)."""
    for dx, dy in offsets:
        c.native(x + dx, y + dy, color)


def face(c, x, y, rx, ry, *, eyes="open", mouth=None, blush=True, whiskers=True, nose=True):
    """Eyes low and wide, an ω under a pink nose, blush, whiskers."""
    ex, ey = anchor(x, y + ry * 0.12)
    gap = max(3, round(pixel._z(x + rx * 0.52) - pixel._z(x)))
    left_eye, right_eye = ex - gap, ex + gap
    if eyes == "squeeze":
        glyph(c, left_eye, ey, EYE, SQUEEZE[0])
        glyph(c, right_eye, ey, EYE, SQUEEZE[1])
    else:
        for px in (left_eye, right_eye):
            glyph(c, px, ey, EYE, EYES[eyes])
            if eyes == "wide":
                c.native(px, ey, "#ffffff")
    ny = ey + 1
    if nose:
        c.native(ex, ny, PINK[0])
    glyph(c, ex, ny, INK, MOUTHS[mouth])
    if mouth in ("meow", "open"):
        c.native(ex, ny + 2, PINK[0])
    if blush:
        glyph(c, left_eye - 1, ey + 2, BLUSH, [(0, 0), (1, 0)])
        glyph(c, right_eye, ey + 2, BLUSH, [(0, 0), (1, 0)])
    if whiskers:
        left, right = anchor(x - rx, y)[0], anchor(x + rx, y)[0]
        for dy, slant in ((0, -1), (2, 0)):
            glyph(c, left, ny + dy, INK, [(-1, slant), (-2, slant)])
            glyph(c, right, ny + dy, INK, [(1, slant), (2, slant)])


def neko_head(c, x, y, coat, *, rx=6.4, ry=5.0, ears="up", ear_coats=None, patches=(), **expression):
    """A kawaii cat's head centred at (x, y): wider than tall, flat colour.

    `ear_coats` colours each ear (a calico's ears rarely match);
    `patches` are (mask, coat) pairs laid inside the head;
    `expression` goes to `face`.
    """
    left_coat, right_coat = ear_coats or (coat, coat)
    if ears == "up":
        left = poly((x - rx + 0.4, y - ry * 0.3), (x - rx + 1.2, y - ry - 2.4), (x - rx * 0.25, y - ry + 0.6))
        right = poly((x + rx - 0.4, y - ry * 0.3), (x + rx - 1.2, y - ry - 2.4), (x + rx * 0.25, y - ry + 0.6))
    else:
        left = poly((x - rx - 1.8, y - ry * 0.2), (x - rx - 0.4, y - ry + 0.2), (x - rx * 0.35, y - ry + 1))
        right = poly((x + rx + 1.8, y - ry * 0.2), (x + rx + 0.4, y - ry + 0.2), (x + rx * 0.35, y - ry + 1))
    paint_flat(c, left, left_coat)
    paint_flat(c, right, right_coat)
    if ears == "up":
        for ex in (x - rx + 1.6, x + rx - 1.6):
            glyph(c, *anchor(ex, y - ry - 0.2), PINK[1], [(0, 0), (0, 1)])
    head = ellipse(x, y, rx, ry)
    paint_flat(c, head, coat)
    for mask, patch_coat in patches:
        patch(c, mask, head, patch_coat)
    face(c, x, y, rx, ry, **expression)
    return head


def collar(c, x, y, half_width, bell=True):
    """A red collar across the neck at design height `y`, its bell at `x`."""
    ax, ay = anchor(x, y)
    w = round(half_width * pixel.ZOOM)
    for dx in range(-w, w + 1):
        c.native(ax + dx, ay, COLLAR[1])
        c.native(ax + dx, ay + 1, COLLAR[0])
    if bell:
        glyph(c, ax, ay + 1, BELL[1], [(-1, 0), (0, 0), (1, 0), (-1, 1), (0, 1), (1, 1)])
        c.native(ax - 1, ay + 1, BELL[2])
        c.native(ax, ay + 2, BELL[0])


def heart(c, x, y, ramp=HEART):
    """A five-wide pixel heart, its top-left corner at design (x, y)."""
    ax, ay = anchor(x, y)
    glyph(c, ax, ay, ramp[1], [(0, 0), (1, 0), (3, 0), (4, 0), (0, 1), (1, 1), (2, 1), (3, 1), (4, 1),
                               (1, 2), (2, 2), (3, 2), (2, 3)])
    c.native(ax + 1, ay, ramp[2])
    glyph(c, ax, ay, ramp[0], [(3, 2), (2, 3)])


def sakura(c, x, y):
    """A five-petalled cherry blossom, three across."""
    ax, ay = anchor(x, y)
    glyph(c, ax, ay, SAKURA[1], [(0, -1), (-1, 0), (1, 0), (-1, 1), (1, 1)])
    c.native(ax, ay, SAKURA[2])
    c.native(ax, ay + 1, SAKURA[0])


def zed(c, x, y, color=INK):
    """A small z, four wide, for sleep: any narrower and it reads as an I."""
    glyph(c, *anchor(x, y), color, [(0, 0), (1, 0), (2, 0), (3, 0), (2, 1), (1, 2), (0, 3), (1, 3), (2, 3), (3, 3)])


def sparkle(c, x, y, ramp=GOLD):
    ax, ay = anchor(x, y)
    glyph(c, ax, ay, ramp[1], [(0, -1), (-1, 0), (1, 0), (0, 1)])
    c.native(ax, ay, ramp[2])


def raincloud(c, x, y, drops=0):
    """A small grey cloud with rain under it: a sulk made visible."""
    paint_flat(c, ellipse(x, y, 3.2, 1.8) | ellipse(x - 2.5, y + 0.8, 2, 1.4) | ellipse(x + 2.6, y + 0.8, 2, 1.4),
               flat(CLOUD[1], CLOUD[2]))
    for i, dx in enumerate((-3, 0, 3)):
        dy = (drops + i) % 3
        ax, ay = anchor(x + dx, y + 3)
        c.native(ax, ay + dy, RAIN[1])
