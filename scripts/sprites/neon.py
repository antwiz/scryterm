"""The cyberpunk theme's ornaments: a neon tube, reduced to its light.

- neon-frame: the window's edge, a magenta tube with its glow on either
  side, and an ice-blue tick where it turns each corner;
- neon-tube: the dividers, the same tube;
- neon-tick: between tabs, an ice-blue hairline with a node;
- neon-trace: the bar's seam, a dotted violet trace.

These were a riveted bezel with hazard stripes, readouts and sockets; the
tube was the part that said cyberpunk, so it is what stays (`trim.py`).
On a dark page the edge is light rather than a dark line, which would
vanish.
"""

from pixel import mix, sheet
from trim import diamond, frame, rule

VOID = "#0a0812"
NEON = "#ff2e88"
NEON_HI = "#ff8ac0"
GLOW = mix(VOID, NEON, 0.3)
ICE = "#7df9ff"
ICE_DIM = "#1e8a96"
ULTRA = "#6a3aa8"


def tick(c, n):
    # An ice-blue bracket over the turn: two pixels along each edge.
    for x, y in ((1, 1), (2, 1), (1, 2)):
        c.put(x, y, ICE)


sheet("themes/ornaments/neon-frame.sprite", """
The sublevel's window frame: a magenta tube with its glow either side and
an ice-blue tick at each corner.
""", frame([GLOW, NEON, NEON_HI, GLOW], corner=tick))
sheet("themes/ornaments/neon-tube.sprite", """
A magenta neon tube, for the dividers.
""", rule([GLOW, NEON, GLOW]))
sheet("themes/ornaments/neon-tick.sprite", """
An ice-blue hairline with a node, between tabs.
""", rule([None, ICE_DIM, None], center=diamond(ICE, 3)))
sheet("themes/ornaments/neon-trace.sprite", """
A dotted violet trace along the tab bar's seam.
""", rule([None, "#1a1028", None], pattern=lambda d, a: ULTRA if d == 1 and a % 3 < 2 else None, length=3))
