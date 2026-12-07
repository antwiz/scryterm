# Close confirmation

**What:** closing a pane, tab or window, or quitting, asks first when a program
is running in it -- "vim is still running in it." A shell waiting at its prompt
closes without a word.

**How we know something is running.** Every tty has a *foreground process
group*: the job keystrokes go to. A shell at its prompt is its own foreground
group. When it runs `vim`, it hands the terminal to vim's group. So:

```
tcgetpgrp(pty) == shell's pid   → at the prompt, nothing to lose
tcgetpgrp(pty) != shell's pid   → something is running; its name from proc_name
```

"Is the cursor at a prompt?" would be the other way to ask, but it needs
shell integration, and without it the answer is always "maybe". The
process group needs nothing.

**Where:** `PtyProcess.foregroundProgram` (TTYPty), `TerminalView.runningProgram`
upward through panes, tabs and windows, `CloseConfirmation.swift` for the
question (its wording is a pure, tested value) and the sheet.

**Gotchas**
- A pane closing because its program exited never asks.
- A tab's own close button asks too: the bar and the menu both go through
  `TabbedPaneHost.requestClose`, which closes the tab by identity, since
  others can close while the question is open.
- A window's close button goes through `windowShouldClose`; a confirmed close
  goes round again with nothing left to ask.
- A program run directly (`scry -- vim`) is the pane's own process, so it
  does not ask.
- `confirm-close = false` in the config turns it off.
