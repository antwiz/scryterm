#!/usr/bin/env python3
"""Draws the website's pixel icons into its pages.

    tools/icons.py

Every `<svg class="px" data-px="NAME" data-scale="N">…</svg>` in public/*.html is
redrawn from the drawing named NAME below, at N CSS pixels per art pixel:
one path per colour, crisp edges, coloured by the page's own variables so
an icon follows the palette. Edit a drawing here and rerun; a hand edit to
the SVG in a page is lost on the next run.
"""

import pathlib
import re

C = {"a": "var(--accent)", "A": "var(--accent-2)", "g": "var(--good)", "w": "var(--warn)", "b": "var(--bad)",
     "t": "var(--text)", "d": "var(--dim)", "l": "var(--line-2)", "k": "var(--page)", "s": "var(--sunk)"}
ART = {
"ball": """
....dddd....
..ddaaaadd..
.daaAAaaaad.
.daAttAaaad.
daaAtAaaaaad
daaaAaaaaaad
daaaaaaaaAad
daaaaaaaAAad
.daaaaaAAad.
.ddaaaaaadd.
..lddddddl..
.llllllllll.
lllllllllll.
""",
"lens": """
...dddd.....
..daaaad....
.daAtaaad...
.daAaaaad...
.daaaaaad...
.daaaaaad...
..daaaad....
...ddddtt...
.......ttt..
........ttt.
.........tt.
""",
"cards": """
..dddddddd..
..daaaaaad..
dddddddddd..
dwwwwwwwwd..
dwddddddwd..
dwwwwwwwwd..
dddddddddd..
dgggggggggd.
dgddddddgd..
dgggggggggd.
dddddddddd..
""",
"dot": """
.aa.
aaaa
aaaa
.aa.
""",
"ring_g": """
..gggg..
.g....g.
g......g
g......g
g......g
g......g
.g....g.
..gggg..
""",
"ring_b": """
..bbbb..
.b....b.
b......b
b......b
b......b
b......b
.b....b.
..bbbb..
""",
"wait": """
..ww..
.wwww.
wwwwww
wwwwww
.wwww.
..ww..
""",
"activity": """
.dd.
dddd
dddd
.dd.
""",
"spin": """
...a....
.d...A..
........
d......a
........
.d...d..
...d....
""",
"bar": """
aaaaaaaaaaaaaaaaaaadddddddddddd
""",
}


def svg(name, scale, classes=""):
    rows = ART[name].strip("\n").split("\n")
    width = max(len(row) for row in rows)
    paths = {}
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch in C:
                paths.setdefault(ch, []).append(f"M{x} {y}h1v1h-1z")
    body = "".join(f'<path fill="{C[c]}" d="{"".join(p)}"/>' for c, p in paths.items())
    return (f'<svg class="px{classes}" data-px="{name}" data-scale="{scale}" viewBox="0 0 {width} {len(rows)}" '
            f'width="{width * scale}" height="{len(rows) * scale}" shape-rendering="crispEdges" '
            f'aria-hidden="true">{body}</svg>')


# Extra classes after `px` are kept: they place the icon, the drawing is ours.
PATTERN = re.compile(r'<svg class="px((?: [\w-]+)*)" data-px="([a-z_]+)" data-scale="(\d+)"[^>]*>.*?</svg>', re.S)

if __name__ == "__main__":
    site = pathlib.Path(__file__).resolve().parent.parent / "public"
    for page in sorted(site.glob("*.html")):
        text = page.read_text()
        drawn = PATTERN.sub(lambda m: svg(m.group(2), int(m.group(3)), m.group(1)), text)
        if drawn != text:
            page.write_text(drawn)
            print(f"drew {page.name}")
