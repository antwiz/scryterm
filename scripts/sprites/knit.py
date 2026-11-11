"""The cozy theme's ornaments: a blanket's edge, reduced to its stitches.

- knit-frame: the window's edge, a band of oatmeal with a running stitch
  in rose thread down its middle and a small heart at each corner;
- knit-cord: the dividers, a running stitch in sage;
- paw: between tabs, a running stitch;
- stitch: the bar's seam, a running stitch in latte thread.

These were a band of shaded stockinette with buttons and patches; the
blanket keeps its colours and its stitching and loses the rest
(`trim.py`).
"""

from cozy import HEART, LATTE
from pixel import lit_by, sheet
from trim import frame, rule

OAT = "#ead9c0"
OAT_DEEP = "#d8bf9e"
SAGE = "#8aa878"
ROSE = HEART[2]


def running(colour, depth, on=2, length=4):
    """A running stitch: `on` pixels of thread in every `length`, at `depth`."""
    return lambda d, a: colour if d == depth and a % length < on else None


def heart(c, n):
    # A heart over the turn, in the band's five pixels.
    for x, y in ((1, 0), (3, 0), (0, 1), (1, 1), (2, 1), (3, 1), (4, 1),
                 (0, 2), (1, 2), (2, 2), (3, 2), (4, 2), (1, 3), (2, 3), (3, 3), (2, 4)):
        c.put(x, y, ROSE)


band = [OAT_DEEP, OAT, OAT, OAT, OAT_DEEP]
frame_parts = frame(band, corner=heart, pattern=running(ROSE, 2))
cord_parts = rule([None, OAT, None], pattern=running(SAGE, 1))
paw_parts = rule([None], pattern=running(LATTE[2], 0))
seam_parts = rule([OAT_DEEP, None], pattern=running(LATTE[2], 1))

sheet("themes/ornaments/knit-frame.sprite", """
A blanket's edge: oatmeal with a running stitch in rose thread and a small
heart at each corner.
""", frame_parts)
sheet("themes/ornaments/knit-cord.sprite", """
A running stitch in sage, for the dividers.
""", cord_parts)
sheet("themes/ornaments/paw.sprite", """
A running stitch, between tabs.
""", paw_parts)
sheet("themes/ornaments/stitch.sprite", """
A running stitch in latte thread, along the tab bar's seam.
""", seam_parts)

# The same blanket in a dim room; the hearts stay warm.
DIM = lit_by((0.50, 0.46, 0.44), keep=[ROSE])
sheet("themes/ornaments/knit-frame-night.sprite", """
The blanket's edge, in a dim room.
""", frame_parts, recolor=DIM)
sheet("themes/ornaments/knit-cord-night.sprite", """
The running stitch, in a dim room.
""", cord_parts, recolor=DIM)
sheet("themes/ornaments/paw-night.sprite", """
The running stitch between tabs, in a dim room.
""", paw_parts, recolor=DIM)
sheet("themes/ornaments/stitch-night.sprite", """
The running stitch along the seam, in a dim room.
""", seam_parts, recolor=DIM)
