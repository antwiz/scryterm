# Changelog

## 0.1.0 -- unreleased

The first public release.

- A Metal renderer of its own over libghostty-vt: per-cell glow, particles
  from the cursor, pixel-art and bitmap fonts at integer scale, box drawing
  and Powerline separators drawn to tile.
- Stylesheet themes that restyle the whole window -- palette, typography,
  frame, tab bar, dividers, ornaments, paper surfaces -- and reload as you
  save. Cozy, Cyberpunk, Fantasy and their variants ship beside the default,
  plus Red Alert for theme rules.
- Every theme is a day and a night in one file, with `light-dark()` and
  `@media (prefers-color-scheme: …)`. The window opens on the night;
  `appearance = light` keeps to the day, `appearance = system` follows
  macOS between them, and a name like `cozy-night` keeps to one half.
- Setup on first launch: choose a theme, a font, status symbols and a few
  settings, with a live preview. It can be skipped, and opened again from
  the Scry menu.
- Four sets of pixel status symbols for tabs, besides each theme's own:
  shapes, signs, faces and weather. Use a whole set, or choose the symbol
  for each status.
- Help, in the menu bar and at the foot of the sidebar, opens Scry's
  issues on GitHub to report a problem.
- Pixel-art sprites in the window, each tab and each pane that act out
  commands, failures, bells and agents' turns, and speak when clicked.
- Splits, tabs and windows; a command palette; search through scrollback;
  ⌘-click links; a quick terminal on a global hotkey.
- A deep scrollback: 50 MB a pane, about 48,000 lines, compressed while the
  pane is quiet to a few percent of that (`scrollback-limit-bytes`).
- Synchronized output (mode 2026): a program's redraw is shown whole or not
  at all.
- Session restore, after a quit or a crash: windows, tabs, splits,
  directories and scrollback. Where an agent was running, the command that
  resumes its conversation waits at the prompt (`resume-agents`).
- Attention for background panes: dock badge, bounce and desktop
  notifications, rate-limited.
- Agent support: Claude Code, Codex and OpenCode turns are followed, and
  `scry-ctl` lets an agent open, drive and read panes.
- A sidebar of one-line tabs: a pixel mark for the state, a square per
  agent and the agent's task, the command or the folder, with the folder
  dimmed beside it as an option (`tab-folder`). Subagents and the panes an
  agent opened hang beneath their tab while they run, and a tab an agent
  opened sits indented under its own. Everything else is on a card the
  tab opens on hover or ⌘I.
- Companion panes: a split for your own commands that the agents in its
  tab read with `scry-ctl companion` -- each command, its exit code and
  output -- and never type into. A leading space keeps a command private;
  commands that print secrets are withheld, and tokens and passwords are
  blanked. The lists are editable in Settings › Companion.
- Theme rules that pick a pane's theme by host, directory or program.
- zsh shell integration with no setup; input methods, dead keys and
  dictation.
- A side panel of stacked sections, each folding to a header that keeps
  its state:
  - **Files**: the repository on disk, with each change marked and lit
    where it is being written.
  - **Changes**: a map of what changed.
  - **CI**, detected from the repository: GitHub Actions and GitLab CI,
    plus any CI that reports to GitHub. Each job is a clock of its steps,
    with failed logs one click away.
  - **Running**: each pane's servers, dev-server links (⇧⌘O), and whether
    each is local, on the network or public through a tunnel.
  - **Containers**: the Docker engine's containers and images.
- A dashboard tab (⌥⌘B) with all of the panel at once.
- Scheduled jobs (⌥⌘J): an agent, a model, a prompt and a time, as a text
  file. Each run opens as a tab you can answer or continue later; the
  panel's Scheduled section shows each job as a pixel alarm clock and its
  runs as small terminals. Times missed while asleep run once on wake.
  A job file the sheet did not save waits for your approval before it
  runs on its schedule.
- Scheduled jobs are listed under the tabs too, each with a clock
  counting down to its next run; a click goes to its run or the job.
- A plus under the last tab, or at the end of a bar across the top or
  bottom, opens a new tab.
- What's new, at the foot of the sidebar: this list, on a card that
  opens while the pointer rests on it, beside a button for Settings.
- Cozy, Cyberpunk and Fantasy draw the side panel, the commit graph and
  the tab marks in their own pixel art: a picnic basket, a cargo pod and
  a treasure chest for a container. A theme of your own can do the same
  with an icon sheet (`icons`).
- Each coding agent gets its own colour, on its tab and on the files it
  writes, with its mark on the row it wrote last.
- A tab's activity card (⌘I) says what its panes are doing, in words.
- An editor pane: ⌘-click a file or a printed `path:line` and it opens
  beside the terminal, editable, with line numbers, colour, find and
  undo, and a × to close it. Markdown opens formatted and can be edited
  there, the source following each keystroke; ⌥⌘P shows the source. A
  change on disk reloads it, or asks when you have unsaved edits
  (`file-links`).
- A History section in the panel: a pixel skyline of the commits, a
  track of lanes and merges with agents' commits marked, and each commit's
  files as a mosaic. A file from a commit opens in the editor with the
  lines that commit wrote picked out.
- A click on a changed file in the changes panel opens it at its first
  change, the changed lines tinted, instead of a diff in a new split.
- Recaps: coming back to a pane shows what its agent did while you were
  away, and the activity card shows the last turn (`recaps`).
- Focus reporting (mode 1004) for programs that ask for it.
- `scry-ctl ci`, `ports` and `containers`; settings `ci`, `ports` and
  `containers`.

### Fixed

- The tab activity card no longer covers half of a pane's folder bar;
  it opens clear of it.
- In a short side panel, the changes map no longer runs under the
  activity chart at the bottom, whose time labels were drawn over its
  tiles.
- Arrow keys reach programs that turn on the Kitty keyboard protocol,
  Claude Code among them.
- A new file an agent writes is followed in the Files tree once its
  folder is listed, rather than leaving the view where it was.
- A long phrase committed by an input method (Japanese, Chinese,
  Korean) reaches the program whole; past about twenty characters it
  was cut short, sometimes mid-character.
- An underline coloured from the palette (`SGR 58;5;n`) is drawn in
  that colour, not the text's.
- A program that asks the terminal questions faster than it reads the
  answers no longer freezes its pane, and keys typed while a program is
  not reading wait their turn instead of spinning the app.
- The wheel over a pager or editor that never asked for the mouse sends
  the arrow keys it expects in application cursor mode.
