# Scry for Windows, in Blood

An experiment: Scry for Windows, written in
[Blood](https://github.com/anomalyco/blood). It is separate from the C++
preview in `windows/` and shares no code with it.

The terminal is Blood's own: `ui.terminal` draws the panes, `vt` keeps the
terminal's state and `pty` runs the shells through ConPTY. It does not use
libghostty-vt, so a terminal bug here is not one the Mac app has, and the
other way round.

Blood is an early pre-alpha and calls its Windows support experimental. The
manifest pins the version; expect a newer one to need changes here.

## Build

Windows x64, with Visual Studio's C++ Build Tools and a Windows SDK.

1. `windows-blood\toolchain.ps1`, which needs Python 3.14. It downloads the
   Blood and LLVM that `scripts/versions.sh` pins, about 400 MB, checks their
   SHA-256 and unpacks them in `build\blood-toolchain`.
2. `windows-blood\build.ps1 -Run`

Nothing is installed and `PATH` does not change. The first build downloads
Blood's packages, verified against `package.lock`, into the cache Blood keeps in
`%LOCALAPPDATA%\blood`: it refuses one inside a checkout. The icon is made from the
website's.

To move to another Blood, change both pins, `toolchain` in `package.blood`,
then run `blood pkg lock` here with the environment `build.ps1` sets.

The build puts `Scry.exe`, `scry-ctl.exe`, `scry-status.exe`, `themes\` and
`agents\` in `build\windows-blood`. Keep them together: Scry looks for the
others beside itself.

## Compared with the Mac app

| | Windows |
|---|---|
| Tabs at the left, top or bottom; any number of splits; zoom, swap, drag dividers | Yes |
| Dragging tabs, panes and panel sections to move them | Yes |
| Several windows, with tabs moved between them and out to new ones | Yes |
| Session, layout and scrollback restored, after a crash too; agents offered for resuming | Yes |
| Agent status, subagents, tab lights, creatures, trail, alerts, activity card, recaps | Yes |
| Desktop notifications, progress bars, tooltips, a drop-down terminal | Yes; the number waiting for you is in the window's title, not on its icon |
| Marks on files that two agents are both changing | Yes |
| Command palette, right-click menus, settings window, welcome, hotkey, dark and light | Yes |
| Panel and dashboard: changes and their map, files, worktrees, CI, servers, containers, history, scheduled jobs | Yes, in a folder outside Git too; a file cannot be dragged out to another program; CI is untested with a signed-in `gh`, and containers with a real Docker |
| Editor pane | Yes |
| Scheduled jobs, approved before they run | Yes; tested with a stand-in for the agent, not a real one |
| Companion panes | Yes; Command Prompt does not say how a command ended, so those have no exit code |
| `scry-ctl`, and hooks for Claude Code and OpenCode | Yes; the OpenCode plugin is untested here |
| Themes: tab bar, badges, rings, sprites, glow, pixel mode, rules, fonts, symbols | Yes, but for the few rules under [Limits](#limits) |
| Updates | Yes, in a release. None has been made yet: see [Releases](#releases) |
| Secure keyboard entry | No: Windows has nothing like it |

## Keys

Ctrl+Shift+P lists every command with its keys. The ones worth knowing:

| Keys | |
|---|---|
| Ctrl+Shift+P | Commands |
| Ctrl+Shift+T, Ctrl+Shift+N | New PowerShell tab, new Command Prompt tab |
| Ctrl+Shift+D, Ctrl+Shift+S | Split to the right, split down |
| Ctrl+Shift+E, Ctrl+Alt+arrows | Next pane, the pane that way |
| Ctrl+Alt+Shift+arrows, Ctrl+Shift+Z | Move the pane, give it the whole window |
| Ctrl+Shift+W | Close the pane |
| Ctrl+Tab, Ctrl+Shift+Tab, Ctrl+1–9 | Move between tabs |
| Ctrl+Shift+U | Go to the next pane waiting for you |
| Ctrl+Shift+B, Ctrl+Shift+G | Side panel, changes |
| Ctrl+Alt+Shift+B | Dashboard |
| Ctrl+Shift+O | Open a file of the repository in the editor |
| Ctrl+Shift+I | What the tab's agents are doing |
| Ctrl+Alt+Shift+I | Expand or fold the tab |
| Ctrl+Shift+Up, Ctrl+Shift+Down | Previous and next prompt |
| Ctrl+Shift+C, Ctrl+Shift+V, Ctrl+Shift+F | Copy, paste, find |
| Ctrl+Shift+K | Next theme |
| Ctrl+plus, Ctrl+minus, Ctrl+0 | Text size |
| Ctrl+comma | Settings |
| Ctrl+click | Open a link |

Right-click a file, worktree, build, server, container, scheduled job, one of its
runs, a pane's header or the editor for what else can be done with it. Over a
shell the right button belongs to the program in it, as on the Mac.

A web or mail link opens in its own program. A file opens in Scry's editor, or
with `file-links = system` is selected in the Explorer. It is never run, since a
program chose the text. A path is looked up from the pane's folder; one on
another machine is ignored.

A changed file or a commit clicked in the panel opens in Git's pager, in a pane
beside yours, or below it when yours is narrow. `q` closes it.

## Windows

Every window belongs to one Scry, so a tab can go to another with its shells
still running: drag it there, or onto the desktop for a window of its own, or use
"Move tab to a new window" and "Move tab to the next window". Opening Scry again
opens a window in the one that is running. They all come back at the next start.

## Settings

`%APPDATA%\Scry\config`, `key = value` lines with the Mac app's names. A change
applies as you save it, and one made in the settings window is written back. The
palette's "Open the settings file" makes the file if there is none, listing the
main keys. The Mac's `secure-keyboard-entry` is accepted and does nothing. A line Scry cannot read is named in the window.

Worth knowing on Windows:

| Key | |
|---|---|
| `shell` | `powershell` or `cmd`: what new tabs and splits run |
| `shell-integration` | Have the shell report its folder and exit code at each prompt, and PowerShell keep its place when a pane's width changes. On by default; no file of yours is changed. `scry-ctl split -- COMMAND` needs it |
| `appearance` | `dark`, `light` or `system` |
| `scheduled-jobs` | `true` runs agents on a schedule. Off by default |
| `update-checks` | `true` looks for a new version once a day, with Windows' own `curl`. Off by default |
| `control` | Who may use `scry-ctl`: `panes`, `all` for any of your programs, or `off`. From the next start |
| `companion-withhold`, `companion-secret-file` | A command whose output, or a file whose contents, a companion pane keeps back. Repeat the line for more; one that begins with `-` turns a built-in rule off |
| `quick-terminal-hotkey` | Such as `ctrl+grave`: drops a terminal from the top of the screen, whatever you are in. Again, or a click elsewhere, puts it away |
| `tab-bar-width` | Unset, the theme decides |
| `desktop-notifications` | `false` keeps Windows' own notifications quiet |

Your own themes go in `%APPDATA%\Scry\themes`, as in `docs/themes.md`.

With CI on and no `gh` signed in, a public repository's builds are asked of
GitHub without an account, as on the Mac.

The tabs are kept in `%LOCALAPPDATA%\Scry\session.json`, and what the panes
showed in `scrollback\` beside it; `restore-scrollback = false` stops the
second. Both are written as Scry runs: a quiet pane within about ten seconds, one that
keeps printing once a minute. What was there before is above the new prompt, under
a line that says when it is from. Only the first plain window keeps them; one opened with a command or
`--dir` does not. If Scry stops twice while reopening a session, it starts afresh
and keeps that one in `session-set-aside`. Edits not yet saved are kept in `drafts\` while the editor has
them, and come back if Windows closes Scry. Set `SCRY_HOME` to a folder to keep all of it there instead.

An agent that was running is not started again by itself: the command that
resumes it is typed at the prompt for you to run. `resume-agents` changes that.
Claude Code's own record of what it runs, in `.claude\sessions`, says which
conversation that is, with no hooks. Codex and pi open their own list.

## The side panel and agents

The panel opens by itself while an agent runs in the tab, and closes when it goes.
Closed by hand, it stays closed until that agent leaves. `changes-panel = manual`
turns that off.

- **It follows the agent's own folder**, which after `cd project; claude` is not
  the one the shell last named.
- **Files light as they are written**, in the agent's colour, from Windows' own
  notices of a folder's changes.
- **Outside Git** it says "not in Git" and shows what has been written since the
  agent came. Nothing says what a file held before, so one that was there already has
  no counts of lines. `node_modules`, `dist` and the like, and what a `.gitignore`
  names plainly, stay quiet.

## Agent status

A tab shows the most urgent of its panes. Without any setting up, that comes
from OSC 7501 reports, or from the titles and notifications in `docs/agents.md`.
For exact status, subagents and which files an agent wrote:

- **Claude Code:** merge `agents\claude-hooks.json` into
  `%USERPROFILE%\.claude\settings.json`. It is the Mac's file, unchanged.
- **OpenCode:** copy `agents\opencode-scry.js` into
  `%USERPROFILE%\.config\opencode\plugin\`.

Both call `scry-status`, which is on `PATH` in Scry's panes. Elsewhere the hooks
fail to find it, and the agent carries on.

## Scheduled jobs

With `scheduled-jobs = true`, each `.md` file in `%APPDATA%\Scry\jobs` is a job, in
the format of `docs/explainers/scheduled-jobs.md`. Jobs run only while Scry is
open. One that was written or changed outside Scry waits until you approve it. A
removed job goes to the Recycle Bin.

## Companion panes

"New companion pane" opens a pane for your own commands that the agents in the
tab can read with `scry-ctl companion`, and cannot type into. What looks secret is
blanked, commands that look private are withheld whole, and one typed with a
leading space is never shared. The filter knows common forms, not every secret.
It shares nothing while an agent runs in the pane, and the square on the tab
lights when the pane is read. In Command Prompt the line you typed is read from
the screen, so one still on it when the pane changes width is withheld.

## Control from a pane

`scry-ctl` works as on the Mac: `scry-ctl help` lists it. It speaks to Scry over
a named pipe that only your own account can open, and only from this PC. Scry
answers only a program that has the token of one of its panes, which every
program started in a pane inherits. `control = off`, from the next start, turns
all of it off, and the hooks' reports with it. `control = all` lets any program
of yours ask, by leaving the pipe's name and a token in
`%LOCALAPPDATA%\Scry\control` while Scry runs.

## Looking at it without a window

    Scry.exe --drive steps.txt

plays typing, clicks and waits into a real Scry with no window, and saves
pictures of it; `drive.blood` lists the steps. Use it with `SCRY_HOME`. Its shells
keep nothing in your PowerShell history; to test in a real window, set
`SCRY_TESTING=1` for the same. For one
picture,

    Scry.exe --shot out.png --run "git status" --split "git log --oneline"

runs the commands in real shells and saves what the window would show.
`--below`, `--cmd`, `--cmd-run`, `--dir`, `--theme NAME`, `--light`,
`--tabs top|bottom|left`, `--panel`, `--unfold`, `--width` and `--wait <ms>` go
with it.

## Releases

A build from a checkout can tell you of a newer version. Only a release replaces
itself, and only when you say so, twice: to download, and to restart. It asks
GitHub's latest release for `scry-windows-update.txt`, a line naming the version,
the zip and its SHA-256, and a line signing that. Nothing is unpacked unless the
public key in the release's `updates` file made the signature and the zip is the
one it names. The new files then change places with the old once Scry has closed;
if any will not move, all go back. Scry must be in a folder you may change, such
as `%LOCALAPPDATA%\Programs\Scry`.

To make one:

1. Once, `release.ps1 -NewKey PATH`. That file is a secret, and copies already out
   refuse any other key: keep it out of the project, with a copy somewhere safe.
2. Raise `VERSION` in `adjusting.blood`, which is what copies compare.
3. `release.ps1 -Key PATH -Notes "What changed"`, with `-Certificate THUMBPRINT` to
   sign the programs too. Without that Windows warns whoever opens them.
4. Attach both files in `build\windows-release` to the GitHub release, which must
   be the latest, and tagged `v` and the version.

To try an update, give it a key made for that, `-Version`, `-Out`, and a `-Feed`
and `-Download` on `http://127.0.0.1:PORT`, the one address allowed without https.

## Nightlies

`release.ps1 -Nightly` makes one in `build\windows-nightly`, with no key. The
`windows-nightly` workflow does the same on GitHub for each change here and, once it
is on `main`, every night; the result is the run's `Scry-nightly-windows`
artifact, which GitHub gives to anyone signed in. `try-package.ps1` runs it first,
with no window.

A nightly is called Scry Nightly in its title and names its commit in "About". It
can run beside a release: its settings, tabs and jobs are in folders called
`Scry-nightly`. Its first start copies the release's settings, but for the
drop-down terminal's key, and it offers that one's themes too. It never updates
itself: unpack a newer one over it. `scry-ctl` in a program outside its panes
reaches the release, not the nightly.

## Limits

- Output is polled, every 4 ms while busy and 30 ms at rest, because the
  console's pipe cannot be waited on.
- These theme rules do nothing here: `color` of `search`, `font-family` of
  `tab-detail`, and `pixel-text` of `tabbar`.
- Windows writes a pane's screen out again when its width changes, and does not
  say which of it was a prompt. Scry remembers that for lines of plain ASCII; on
  others a theme's prompt colours can be wrong until the screen is cleared.
- Flags of countries are drawn as letters: Windows' emoji font has no pictures of
  them.
- After a pane's width changes, a half-typed PowerShell command that holds more
  than plain ASCII, or runs over several lines, can still be drawn out of place.
  It runs as typed.
- The program is not signed, unless `release.ps1` is given a certificate.
