# Moving things: panes, tabs and the panel's sections

**What:** drag a pane by its directory bar, or a tab by its body, and drop
it where it should be. Any section of the side panel can be a pane among
them, and a whole tab can have a window of its own.

| Drag | Onto | Does |
| --- | --- | --- |
| a pane | another's edge | goes beside it, on that side |
| a pane | another's middle | the two trade places |
| a pane | a tab | joins that tab |
| a pane | the bar, past the tabs | gets a tab of its own |
| a tab | another tab | the two become one, side by side |
| a tab | a pane in front | goes beside that pane, splits and all |
| a section, by its header | a pane, or a tab | as a pane does |
| a section's pane | the side panel | goes back into it |

Waiting on a tab for 0.45 s brings it forward, to drop on one of its panes.
Escape puts everything back. **Window** in the menu bar has the commands.

## Dragging

- **Nothing moves until the drop.** Every move resizes panes, and a resize
  is a full redraw by whatever runs in them, so a drag that rearranged as
  it went would cost each program dozens. A drop costs one.
- **What the drag shows is one view over the panes** (`PaneDragOverlay`): a
  sheet with a rounded hole for each pane, so they look lifted apart while
  they stay where they are and go on printing; a card, which is a picture of
  what is held; and a slot where it would land. All of it is Core Animation,
  0.12 to 0.18 s, so it never wakes the frame loop. Reduce Motion turns the
  movement off.
- **The tree does the arranging** (`SplitTree+Moving.swift`): `moving`,
  `swapping`, `inserting` and `joining` are values in and values out. A
  move to where a pane already is returns the tree untouched, which keeps
  the sizes the user gave it.
- **A pane keeps its id, its view and its program** when it changes tab
  (`PaneContainerView.take` and `add`). Its handlers are cleared as it
  leaves, or the tab it left would close with it.
- **A companion that changes tab is a regular pane.** It was shared with the
  agents of one tab, and that must not follow it to another's.

## Sections as panes

- **A section's pane holds the section itself** (`SectionPane`), the same
  view over the same source, so nothing is polled twice. Closing it puts the
  view back in the panel. Changes is the exception, since the panel draws
  it: its pane has a second view over the panel's snapshot.
- **It is a leaf of the tab's tree and nothing more.** It never has the
  keyboard, so focus passes over it, and a tab is not kept open by one:
  `paneCount` counts terminals and files, `tree.count` everything. When the
  last of those goes, or the tab does, its sections go back to the panel.
- **A section runs while its tab is in front**, whether or not the panel is
  open. It follows the focused pane, as the panel does.
- The button puts the first section down the right of the tab, as wide as
  the panel was, and each one after it in half of the largest there. A
  panel left with nothing in it shuts, and the window keeps its size.
- Sections are not saved with the session. After a restart they are in the
  panel. **A tab moved to a new window leaves them behind**: they are the
  first window's.
- **A tab moves to a window with its programs running**
  (`TabbedPaneHost.release`): the same container under another host.

## What bit us

- **AppKit stops sending the mouse to a view that is hidden**, and bringing
  another tab forward hides the pane being dragged. So the view reports only
  that a drag began, and the host follows it with an event monitor.
- **The closing animation starts from the new shape.** Carried on from the
  old one, whose holes are in another order, two panes crossed and a block
  of the sheet covered both.
- **A pane with no directory bar has no handle**: with the bar off, in a
  pane too short for one, and for an editor. Tabs still drag, and **Move
  Pane to New Tab** still works for a terminal.
- **A drag's monitor hears every window's events**, so it answers only its
  own window's. A drag stays inside that window.

Code: `TabbedPaneHost+Drag.swift`, `PaneDrag.swift`, `PaneDragOverlay.swift`,
`SplitTree+Moving.swift`, `SectionPane.swift`, `ChangesView+Panes.swift`,
`PaneContainerView+Sections.swift`.
Tests: `PaneDragTests.swift`, `SectionPaneTests.swift`,
`SplitTreeTests.swift`.
