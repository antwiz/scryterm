"""What the disk image's window looks like: Scry, an arrow, Applications.

    python3 scripts/app/dmg_window.py picture <scale> <out.png>
    python3 scripts/app/dmg_window.py layout <volume> <picture on it> <app>

`picture` draws the background, the arrow in the icon's violet and pixels.
`layout` writes the volume's .DS_Store, where Finder keeps how a folder's
window is arranged. The usual way to make one is to have Finder arrange the
window by script, which needs a permission, a logged-in screen and luck with
timing; the file itself is small, so it is written here.

Only the standard library, but for `osascript`, which makes the alias Finder
finds the picture by.
"""

import base64
import plistlib
import struct
import subprocess
import sys
import zlib

# In points. The window is as tall again as its title bar.
WIDTH, HEIGHT, TITLE = 640, 400, 28
ICON = 128
APP, APPLICATIONS = (164, 190), (476, 190)

# The default theme's day. Pale, because the names under the icons are Finder's
# and dark.
PAGE, ARROW, SHADE = "#fbfbfd", "#6a4fe0", "#cec2ff"
PIXEL = 8
ARROW_ART = [
    ".....#....",
    ".....##...",
    ".....###..",
    "#########.",
    "##########",
    "#########.",
    ".....###..",
    ".....##...",
    ".....#....",
]


def picture(scale):
    """Rows of colours, one for each of the picture's pixels."""
    side = PIXEL * scale
    left = (WIDTH * scale - len(ARROW_ART[0]) * side) // 2
    top = APP[1] * scale - len(ARROW_ART) * side // 2

    def art(x, y):
        return 0 <= y < len(ARROW_ART) and 0 <= x < len(ARROW_ART[0]) and ARROW_ART[y][x] == "#"

    def colour(px, py):
        x, y = (px - left) // side, (py - top) // side
        if art(x, y):
            return ARROW
        return SHADE if art(x - 1, y - 1) else PAGE

    return [[colour(x, y) for x in range(WIDTH * scale)] for y in range(HEIGHT * scale)]


def png(rows):
    """An opaque PNG of rows of "#rrggbb"."""

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    size = struct.pack(">IIBBBBB", len(rows[0]), len(rows), 8, 2, 0, 0, 0)
    data = b"".join(b"\0" + b"".join(bytes.fromhex(c[1:]) for c in row) for row in rows)
    return (
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", size) + chunk(b"IDAT", zlib.compress(data, 9)) + chunk(b"IEND", b"")
    )


def alias(path):
    """The alias record Finder looks a file up by."""
    script = """ObjC.import('Foundation')
        function run(argv) {
            const url = $.NSURL.fileURLWithPath(argv[0])
            const alias = $.NSAppleEventDescriptor.descriptorWithFileURL(url).coerceToDescriptorType(0x616c6973)
            return alias.data.base64EncodedStringWithOptions(0).js
        }"""
    made = subprocess.run(
        ["/usr/bin/osascript", "-l", "JavaScript", "-e", script, path], capture_output=True, text=True, check=True
    )
    record = base64.b64decode(made.stdout)
    if len(record) < 100:
        raise SystemExit(f"no alias could be made for {path}")
    return record


def blob(data):
    return b"blob" + struct.pack(">I", len(data)) + data


def record(name, code, value):
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + value


def place(point):
    return blob(struct.pack(">4I", *point, 0xFFFFFFFF, 0xFFFF0000))


def layout(background, app):
    """The records, in the order Finder keeps them: by name, then by code."""
    window = {
        "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False,
        "ShowPathbar": False,
        "ShowSidebar": False,
        "ShowStatusBar": False,
        "ShowTabView": False,
        "ShowToolbar": False,
        "SidebarWidth": 180,
        "WindowBounds": f"{{{{200, 120}}, {{{WIDTH}, {HEIGHT + TITLE}}}}}",
    }
    view = {
        "arrangeBy": "none",
        "backgroundColorBlue": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorRed": 1.0,
        "backgroundImageAlias": alias(background),
        "backgroundType": 2,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": float(ICON),
        "labelOnBottom": True,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
        "showIconPreview": False,
        "showItemInfo": False,
        "textSize": 13.0,
        "viewOptionsVersion": 1,
    }
    binary = plistlib.FMT_BINARY
    items = [
        (".", b"bwsp", blob(plistlib.dumps(window, fmt=binary))),
        (".", b"icvl", b"type" + b"icnv"),
        (".", b"icvp", blob(plistlib.dumps(view, fmt=binary))),
        (".", b"vSrn", b"long" + struct.pack(">I", 1)),
        ("Applications", b"Iloc", place(APPLICATIONS)),
        (app, b"Iloc", place(APP)),
    ]
    return [record(*item) for item in sorted(items, key=lambda item: (item[0].lower(), item[1]))]


def store(records):
    """A .DS_Store: a heap of power-of-two blocks holding a tree of records.

    Ours is always the same three blocks: the tree's header, the heap's own
    table and one leaf. Offsets count from the file's fifth byte, and a
    block's address has the power of two it is long in its low five bits.
    """
    header, table, leaf = (32, 5), (2048, 11), (4096, 12)
    addresses = [table, header, leaf]
    heap = struct.pack(">II", len(addresses), 0)
    heap += struct.pack(">256I", *[offset | power for offset, power in addresses], *[0] * (256 - len(addresses)))
    heap += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    for power in range(32):
        # What is left of two gigabytes, as one free block of each size.
        free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
        heap += struct.pack(f">I{len(free)}I", len(free), *free)

    tree = struct.pack(">5I", 2, 0, len(records), 1, 1 << leaf[1])
    node = struct.pack(">II", 0, len(records)) + b"".join(records)
    if len(node) > 1 << leaf[1]:
        raise SystemExit("the layout no longer fits in one leaf")

    out = bytearray(leaf[0] + (1 << leaf[1]))
    out[0:20] = struct.pack(">4sIII", b"Bud1", table[0], 1 << table[1], table[0]) + bytes(4)
    for (offset, _), data in ((header, tree), (table, heap), (leaf, node)):
        out[offset : offset + len(data)] = data
    return struct.pack(">I", 1) + bytes(out)


if __name__ == "__main__":
    if sys.argv[1] == "picture":
        rows = picture(int(sys.argv[2]))
        with open(sys.argv[3], "wb") as out:
            out.write(png(rows))
    else:
        volume, background, app = sys.argv[2:]
        with open(f"{volume}/.DS_Store", "wb") as out:
            out.write(store(layout(background, app)))
