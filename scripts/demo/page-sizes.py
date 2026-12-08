#!/usr/bin/env python3
"""Checks the size the website's pages give each screenshot just taken.

    page-sizes.py <shots-dir> <site-dir>

An <img> carries its width and height so the page keeps its place while
the image loads; a stale pair stretches the new shot until it arrives.
For every <name>.png in shots-dir, each `<img src="images/<name>.…">` in
site-dir/*.html must say the PNG's own size. Exit 1 lists the ones that
do not.
"""

import pathlib
import re
import struct
import sys

shots, site = map(pathlib.Path, sys.argv[1:3])
sizes = {}
for png in shots.glob("*.png"):
    # The IHDR chunk is first, so the size sits at a fixed offset.
    sizes[png.stem] = struct.unpack(">II", png.read_bytes()[16:24])

wrong = 0
for page in sorted(site.glob("*.html")):
    for tag in re.findall(r"<img\b[^>]*>", page.read_text()):
        src = re.search(r'src="images/([^".]+)\.[a-z]+"', tag)
        if not src or src.group(1) not in sizes:
            continue
        name = src.group(1)
        said = tuple(int(re.search(rf'\b{a}="(\d+)"', tag).group(1)) if re.search(rf'\b{a}="(\d+)"', tag) else 0
                     for a in ("width", "height"))
        if said != sizes[name]:
            wrong += 1
            print(f"{page.name}: images/{name} says {said[0]}x{said[1]}, the shot is {sizes[name][0]}x{sizes[name][1]}")

for name, (w, h) in sorted(sizes.items()):
    print(f"{name}: {w}x{h}")
sys.exit(1 if wrong else 0)
