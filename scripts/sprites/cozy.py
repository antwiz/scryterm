"""What the cozy theme's cast shares: its palette, and a cat's head.

Soft and warm on a cream page: outlines are a deep cocoa rather than black,
which keeps the art gentle without letting it wash out against the
background, and every ramp leans warm in the light.
"""

import pixel
from pixel import ellipse, hue_ramp, mix, poly

INK = "#4a3026"
CREAM = "#f6ecdc"

# A ginger tabby and a grey kitten with a white bib.
GINGER = [INK] + hue_ramp("#9a4e22", "#ffd9a0", 5, shift=0.03, saturate=0.05)
GINGER_STRIPE = "#b8622a"
GREY = [INK] + hue_ramp("#5e5868", "#e4e0ea", 5, shift=-0.02)
GREY_STRIPE = "#7a7484"
WHITE = [INK] + hue_ramp("#c9bfb4", "#fffaf2", 4, shift=0.02)
PINK = ["#c4687a", "#ec9aa6", "#fbc8cc"]
BLUSH = "#f4a6a8"
EYE = ["#2e2a24", "#6a8a4a", "#a8c878"]

# Glazed stoneware for the mug, coffee, and the steam over it.
GLAZE = [INK] + hue_ramp("#b85c6a", "#ffd8dc", 5, shift=-0.03, saturate=0.05)
COFFEE = ["#2e1a10", "#4a2c1a", "#6e4428", "#9a6a44"]
CREMA = ["#b8875a", "#d8b088", "#f0d8b8"]
STEAM = ["#b9a998", "#d2c4b4"]
# A latte-glazed saucer: white china vanishes on a cream page.
LATTE = [INK] + hue_ramp("#8a6448", "#ecd6b8", 4, shift=0.02)

# Yarn, hearts and sparkles.
YARN = ["#7a3a5a"] + hue_ramp("#a04c76", "#f6b8d4", 4, shift=0.02)
SAGE = ["#55704a", "#8aa878", "#c4dab0"]
HEART = ["#c44a5c", "#ec7a8a", "#fbb8c0"]
GOLD = ["#c08a2a", "#f2c45e", "#fff0b8"]
RAIN = ["#5a6a8a", "#8aa0c4"]
CLOUD = ["#6a6474", "#9a94a4", "#c4bfcc"]


def fur_stripes(stripe, every=4, slant=1):
    """A tabby's stripes as a texture: bands across the body, shading with it."""
    def texture(x, y):
        return -0.22 if (x + slant * y // 2) % every == 0 else 0.0
    return texture


def cat_head(c, x, y, ramp, *, eyes="open", mouth=None, ears="up", stripes=None,
             inner_ear=PINK[1], blush=True, r=4.6, ear=2.4):
    """A round cat's head centred at (x, y), facing the viewer.

    `eyes`: open, closed (a contented curve), wide, happy (^ ^), half, cross.
    `mouth`: None (a small w), "meow" (open), "frown".
    `ears`: up, flat (back against the head, grumpy).
    """
    if ears == "up":
        left = poly((x - r + 0.2, y - 1.5), (x - r + 0.8, y - r - ear), (x - 1.2, y - r + 0.8))
        right = poly((x + r - 0.2, y - 1.5), (x + r - 0.8, y - r - ear), (x + 1.2, y - r + 0.8))
    else:
        left = poly((x - r - 1.6, y - 0.6), (x - r - 0.6, y - r + 0.4), (x - 1.5, y - r + 1.2))
        right = poly((x + r + 1.6, y - 0.6), (x + r + 0.6, y - r + 0.4), (x + 1.5, y - r + 1.2))
    c.paint(left | right, ramp, roundness=1.5)
    if ears == "up":
        c.dots(inner_ear, (round(x - r + 1.3), round(y - r)), (round(x + r - 1.3), round(y - r)))
    # Shaded flatter than a body, so the face reads mid-tone all over, and a
    # pale muzzle behind the nose and mouth to hold them up.
    c.paint(ellipse(x, y, r, r * 0.86), ramp, texture=stripes, dither=0.4, roundness=r * 0.45)
    c.fill(ellipse(x, y + r * 0.38, r * 0.5, r * 0.3), ramp[-1])

    # Faces are drawn in native pixels round a zoomed anchor: a one-pixel
    # eye zoomed by 1.4 becomes a lopsided block, and a closed eye a scowl.
    gap = max(2, round(pixel._z(x + r * 0.48) - pixel._z(x)))
    ex, ey = anchor(x, y)
    lx, rx = ex - gap, ex + gap
    for px in (lx, rx):
        glyph(c, px, ey, EYE[0], EYES[eyes])
        if eyes == "open":
            c.native(px, ey - 1, EYE[2])
        elif eyes == "wide":
            c.native(px, ey - 1, "#ffffff")
        elif eyes == "half":
            c.native(px, ey - 1, ramp[2])
    ny = ey + 2
    c.native(ex, ny, PINK[0])
    glyph(c, ex, ny, INK, MOUTHS[mouth])
    if mouth == "meow":
        glyph(c, ex, ny, PINK[0], [(0, 1), (0, 2)])
    if blush:
        c.native(lx - 1, ny, BLUSH)
        c.native(rx + 1, ny, BLUSH)


# Native pixel offsets from an anchor, for faces and marks.
EYES = {
    "open": [(0, -1), (0, 0)],
    "wide": [(0, -1), (1, -1), (0, 0), (1, 0)],
    "closed": [(-1, -1), (0, 0), (1, -1)],
    "happy": [(-1, 0), (0, -1), (1, 0)],
    "half": [(-1, 0), (0, 0), (1, 0)],
    "cross": [(-1, -1), (1, -1), (0, 0), (-1, 1), (1, 1)],
    "sad": [(-1, -1), (0, 0), (1, 0)],
}
MOUTHS = {
    None: [(-1, 1), (1, 1)],
    "smile": [(-1, 1), (0, 2), (1, 1)],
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


def heart(c, x, y, ramp=HEART):
    """A five-wide pixel heart, its top-left corner at design (x, y)."""
    ax, ay = anchor(x, y)
    glyph(c, ax, ay, ramp[1], [(0, 0), (1, 0), (3, 0), (4, 0), (0, 1), (1, 1), (2, 1), (3, 1), (4, 1),
                               (1, 2), (2, 2), (3, 2), (2, 3)])
    c.native(ax + 1, ay, ramp[2])
    glyph(c, ax, ay, ramp[0], [(3, 2), (2, 3)])


def zed(c, x, y, color=INK):
    """A small z, four wide, for sleep: any narrower and it reads as an I."""
    glyph(c, *anchor(x, y), color, [(0, 0), (1, 0), (2, 0), (3, 0), (2, 1), (1, 2), (0, 3), (1, 3), (2, 3), (3, 3)])


def sparkle(c, x, y, ramp=GOLD):
    ax, ay = anchor(x, y)
    glyph(c, ax, ay, ramp[1], [(0, -1), (-1, 0), (1, 0), (0, 1)])
    c.native(ax, ay, ramp[2])


def raincloud(c, x, y, drops=0):
    """A small grey cloud with rain under it: a sulk made visible."""
    c.paint(ellipse(x, y, 3.2, 1.8) | ellipse(x - 2.5, y + 0.8, 2, 1.4) | ellipse(x + 2.6, y + 0.8, 2, 1.4),
            [mix(INK, CLOUD[0], 0.5)] + CLOUD, roundness=1.2)
    for i, dx in enumerate((-3, 0, 3)):
        dy = (drops + i) % 3
        ax, ay = anchor(x + dx, y + 3)
        c.native(ax, ay + dy, RAIN[1])
