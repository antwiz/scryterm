# Seeing what is happening: status strips, spinners and hover

A terminal mostly waits for programs, so most of what it can tell you is
*which pane is busy, which finished, which broke, and which wants you*.
Scry shows that in three places, all driven by `PaneAttention`, which
already knows each pane's mood from shell integration (OSC 133), program
reports (OSC 7501, OSC 9;4) and the agents it recognises.

## A strip along every pane

`PaneStatusView` is a two-point strip on each pane's top edge:

| Mood | The strip |
| --- | --- |
| working | a segment sweeping across, or a fill to the fraction a program reports |
| waiting | an amber pulse |
| done | a green flash that fades away |
| failed | a red flash that stays faint, so a glance finds the pane that broke |
| idle | nothing |

Progress reported with OSC 9;4 is the program's to clear, and one that was
interrupted never does. So it ends with the command, at the next prompt or
when the shell exits; left up, it kept the pane "working".

A success you watched happen in under a second is not flashed: you already
know. The same success in another pane, or after a wait, is news.

The colours are the theme's own: its accent (focus border, else cursor) for
work, palette slots 10, 9 and 11 for green, red and yellow. No theme has to
say anything for the strip to belong to it.

The sweep and the pulse are `CABasicAnimation`s on the strip's layer, so
the render server runs them. The terminal's frame loop is demand-driven,
and a strip drawn from it would keep it ticking for as long as anything ran.
With *Reduce motion* on, the strip holds still: a dim bar for working, a
steady one for waiting.

It sits inside the focus border and under the focus ring
(`placeStatusStrips`), and a capture composites it like the other overlays.

## A spinner in the tab

A tab whose panes are working shows a ring of eight dots in its badge's
place, one bright and the rest fading behind it. Dots rather than an arc, so
a pixel-art bar can lay them on its lattice. The timer that turns it exists
only while some tab is working. A failed command turns the tab's badge red
whatever colour the theme gave "finished".

## A bar that answers the pointer

The tab under the pointer gets a wash of its own text colour and a close
button at its trailing edge; neither is drawn at rest, so a theme's bar
looks as the theme drew it until you reach for it. Option-click still
closes.

Code: `Sources/TTYApp/PaneStatusView.swift`, `PaneContainerView.placeStatusStrips`,
and in `TabBarView`, `drawSpinner`, `drawClose` and `hover(at:)`.
Tests: `FeedbackTests.swift`.
