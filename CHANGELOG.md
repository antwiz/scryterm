# Changelog

## Unreleased

- Tabs down the left side, or along the top or bottom, whichever theme you
  use (`tab-bar-position`). In a sidebar a tab expands, from its chevron
  or ⌥⌘I, to its folder, branch, panes and what its agents are doing.
- Tabs are lit by how their agent stands: moving while it works, still at
  rest, and the whole tab when it needs you (`tab-light`).
- Each agent has a pixel creature of its own, on its tab, on the file it
  wrote last and wherever else it shows (`agent-marks`).
- A trail of an agent's last 20 minutes, in expanded tabs or under every
  tab with an agent (`tab-trail`).
- Settings has a sidebar and six panes: General, Appearance, Window, Agents,
  Privacy and Config File. Every setting keeps its key in the config file.
  "Glow when text changes" is still in Settings › Appearance; Companion is
  now in Settings › Privacy, and Terminal is split between General, Window
  and Agents.
- A setting the theme decides shows the theme's value until you change it,
  and "Use Theme's" gives it back.
- Settings now has recaps, tab folders, CI, Running, Containers, scrollback
  size, where ⌘-clicked files open, and who may use `scry-ctl`. These were
  only in the config file.
- The quick terminal's shortcut is recorded by pressing it.
- Settings keeps a line of the config file it could not read, such as
  `font-size = nope`, until you change that setting. Closing the window
  deleted it before, and now leaves a file you did not change as it was.
- Scry no longer overwrites a config file it cannot read, such as one with an
  accented letter saved in an encoding other than UTF-8. It took the file for
  an empty one, and closing Settings erased it. Now Settings says what is
  wrong with the file, and nothing is saved to it until that is fixed.

## 0.1.1 -- 2026-12-24

- Text that just changed glows for far less power, most of all while an
  agent works. "Glow when text changes" in Settings › Appearance turns it
  off in every theme (`recency-glow = 0`).
- What's new opens from a small present at the foot of the sidebar, beside
  Help and Settings, so a narrow bar no longer cuts its words short.

## 0.1.0 -- 2026-12-24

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
- An icon for each: the Dock shows the day's while Scry runs on a day page.
- Setup on first launch: choose a theme, a font, status symbols and a few
  settings, with a live preview. It can be skipped, and opened again from
  the Scry menu.
- Four sets of pixel status symbols for tabs, besides each theme's own:
  shapes, signs, faces and weather. Use a whole set, or choose the symbol
  for each status.
- Updates: Scry › Check for Updates…, or once a day if you say so
  (`update-checks`). Each is signed, and installed only when you choose to.
- Help, in the menu bar and at the foot of the sidebar, opens Scry's
  issues on GitHub to report a problem.
- Pixel-art sprites in the window, each tab and each pane that act out
  commands, failures, bells and agents' turns, and speak when clicked.
- Splits, tabs and windows, with buttons on each pane to split it; a
  command palette; search through scrollback; ⌘-click links; a quick
  terminal on a global hotkey.
- Drag panes and tabs to rearrange them: a pane beside another, in its
  place or into another tab, and one tab onto another to combine them.
- Files, Changes, CI and the side panel's other sections can each be a pane
  beside the terminals, dragged and resized like one, and a tab can move to
  a new window as it runs.
- ⌘↑ and ⌘↓ go to the previous and next prompt. Typing in a pane that is
  scrolled back returns it to the bottom.
- Secure keyboard entry at password prompts: no other program can read what
  you type there (`secure-keyboard-entry`).
- `scry-ctl wait` returns when a pane's command ends or its agent stops,
  with how it went.
- A deep scrollback: 50 MB a pane, about 48,000 lines, compressed while the
  pane is quiet to a few percent of that (`scrollback-limit-bytes`).
- Output is read while earlier output is still being parsed, so long
  coloured or wide-character output prints nearly twice as fast.
- Synchronized output (mode 2026): a program's redraw is shown whole or not
  at all.
- Session restore, after a quit or a crash: windows, tabs, splits,
  directories and scrollback. Where an agent was running, the command that
  resumes its conversation waits at the prompt (`resume-agents`).
- Attention for background panes: dock badge, bounce and desktop
  notifications, rate-limited.
- Agent support: Claude Code, Codex and OpenCode turns are followed, and
  `scry-ctl` lets an agent open, drive and read panes.
- Agents side by side: each pane's directory bar names its worktree and
  marks the other agents in its checkout, in amber once two have changed
  the same file, until it is committed.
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
- zsh and bash integration with no setup; input methods, dead keys and
  dictation.
- A side panel of stacked sections, each folding to a header that keeps
  its state:
  - **Files**: the repository on disk, with each change marked and lit
    where it is being written.
  - **Worktrees**: the repository's checkouts and which agents are in
    each, a click away.
  - **Changes**: a map of what changed.
  - **CI**, detected from the repository: GitHub Actions and GitLab CI,
    plus any CI that reports to GitHub. Each job is a clock of its steps,
    with failed logs one click away.
  - **Running**: each pane's servers, dev-server links (⇧⌘O), and whether
    each is local, on the network or public through a tunnel.
  - **Containers**: the Docker engine's containers and images.
- A dashboard tab (⌥⌘B) with all of the panel at once.
- Experimental, and off until `scheduled-jobs = true` or its switch in
  Settings: scheduled jobs (⌥⌘J), an agent, a model, a prompt and a time, as a text
  file. Each run opens as a tab you can answer or continue later; the
  panel's Scheduled section shows each job as a pixel alarm clock and its
  runs as small terminals. Times missed while asleep run once on wake.
  A job file the sheet did not save waits for your approval before it
  runs on its schedule.
- Scheduled jobs, once on, are listed under the tabs too, each with a clock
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
- ⌥⌘ and an arrow moves focus between panes. The shortcuts were in the menu
  and answered to no key.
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
- Closing a tab behind the one you are in, or its shell exiting, leaves
  you where you are. Another tab could come to the front and take what
  you were typing.
- Printing a binary file, or text full of characters no font has, no
  longer freezes the window while it looks for a font for each one.
- A screen with hundreds of different emoji no longer stops its pane
  drawing.
- A program that quits without clearing its progress no longer leaves
  its tab working.
- A number far out of range in a theme, or a negative line count given
  to `scry-ctl read`, no longer ends the app.
- Opening the Changes or History section on a repository runs no
  signature checker it names, and fetches nothing a partial clone left
  behind.
- Companion panes withhold more: commands inside `bash -c`, `ssh`,
  `xargs` and the like, options placed between a rule's words, and
  patterns such as `cat .e*` that could name a secret file.
- Changes lists every file when one of them has Windows line endings,
  gives the right paths whatever your git `diff` settings, and notices a
  commit made in a linked worktree.
- CI notices that you have signed in to `gh` or `glab`, without a
  relaunch.
- Scheduled jobs: a run's worktree is kept when it holds files git
  ignores, unless they are caches; a job renamed during its run still
  sees it end; a run waiting for you is never joined by a second; and
  schedules keep to the right day on a Mac set to another calendar.
- The config file and job files are read again when an editor saves them
  in place, and a config file with Windows line endings is understood.
- The editor keeps a file's mixed line endings, and the byte order of a
  UTF-16 file.
