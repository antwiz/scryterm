# Using Scry

Everything Scry does, every shortcut and every setting. How each feature
works inside is in [explainers](explainers/README.md); writing a theme is
in [themes.md](themes.md).

## The first launch

The first time Scry opens, it asks for a theme, a font, status symbols and
a few settings, beside a preview that updates as you choose. You can skip
it, and open it again with **Scry → Welcome to Scry…**. Choices are saved
to the config file as you make them.

## Windows, tabs and panes

| Shortcut | |
| --- | --- |
| ⌘N | new window |
| ⌘T | new tab |
| ⌘1 … ⌘9 | jump to a tab |
| ⇧⌘[ / ⇧⌘] | previous / next tab |
| ⇧⌘W | close the tab |
| ⌘D / ⇧⌘D | split right / down, as the two buttons on each pane do |
| ⌥⌘ arrow | move focus to the pane that way |
| ⌘[ / ⌘] | previous / next pane |
| ⌘W | close the focused pane |
| ⌥⌘W | close the window |
| ⌘+ / ⌘- / ⌘0 | bigger, smaller, actual size |
| ⌘↑ / ⌘↓ | previous / next prompt |
| ⇧⌘P | the command palette: every menu command, by name |

Each tab is its own tree of panes, kept alive while hidden, so switching
back finds the splits, scrollback and running programs as they were.
Directional focus goes to whichever pane is actually there on screen.

The plus under the last tab opens another where the focused pane is, as
⌘T does; in a bar across the top or bottom it is at the trailing end.

**A tab at rest is one line**: a mark for its state, a creature per agent,
and a name -- the agent's task, the command, or the folder. Subagents and
the panes an agent opened hang beneath their tab while they run, and a tab
an agent opened sits indented under its own. Hover a tab, or press ⌘I, for
its activity card: what every pane in it is doing, and for how long.

**A tab's light says how its agent stands**, from across the room:

| The tab | Its agent |
| --- | --- |
| Lit part way, with a moving edge | is working |
| Lit whole in amber, its creature hopping | needs you |
| Lit whole in green, still | has replied, and you have not looked |
| Lit whole in red | failed |
| A short, faint light, still | is at rest |

`tab-light = false` turns the lights off. The amber, the green and the
red are the theme's own colours for them. With **Reduce motion** on in macOS, nothing
moves, and the shapes and colours still say it.

**Each agent has a pixel creature and a colour of its own**, the same on
its tab, on the file it wrote last, in the directory bar of a pane it
shares a checkout with and in the Worktrees section. `agent-marks =
squares` uses plain squares instead.

To keep that in view, click the chevron that appears on a tab under the
pointer, or press ⌥⌘I: the tab **expands** to list its folder and branch,
each pane with its state and time, what an agent is waiting for, and its
subagents. Click again to go back to one line. Expanded tabs are saved
with the session.

Under each agent an expanded tab draws its **trail**: the last 20 minutes, a
bar for each, as tall as the time it worked. Amber is time it waited for
you, and a green or red cap is a turn that ended. `tab-trail = always`
shows it under every sidebar tab with an agent, and `off` hides it.

Tabs can go down the left side, or along the top or bottom, where each is
one line of marks and a name: **Settings › Appearance › Tabs › Position**,
or `tab-bar-position`.

At the foot of a sidebar, the present opens **What's new**, this version's
changelog, on a card while the pointer rests on it, the question mark opens Scry's
issues on GitHub, where you can report a problem (also **Help › Report an
Issue on GitHub**), and the gear opens Settings (⌘,). The card is the
newest section of `CHANGELOG.md`, which the app carries with it.

Drag the tab bar's inner edge to resize it: a sidebar's width, or the
height of a bar along the top or bottom. The size is saved as
`tab-bar-width` or `tab-bar-height`, one for each direction, so a theme
that moves the bar does not turn a width into a height. Double-click the
edge to go back to the theme's size.

Each pane has a **directory bar** with its folder as a path you can click
through to the Finder, and its git branch (`directory-bar` moves it below
the pane or turns it off). The two buttons at its right end split that pane,
to the right or down, whichever pane you are typing in.

**Drag to rearrange.** Drag a pane by its directory bar: to another pane's
edge to go beside it, to its middle to trade places, onto a tab to join it,
or past the last tab for a tab of its own. Drag a tab onto another to combine
the two, or onto a pane to put it there. Wait on a tab to bring it forward
first, and press Escape to put everything back. Programs keep running.
**Window › Move Tab to New Window** and **Move Pane to New Tab** do it from
the menu.

**Sessions survive a restart**, and a crash: windows, tabs, splits,
directories and scrollback come back. Scrollback is saved to disk, readable
only by you; `restore-scrollback = false` keeps the layout and writes none.

**Agents pick up where they left off.** A reopened pane where Claude Code was
running has `claude --resume` and its conversation at the prompt: press
Return to go on, or type something else. Codex and pi open their list of
conversations instead. `resume-agents = run` presses Return for you, and
`off` leaves the prompt empty.

The **quick terminal** drops from the top of the screen on a global hotkey
from any app, and hides when you click away. Set the key with
`quick-terminal-hotkey`, for example `ctrl+grave`.

## Text, links and search

- **Selection**: a double click selects a word, a triple click a line.
  Hold Shift to select inside a program that has taken the mouse.
- **⌘C / ⌘V** copy and paste. A paste is wrapped in bracketed-paste
  markers when the program asked for them, as most shells do. When it did
  not, text with a newline in it is confirmed first, because it would run.
- **⌘F** searches the screen and the scrollback; ⌘G and ⇧⌘G step through
  the matches.
- **⌘↑ and ⌘↓** go from prompt to prompt, each command's output below it.
  This needs shell integration. Typing brings the pane back to the bottom.
- **Password prompts** keep other programs from reading the keyboard while
  you type (`secure-keyboard-entry = false` turns it off). A password asked
  for on another machine, over ssh, is not recognised.
- **⌘-click a link** to open it. Only web, mail and file links open, and a
  file that would run when opened -- an app, a script -- is shown in the
  Finder instead.
- **⌘-click a file path** a program printed to open it in a split beside
  the pane, at the line it names (`file-links = system` opens it in its own
  app instead).
- The **wheel** scrolls the scrollback, unless a program has turned on
  mouse tracking: then it is the program's. On the alternate screen with no
  tracking, it sends arrow keys, which is what pagers expect.
- **Scrollback** keeps 50 MB a pane, about 48,000 lines at 120 columns,
  compressed while the pane is quiet to a few percent of that
  (`scrollback-limit-bytes`).

## Knowing what needs you

With many terminals open, the problem is knowing which one needs you. Each
pane keeps track of that from what its programs report:

- **Program status (OSC 7501)**: a program says it is working, done,
  failed, or blocked -- on a permission, a question, a sign-in -- with
  progress and named parts. Blocked stays an alert until the program moves
  on: looking does not answer its question.
- **Commands (OSC 133)**: a command that fails in a pane you are not
  looking at is an alert, with its command line and exit code; one that
  succeeds there is marked finished.
- **Bells and notifications (OSC 9, OSC 777)**, and output in a pane you
  are not looking at.
- **Coding agents**: Claude Code and Codex retitle the terminal as they
  work, and a pane running one follows its turn -- working, waiting on you,
  replied -- instead of calling the whole session one long command. Hooks
  for exact states, and how each agent signals, are in
  [agents.md](agents.md).

A pane that needs you gets a ring; its tab gets a badge -- solid for an
alert, hollow for something finished, small for new output -- and a
progress bar from OSC 9;4 or the program's own report. The window's
subtitle says why, the dock shows how many panes are waiting and bounces
once for a new alert while the app is in the background, and **⇧⌘U** jumps
to the most recent one, switching tabs if it has to. Looking at a pane
clears what it was waiting to show you.

An alert -- or an agent finishing -- in a pane you are not looking at also
posts a **desktop notification** saying what and where; clicking it brings
that pane forward. macOS asks once, the first time.
`desktop-notifications = false` turns them off.

Coming back to a pane whose agent worked while you were away shows a
**recap**: the turns, files and commands you missed. It goes at your first
key, a click, or after 12 seconds (`recaps = false` turns it off).

Text from programs is untrusted wherever it appears outside the grid:
control and direction-override characters are stripped and lengths capped,
and each pane's alerts are rate-limited, so a program spinning on BEL
cannot bounce the dock forever.

## The side panel

**⌘B** opens the side panel, and **⌥⌘B** opens all of it as a dashboard in
a tab of its own. Its sections fold to a header that keeps its state. A
section with nothing to say is not drawn, and a folded one stops asking.

- **Worktrees**: the repository's checkouts, when it has more than one, and
  which panes and agents are in each. A click goes to one.
- **Files**: the repository on disk, or the pane's folder outside one.
  Each changed file is marked, and lit in its agent's colour while it is
  being written, with a line down the folders to it. Each agent has a
  colour of its own, on its tab and on the rows it writes; a change made
  while two agents work at once lights in the accent, since it could be
  either's. A deleted file stays listed as a ghost until it is committed.
- **Changes** (⇧⌘E): a map of the changed files, sized by how much each
  changed. A click opens the file at its first change.
- **History**: a skyline of commit sizes, a track of branches and merges
  with agents' commits marked, and each commit's files as a mosaic. A file
  from a commit opens with the lines that commit wrote picked out.
- **CI**: detected from the repository (GitHub Actions, GitLab CI, and any
  CI that reports to GitHub), each job a clock of its steps. It uses your
  `gh` or `glab` login, updates the moment you push, and notifies you when
  a build fails. Logs and reruns open in a split, through the forge's own
  CLI.
- **Running**: each pane's servers, drawn as small pixel servers, with a
  link to the dev server a pane started (**⇧⌘O**). Each says whether it is
  local, open to your network, or public through a tunnel.
- **Containers**: Docker, OrbStack, Colima or Podman, grouped by Compose
  project, live from the engine's events. Logs and a shell open in a
  split; stopping or removing anything asks first.
- **Scheduled**, once [scheduled jobs](#scheduled-jobs) are turned on: each
  job as an alarm clock counting down to its next run.

**Any section can sit beside your terminals as a pane**: drag it out by its
header, click the button at the right of the header, or choose it in the
**Window** menu or the command palette. Drag and resize it like any other
pane; it goes on following the terminal you are in. Close it, or drag it
back, to return it to the panel.

The panel reads git only while it or one of those panes is on screen, and
never runs anything a repository could use to run code of its own. `ci`, `ports` and
`containers` turn each source off; [SECURITY.md](../SECURITY.md) says what
each one reads and sends.

The changes panel opens by itself while an agent runs in the tab
(`changes-panel = manual` waits for ⇧⌘E).

## The editor

A file opened from a link or the panel opens in a split beside the pane,
as a leaf of the same layout.

- Its changes against git are tinted, and the gutter marks them.
- Markdown opens formatted, and you can edit it as it reads: the Markdown
  underneath follows each keystroke. **⌥⌘P** shows the source. It loads
  nothing remote: images are named, never fetched.
- **The file on disk wins.** A clean buffer follows the file at once; with
  edits of your own, Scry asks before replacing them.
- **⌘S** saves in place, keeping the file's encoding, line endings (mixed
  ones too), byte order mark and permissions, so a save shows in a diff as
  what you changed.
- Closing a pane, tab or window, or quitting, asks about unsaved files
  first.

## Scheduled jobs

*Experimental, and off by default.* Turn them on in Settings, or with
`scheduled-jobs = true`. While they are off, nothing shows them and no job
runs; job files and their history are kept. Turning them on runs nothing
that came due while they were off.

**⌥⌘J** makes a job: pick an agent and a model, write a prompt, and say
when -- a cron schedule, or once at a date. Each run opens as a tab behind
the one in front, typed into its shell where you can see it, so you can
answer it or pick it up later. A job can run in a worktree of its own, so
it never touches what you are working on. That worktree goes when the run's
tab closes, unless it holds something you would lose: a change, a commit no
branch has, or a file git ignores that is not a cache.

A job is a text file, `~/.config/scry/jobs/<name>.md`, and the sheet edits
it. A job runs on its schedule only once you have approved the file as it
is: a job file edited by anything else -- an agent in a pane, say -- waits
for Approve or Run Now. Missed runs while the Mac slept catch up once, up
to a week back. Scry never signs an agent in: when its CLI is signed out,
it types the CLI's own sign-in into a tab for you.

With the tabs down the side, your jobs are listed under them: a small
clock, the job's name, and when it next runs -- or `running`, `waiting`,
`paused` or `needs approval`. A job whose last run failed is red until
the next one. Click a job to go to its run's tab while it runs, or to
see the job in the side panel's Scheduled section otherwise.

The full rules are in [scheduled-jobs.md](explainers/scheduled-jobs.md).

## Agents driving Scry

`scry-ctl` lets a program in a pane open splits and tabs, run commands in
them, type into them and read what they show -- so an agent can start a dev
server beside itself and read its output without blocking its own shell.
`scry-ctl wait` returns when a pane's command ends or its agent stops.
`scry-ctl ci`, `ports` and `containers` give it the side panel's answers as
JSON. By default only programs running in Scry's panes may use it
(`control`). [agents.md](agents.md) has the commands.

## Companion panes

**Panes › New Companion Pane** opens a split for your own commands, which
the agents in the tab can read: run the tests yourself and tell the agent
to look, rather than pasting the failure. **Make Companion** turns the
focused pane into one, or back; a tab has one at most. It is marked with a
hollow square in its agent's colour, on the tab and the pane's directory
bar, which fills for a moment whenever an agent reads it.

An agent reads it with `scry-ctl companion` (`--last`, `--failed`,
`--count N`, `--json`): each command's line, directory, exit code and
output. It cannot type into the pane or close it. What it reads is
filtered:

- A command typed with a leading space is never shared.
- A command that sets, lists or prints secrets (`export`, `env`,
  `gh auth token`, `echo $API_TOKEN`, …) or names a secret file (`.env`,
  `*.pem`, `~/.aws/…`) is shared as its program's name and exit code only.
- Tokens, private keys, passwords in URLs and arguments, and values a
  withheld command revealed are blanked in everything else.

The lists are in **Settings › Privacy**, where each built-in can be
turned off and your own added. A companion needs shell integration, and an
agent started in one pauses it until it leaves. Details:
[companion.md](explainers/companion.md).

## Theme rules

A rule gives panes a theme by where they are, laid over the window's theme:

```ini
theme-rule = host prod-* -> red-alert       # a red pane on production
theme-rule = directory ~/work/payments -> red-alert
theme-rule = command psql -> fantasy
```

One per line; the first match wins. The host comes from the shell's
reported directory when it names another machine, else from the `ssh`
running in the pane. Details: [theme-rules.md](explainers/theme-rules.md).

## Settings

**Scry › Settings…** (⌘,) edits `~/.config/scry/config`, a plain file of
`key = value` lines that you can just as well edit by hand. The file is the
source of truth: the window writes changes back into it, editing lines in
place so your comments and order survive, and an edit saved in an editor
applies the moment it lands. Problems are reported by line rather than
refusing the file. Only a file that cannot be opened, or is not UTF-8 text,
is not read at all: Settings says why, and saves nothing to it until it is
fixed. **Reload Configuration** (⇧⌘,) rereads it, and `scry --config <file>`
uses another file.

Its panes are General, Appearance, Window, Agents, Privacy and Config File.
A setting the theme decides says *From theme*, with the theme's value;
change it and it is yours, and *Use Theme's* gives it back. Theme rules, the
tab bar's size and the glow's fade speed are set in the file; dragging the
tab bar's edge writes its size for you.

**General**

| Key | |
| --- | --- |
| `restore-session`, `restore-scrollback` | Reopen the windows, tabs and splits you quit with; keep each pane's scrollback too. |
| `window-width`, `window-height` | Columns and rows in a new window. |
| `command` | What a new pane runs, through `/bin/sh`; empty runs your login shell. |
| `shell-integration` | Load Scry's zsh or bash integration without editing your own startup files. On by default. |
| `scrollback-limit-bytes` | History per pane, in bytes before compression. Default 50000000, about 48,000 lines at 120 columns. |
| `quick-terminal-hotkey` | A key that drops a terminal from the top of the screen from any app, like `ctrl+grave`. Settings records it as you press it. |
| `file-links` | Where a ⌘-clicked file goes: `editor` (beside the pane) or `system` (its own app). |
| `confirm-close` | Ask before closing a pane, tab or window, or quitting, while a program is running in it. |
| `update-checks` | Look for a new version of Scry once a day. Unset, Scry asks the second time it opens. Installing one always waits for you. Only in a downloaded release. |

**Appearance**

| Key | |
| --- | --- |
| `theme` | A theme by name, from the themes folders, or a path to a `.css` file. |
| `appearance` | Which half of a theme that has [a day and a night](themes.md#day-and-night): `dark` (the default), `light`, or `system` to follow macOS. |
| `theme-watch` | Reapply the theme when it, or anything it imports, is saved. |
| `theme-rule` | A theme for panes by host, directory or program. One per line. |
| `font-family`, `font-size` | Override the theme's font and size, in points. |
| `minimum-contrast` | Override the theme's minimum contrast ratio between text and background, 1-21. |
| `recency-glow`, `recency-decay` | How brightly just-changed cells glow, and how fast the glow settles. `recency-glow = 0` turns it off in every theme, as *Glow when text changes* does in Settings. |
| `pixel-mode`, `pixel-scale` | Pixel-art rendering of the grid (`off` or `threshold`), and how many screen pixels make one art pixel. |
| `bitmap-font` | A BDF font to draw the grid with, as pixel art. |
| `sprites`, `sprite-scale` | Experimental: draw the theme's pixel-art sprites, and scale them. Off by default. |

**Window**

| Key | |
| --- | --- |
| `tab-font-family`, `tab-font-size`, `tab-detail-font-size` | The font of tab labels and the lines under them, and their sizes. |
| `tab-bar-position` | Where the tabs go: `left`, `top` or `bottom`. Unset, the theme decides. |
| `tab-light` | Whether a tab is lit by how its agent stands. On by default. |
| `tab-trail` | Where a sidebar shows how an agent's last 20 minutes went: `expanded` (the default) in expanded tabs, `always` under the name as well, or `off`. |
| `agent-marks` | How each agent is marked: `emblems` (the default) for a pixel creature of its own, or `squares` of colour. |
| `tab-bar-width`, `tab-bar-height` | The tab bar's size down the side, or along the top or bottom, in points. Dragging its edge sets these. |
| `tab-folder` | Show each tab's folder, short and dimmed, after its name in a sidebar. |
| `status-symbols` | The pixel symbols for a tab that is working, waiting, finished or failed: `theme` (the default) for the theme's own, `shapes`, `signs`, `faces` or `weather`. |
| `status-symbol-working`, `status-symbol-waiting`, `status-symbol-finished`, `status-symbol-failed` | Take one status's symbol from another set, by the same names. |
| `directory-bar` | Each pane's directory bar: `top` (the default), `bottom` or `off`. |
| `window-directory` | Put the focused pane's folder in the title bar. |
| `ci` | Show the branch's CI, read with your `gh` or `glab` login (`auto`), or never ask (`off`). |
| `ports` | Show what each pane's programs serve (`auto`), or never read them (`off`). |
| `containers` | Show the container engine's containers (`auto`), or never ask (`off`). |

**Agents**

| Key | |
| --- | --- |
| `desktop-notifications` | Notify when a pane you are not looking at needs you, or an agent there finishes. |
| `changes-panel` | Open the changes panel by itself while an agent runs (`agent`), or only from the menu (`manual`). |
| `recaps` | When you come back to a pane, show what its agent did while you were away. |
| `resume-agents` | The agent that was running in a reopened pane: `type` its resume command at the prompt (the default), `run` it, or `off`. |
| `scheduled-jobs` | Experimental: run agents on a [schedule](#scheduled-jobs). Off by default. |

**Privacy**

| Key | |
| --- | --- |
| `secure-keyboard-entry` | Keep other programs from reading the keyboard while a password is typed at a prompt. |
| `control` | Who may drive Scry with `scry-ctl`: `panes` (programs in its panes, the default), `all`, or `off`. Applies at the next launch. |
| `companion-withhold` | A command a companion pane never shares, as words with globs: `terraform output`. One per line, added to the built-ins; `-env` shares a built-in again. |
| `companion-secret-file` | A file whose name withholds any companion command that mentions it: `*.tfvars`. One per line; `-.envrc` shares a built-in again. |

### From the command line

Flags win over the file, and the settings window marks which ones are in
force:

```bash
scry --theme ~/themes/mine.css         # a theme file, watched as you edit it
scry --font "SF Mono" --size 14
scry --config ~/other-config           # another config file
scry -- vim                            # run a program instead of the shell
scry --capture out.png                 # draw a frame to a PNG and quit
```

Others: `--columns`, `--rows`, `--glow`, `--glow-decay`, `--min-contrast`,
`--pixelize`, `--pixel-scale`, `--bdf`, `--sprite-scale`, `--tab-font`,
`--tab-font-size`, `--tab-detail-font-size`, `--appearance` and
`--no-watch`. Inside the app bundle the executable is `Scry.app/Contents/MacOS/scry`.

`--capture` photographs the window through the renderer itself, so it
needs no screen-recording permission.

## Fonts and prompt symbols

Prompt themes draw their icons from private-use codepoints, supplied by a
symbol font you installed -- a Nerd Font, a Powerline font. Scry keeps the
theme's font as the primary one and finds each such codepoint in whichever
installed font draws it best, fixed-pitch fonts first, so a prompt's icons
work whatever font the theme chose. Powerline separators and box-drawing
characters are drawn rather than taken from a font, so they meet exactly at
any size.

Emoji are drawn in colour. Pixel-art and BDF fonts draw at whole multiples
of their size, so pixels stay square ([themes.md](themes.md#pixel-art)).
