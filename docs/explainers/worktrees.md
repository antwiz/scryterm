# Agents side by side: worktrees, and files two of them changed

Two agents given the same checkout do not lose each other's work -- each
re-reads a file before it edits it -- but they break each other's builds
halfway through a task, and end with changes to the same files that
neither can commit alone. A worktree each keeps them apart until a merge.
Scry shows which of the two is happening. It makes and removes no
worktrees: that is git's, and an agent does it well when asked.

## What it shows

| Where | A worktree | Agents sharing a checkout | A file two agents changed |
| --- | --- | --- | --- |
| Directory bar | its name, outlined, beside the branch | a square for each other agent | the waiting dot, how many files and whose, on amber |
| Worktrees section | a row for each tree | their squares on one row | the waiting dot on that row and in the header |
| Files section | | | the dot and a square for each agent on the file, or on the closed folder hiding it, and the dot in the header |
| Activity card | the repository and the tree, instead of a long path | | "Codex also changed Router.swift" |

A click on the bar's amber mark opens the panel at the file; on plain
squares it goes to the other agent. A click on a tree's row goes to a pane
in it, and again to the next. Its context menu opens a tab there. Trees
nobody is in fold into one line, since a repository collects them.

A tree is often named for its branch or the branch for its tree, and
`DirectoryBarView.label` says such a name once.

## Which checkout a pane is in

`Checkout` (TTYIntegrations) reads git's own files: a linked worktree's
`.git` is a file naming a folder whose `commondir` leads to the
repository, and `worktrees/*/gitdir` there leads to every other tree. No
git runs, since this is asked for every pane on the beat; `Checkouts`
keeps answers for two seconds.

- **The innermost checkout wins.** Agents keep worktrees inside the
  repository (`.claude/worktrees/x`), so being under a root's path is not
  being in it. Comparing paths put a worktree's agent in the main checkout
  too, and made every write in either nobody's.
- **An agent is where its process is.** `TerminalView.currentDirectory`
  prefers the foreground process's folder to the shell's OSC 7 report
  while an agent runs. Claude Code changes its own directory when it
  enters a worktree, and the shell behind it goes on naming the old one.
  An agent over ssh is left to the report.
- A nested worktree is listed by `git ls-files --others` as a name with a
  trailing slash. It is not a changed file, and the snapshot drops it.

## Who changed a file

`AgentWork` keeps one `AgentTrails` per checkout for the whole app, since
the two agents need not share a window.

- **Reported.** The hooks in `scripts/agents` call `scry-ctl wrote <file>`
  after each edit. The pane is the one the socket says is asking. The file
  is filed under the checkout it is in, not the one its agent is in.
- **Inferred.** Otherwise a change git finds is the one agent's working in
  that checkout, if exactly one is, and nobody's if two are. This needs
  the panel open, as that is when git runs.

So with no hooks, two agents working at the same moment show as sharing a
checkout, and a file as contested only when they took turns at it. Scry
does not guess: naming the wrong agent sends you to the wrong pane. An
edit made through a shell command reaches no edit hook, and is inferred.

A file is contested from the second agent's write until it is committed,
or put back, or one of the two agents leaves. It does not fade, because
the work stays tangled. `AgentWork.tick` finds out by asking git about
those files alone, off the main thread, when HEAD has moved, when a new
file is contested, or when a turn there starts or ends -- never on a
timer.

## What it does not do

- It says nothing of the same file changed in two worktrees. That is a
  merge to come, not a collision now, and finding it means a git run per
  tree.
- It stops nobody. An agent can read all of this itself, with `scry-ctl
  list --json`, and `scripts/agents/skills/scry` tells it to.

**Where:** `Checkout.swift`, `AgentTrails.swift`, `AgentWork.swift`,
`WorktreesView.swift`, `PaneContainerView+Checkout.swift`,
`DirectoryBar.swift`, `Lighting` in `DirectoryView.swift`. Tests:
`CheckoutTests`, `AgentTrailsTests`, `AgentWorkTests`, against
repositories git made.
