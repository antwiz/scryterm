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
     "t": "var(--text)", "d": "var(--dim)", "l": "var(--line-2)", "k": "var(--page)", "s": "var(--sunk)",
     # A glint is light by day as well, when the text is dark.
     "e": "#f5f3ff"}
ART = {
"ball": """
....dddd....
..ddaaaadd..
.daaAAaaaad.
.daAeeAaaad.
daaAeAaaaaad
daaaAaaaaaad
daaaaaaaaAad
daaaaaaaAAad
.daaaaaAAad.
.ddaaaaaadd.
..lddddddl..
.llllllllll.
llllllllllll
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
# A dev server: the Running section's tower, its lights lit green.
"tower": """
111111111111
122222222221
123333333321
123g34444421
123333333321
122222222221
123333333321
123G34444421
123333333321
122222222221
123333333321
123H34444421
123333333321
122222222221
111111111111
.11......11.
""",
# A container: a shipping box, in the engine's blues.
"crate": """
NNNNNNNNNNNNNNNN
NQQQQQQQQQQQQQQN
NPOPOPOPOPORRORN
NPOPOPOPOPORRORN
NPOPOPOPOPORRSRN
NPOPOPOPOPORRSRN
NPOPOPOPOPORRORN
NPOPOPOPOPORRORN
NOOOOOOOOOOOOOON
NNNNNNNNNNNNNNNN
.NN..........NN.
""",
# A scheduled job: the alarm clock, its hand counting to the next run.
"clock": """
...............
..66...6...66..
.666.55555.666.
...557787755...
..55777777755..
..57777777775..
.57777777aa775.
.5777777aa7775.
.587777aa77785.
.5777777777775.
.5777777777775.
..57777777775..
..55777777755..
...557787755...
.....55555.....
...55.....55...
""",
# One run: a small terminal, working.
"monitor": """
555555555555
544444444445
54a9aaaa9945
549999999945
54a9aaa99945
549999999945
54a9a9999945
544444444445
555555555555
.....55.....
...555555...
""",
# CI: a pipeline's jobs as square dots -- done, done, running, queued.
"pipeline": """
............hhhhhh......
.gggg..gggg.haaaah.qqqq.
.gggg..gggg.haaaah.q..q.
.gggg..gggg.haaaah.q..q.
.gggg..gggg.haaaah.qqqq.
............hhhhhh......
""",
# The dashboard's history: a commit, an agent's spark, a merge, on a lane.
"history": """
...........u...........
..xxx.....uau.....xxx..
.xzyyx...uaAau...xyyyx.
lxyyyxlluaAaaaullxykyxl
.xyyyx...uaaau...xyyyx.
..xxx.....uau.....xxx..
...........u...........
""",
"bar": """
aaaaaaaaaaaaaaaaaaadddddddddddd
""",
}

# The side panel's drawings are the app's own (Sources/TTYApp/PixelArt.swift,
# HistoryView.swift, CIView.swift), in its colours: ink at a strength over
# whatever is behind, the state colours, and the shipping box's own blues.
def ink(n): return f"color-mix(in srgb, var(--text) {n}%, transparent)"
C.update({
    "1": ink(18), "2": ink(34), "3": ink(50), "4": ink(12),
    "5": ink(32), "6": ink(50), "7": ink(8), "8": ink(40), "q": ink(22),
    "9": "color-mix(in srgb, var(--accent) 16%, transparent)",
    "h": "color-mix(in srgb, var(--accent) 35%, transparent)",
    "G": "color-mix(in srgb, var(--good) 60%, transparent)",
    "H": "color-mix(in srgb, var(--good) 35%, transparent)",
    "N": "#1e3a8a", "O": "#2563eb", "P": "#3b82f6", "Q": "#93c5fd", "R": "#1d4ed8", "S": "#bfdbfe",
    "x": "color-mix(in srgb, var(--text) 47%, var(--page))", "y": ink(85), "z": "var(--text)",
    "u": "color-mix(in srgb, var(--accent) 55%, var(--page))",
})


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
