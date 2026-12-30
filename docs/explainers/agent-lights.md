# How a tab shows its agent: light, creature and trail

**What:** three things say how an agent stands without a word. Its tab is
**lit** by its state, the agent is marked by a pixel **creature** of its
own, and a **trail** shows how its last twenty minutes went. Each is a
setting: `tab-light`, `agent-marks`, `tab-trail`.

**The idea.** With several agents running, the question is which one needs
you and which has nothing to do. A small mark answers it only for someone
already looking at it, so the whole tab answers.

| State | The light | The creature |
| --- | --- | --- |
| Working | part way across, its edge a moving wave | still |
| Waiting on you | the whole tab in the waiting colour, breathing | hops twice, every 2.4 s |
| Replied, not seen | the whole tab in green | still |
| Failed | the whole tab in red | still |
| At rest | short and faint, ending before the name, or across the top before the creature | faded |

Working and resting lights are in the agent's colour. The other three are
in their state's: they ask something of the user, and which agent asks is
what its creature says.

The states differ in shape as well as colour, so they hold up without
motion and for someone who cannot tell the colours apart. A program that
reports its progress moves the working light's edge to match.

**The light** is `RowWave`, the edge of the side panel's lit rows, drawn
through `ChromePainter`: a working tab and the file it is writing are lit
alike. It follows the most pressing agent in the tab, and never a command
alone, since a dev server's tab would be lit all day.

**The creature** is `AgentMark`: a colour and one of eight seven-by-six
drawings, chosen by the agent's place in `AgentRoster`. Every surface draws
that one value. Eight drawings against six colours, so a seventh agent
repeats a colour but not a shape. The colours leave out the theme's yellow,
green and red, which already mean waiting, done and failed; three are its
teal, purple and blue, and three are blends.

**The trail** is `ActivityTrail`, a value fed every attention change, as
`PaneJournal` is. It keeps when the agent started and stopped working or
waiting, and `bars` cuts that into minutes of the uptime clock, which stops
while the Mac sleeps. A bar is six steps of ten seconds. A turn too short for
a step is given one, and when a minute is full the longer state gives way.
It is not saved: after a restart it starts again.

**What it costs.** The bar redraws ten times a second while something
works, as its spinner always has, four times while something only waits,
which can be all night, and never otherwise. A covered window draws none
of it. A trail changes once a minute when nothing else does.

**Where:** `AgentMark.swift`, `ActivityTrail.swift`, and `drawLight`,
`drawTrail` and `updateSpinner` in `TabBarView.swift`.

**Gotchas**
- Colours are checked against the tab they are on (`standing`). A theme can
  keep a dark bar on its day page, and an agent's day colour is dark.
- On a pixel-art bar everything sits on the lattice, or strips that meet
  between two art pixels both fill it and leave a stripe.
- A trail's line is taller than the others in an expanded tab, so heights
  are summed (`detailsHeight`), never counted.
