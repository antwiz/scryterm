"""The fantasy theme's ornaments: a book's binding, reduced to its lines.

- gilt-frame: the window's edge, a narrow band of dark leather with a gold
  fillet run inside it, and a gold stud where it turns each corner;
- gilt-rod: the dividers between pages, a gold rule between dark lines;
- fleuron: between the ledger's entries, a gold hairline with a small
  lozenge at its centre;
- gilt-cord: the ledger's seam, a gold rule.

These were a tooled band eleven points thick with clasps and bosses; the
binding is the same leather and gold with only the lines left (`trim.py`).
"""

from pixel import sheet
from trim import diamond, frame, rule

INK = "#1e120a"
LEATHER = "#3b2416"
GOLD = "#c0913a"
GOLD_HI = "#e3b862"
GOLD_DIM = "#8a6424"


def stud(c, n):
    # Two pixels of bright gold at the turn, sitting on the fillet.
    c.put(1, 1, GOLD_HI)
    c.put(2, 1, GOLD)
    c.put(1, 2, GOLD)


sheet("themes/ornaments/gilt-frame.sprite", """
The scriptorium's window frame: a narrow band of dark leather with a gold
fillet inside it and a gold stud at each corner.
""", frame([INK, GOLD, LEATHER, LEATHER, INK], corner=stud))
sheet("themes/ornaments/gilt-rod.sprite", """
A gold rule between dark lines, for the binding between pages.
""", rule([INK, GOLD, INK]))
sheet("themes/ornaments/fleuron.sprite", """
A gold hairline with a small lozenge at its centre, between the ledger's
entries.
""", rule([None, GOLD_DIM, None], center=diamond(GOLD, 3)))
sheet("themes/ornaments/gilt-cord.sprite", """
A gold rule along the ledger's seam.
""", rule([INK, GOLD, INK]))
