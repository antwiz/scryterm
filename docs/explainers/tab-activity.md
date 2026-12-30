# What a tab is doing: its line, its rows and its card

**What:** at rest a tab down the side is one line: a mark for its state,
a creature for each agent in it, and its name. Under the name hang a row
for each subagent while it runs and a row for each pane an agent opened.
A tab an agent opened sits indented under the tab it came from. Rest the
pointer on a tab, or press ⌘I (View › Show Tab Activity), and a card
opens beside it with everything else in words.

```
 ▣ ■ Add rate limiting          the mark (working), Claude's creature, its task
     ⁘ Explore                  a subagent, while it runs
     ⁘ Plan
     · npm run dev              a pane the agent opened
   └ ■ tests                    a tab the agent opened
 ◆ ■ Migrate the users table    waiting on you
 ○ ■ ferry                      done: an agent with no task names its folder
```

```
┌ Add rate limiting ──────────── Working ┐
│ ~/Projects/ferry · main                │   where the tab is
│ ────────────────────────────────────── │
│ ▫ Claude  working · 2m                 │   a line per pane: who, how, how long
│    ▪ Explore  1m                       │   its subagents, indented
│    ▪ Plan  40s                         │
│    Last turn: Fix login · 2m · replied │
│ · npm run dev  opened by an agent      │
└────────────────────────────────────────┘
```

**The idea.** The most important things show by default, and the rest
only on request. Who and how are a creature and a mark; what is the name;
everything else (how long, why, where, the last turn) is on the card. The
words stay out of a tab nobody expanded.

**The name.** `TabDetails.title`: the program's title, without a shell's
own `user@host:` and without an agent's state mark, since the tab's own
mark says the same. An agent's title is its task (`AgentTitle.task`); a
title that names only the agent, or none at all, gives way to the folder.
The `tab-folder` setting adds the folder, short and dimmed, at the end of
the line, when it is not already the name. It gives way first, and never
takes more than two fifths of the line.

**Pixel marks.** `tabbar { marks: pixel }`, which the default theme sets,
draws the state marks, the agents' marks and the rows' marks as pixel art
on a smooth bar: two-point art pixels snapped to device pixels, while the
text and the plates stay smooth. Working is a ring of pixels a lit head
runs round; waiting a filled dot; done a ring; a failure a cross, so the
shape says it without the colour. A pixel-art bar (`tabbar { pixel }`)
keeps its own lattice.

**Rows.** `TabbedPaneHost.rows(in:)` lists, for each pane of the tab:
- *Subagents:* `PaneAttention.subtasks`, the OSC 7501 records beneath the
  program's own that are working or blocked, oldest first. Claude Code's
  `SubagentStart` and `SubagentStop` hooks report them through
  `scry-status subagent` (`docs/agents.md`). Any program can report the
  same way, under its own id. A record shows only while it changes; a
  finished one is gone.
- *Opened panes:* a pane whose `openedBy` is set, which the control socket
  sets for a split asked for by a pane's program (`LOCAL_PEERPID`, walked
  up to a pane's process). It is named for the command its shell
  reported, never the foreground process: that would be a system call
  per pane on every beat.

A tab shows at most four rows, the last counting the rest. Rows add to a
tab's height below its name; the name, its mark and its close button keep
the tab's own height (`headHeight`), and the bar's width never moves.

**Child tabs.** A tab the control socket opens for a pane's program goes
after that pane's tab and any children it has already, and draws indented
with an elbow from the tab above (`Tab.opener`, weak). The tab in front
stays in front when one is inserted before it. Close the opener and its
children become ordinary tabs.

**The card.** `TabActivity.describe` reads what the app already knows,
most telling first: an agent and its turn (timed from the turn rather
than the session), a program blocked on you, the running command from
OSC 133 and how long it has run, else the tty's foreground program, else
how the last command ended, else an idle shell. The reason line is
`PaneAttention.summary`. While an agent is in the pane, a last line gives
its last finished turn from the pane's journal (`TabActivity.lastTurn`,
see [editor.md](editor.md)). A pane's folder shows only when it is not
the tab's; in a linked worktree it is the repository and the tree's name.
A file its agent and another have both changed gets a line of its own. Its colours are the status strip's (`PaneStatusView.Colours`),
and its marks follow the theme's `marks`. Everything shown is program
text and goes through `Untrusted.text`.

**Two ways in.**
- *Hover:* a tab under a resting pointer opens its card after a quarter
  of a second, so crossing the bar opens nothing. Once open, it follows the
  pointer from tab to tab at once. It stays while the pointer travels onto
  it and closes 0.3s after the pointer leaves both.
- *⌘I:* pins the card to the tab in front, so ⌘⇧] steps through tabs
  reading each. ⌘I again or Escape closes it. A hovered tab wins over the
  pinned one while the pointer is on it.

A click on a pane's line brings that pane forward, switching tabs if it
has to, and closes the card.

**Cost.** The rows come from what attention already holds, gathered with
the rest of the bar on its beat and on attention changes; an unchanged bar
is not redrawn. The spinner timer runs only while a tab or a row is
working. The card costs nothing while closed: `refreshActivity` returns
at once. Both are AppKit views, never renderer passes.

**Where:** `TabBarView.swift` (the line, rows, pixel marks, child indent),
`TabbedPaneHost.swift` (`updateBar`, `rows(in:)`, child placement),
`TabActivity.swift` and `TabActivityView.swift` (the card),
`TabbedPaneHost+Activity.swift` (hover, pinning, placement),
`scry/ControlCommands.swift` (who opened what),
`scripts/agents/scry-status` (subagents). `scry --capture out.png
--capture-activity` shows the card.

**Gotchas**
- The card covers output while open, as the palette does. That is why it
  opens only on request and closes on its own.
- It never cuts a pane's folder bar in half: one under its top or bottom
  edge moves the card clear of it, since half a path showing past the
  card reads as a torn strip. A bar wholly under it is covered.
- Escape is taken only while a pinned card is showing; at any other time
  it is the program's.
- A subagent killed without its stop hook stays listed until the agent's
  session ends (`SessionEnd` clears every record), a new prompt or the
  program's exit.
- Names line up because every tab reserves room for as many agent squares
  as any tab in the bar has.
- `TabBarView.frame(ofTab:)` lays the tabs out afresh: the frames the bar
  drew with lag a resize until its next draw.

## An expanded tab

The card answers "what is this tab doing" for as long as the pointer
rests there. Expanding a tab keeps the answer in view: a chevron on the
tab under the pointer, or ⌥⌘I for the one in front, opens these lines
below its name:

- its folder and branch;
- each pane: who is in it, its state, and for how long;
- under a pane, what it wants of the user, on up to two lines, files it and
  another agent have both changed, and its subagents.

They come from the same `TabActivity` as the card (`details(now:)`), so
the two cannot disagree. It is gathered on the beat only for tabs that are
open, and a tab at rest costs nothing more than before.

The bar's width and the name's place do not move; the tabs below do. When
there is not room for everything, the tab in front is served first and the
others say how many lines they left out, so nothing runs into the foot of
the sidebar. Beside a long name the time goes before the state does.

A bar across the top or bottom has one line a tab and no chevron. Which
tabs are open is kept meanwhile, and saved with the session.

`scry --capture out.png --capture-expanded` shows every tab open.
