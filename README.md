<p align="center">
  <picture>
    <source media="(prefers-color-scheme: light)" srcset="site/public/icon-day.png">
    <img src="site/public/icon.png" width="128" alt="">
  </picture>
</p>

<h1 align="center">Scry</h1>

<p align="center">
  <b>A visual terminal for agentic work.</b>
</p>

<p align="center">
  <a href="https://scryterm.com">Website</a> ·
  <a href="../../releases">Download</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="https://scryterm.com/vision">Vision</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

> [!NOTE]
> **Scry is in beta.** It is good enough to work in every day, with rough
> edges still to find. Things will change, and some will break; please
> [open an issue](../../issues) when they do.

![A Scry window: a sidebar of tabs, each one line with a state mark; an agent working beside a test run; and the side panel lighting the files the agent is writing, its history as a pixel skyline, and the uncommitted changes as a map.](site/public/images/window.webp)

Agents edit dozens of files while you wait, in several sessions at once.
You stop knowing where anything changed, and which session is waiting on
you. Scry keeps both in view, so you read less and keep your place.

It runs Claude Code, Codex, pi, OpenCode or anything else as it runs today: no
plugin, no wrapper, nothing to configure. Underneath, it is a real terminal,
built on **libghostty-vt**, the terminal emulator extracted from
[Ghostty](https://ghostty.org), and drawn by its own Metal renderer.

<p align="center">
  <a href="https://scryterm.com/#film"><img src="docs/images/film.webp" width="100%" alt="Watch the film: Scry's window seen inside a crystal ball, with a play button over it."></a>
  <br>
  <sub><a href="https://scryterm.com/#film">Watch the film</a>, 56 seconds, with music and a choir.</sub>
</p>

## See where the changes are happening

![The dashboard: the file tree with the agent's new file lit, the history skyline and its commits, and a treemap of the uncommitted changes.](site/public/images/dashboard.webp)

- **The tree lights up as they write.** Each file glows in its agent's
  colour, with a line down the folders to where it is working. Two agents
  in one repository get two colours.
- **The map sizes every change**, so a 300-line rewrite stands out from a
  typo.
- **History reads at a glance**: a skyline of commit sizes, the branches,
  and which commits an agent co-wrote. Click one to see the lines it wrote.
- **No setup.** It reads the repository, not the agent, so it works for
  every harness.

## Know which session needs you

Every tab is one line with a mark for its state, in the same colours
everywhere: the tab, the pane's edge, the notification.

| | |
| --- | --- |
| **Working** | a command or an agent's turn is running |
| **Waiting** | it needs a yes or an answer |
| **Done** | it finished while you looked away |
| **Failed** | it exited with an error |

![A tab's activity card: the agent's task marked Working, its folder and branch, and a line per pane, with the agent's subagents beneath it.](site/public/images/activity.webp)

- **In words when you ask.** Hover a tab or press ⌘I for what each pane is
  doing, subagents included.
- **A recap when you come back**: the turns, files and commands you missed,
  gone at your first key.
- **A notification** when a pane needs you and you are looking elsewhere;
  ⇧⌘U jumps to it.
- **Quiet otherwise.** Nothing moves, glows or ticks unless something is
  happening.

## Touch up what it changed

![A README the agent edited, open formatted in a split beside the agent, with its new section tinted as a change.](site/public/images/editor.webp)

⌘-click a path an agent prints and the file opens in a split beside it,
with its changes tinted. Markdown opens formatted and edits as it reads. The
file on disk always wins: when the agent writes to it, the editor reloads,
or asks first if you have edits of your own.

## Everything else the project is doing

The side panel (⌘B) is found, not configured. A section with nothing to say
is not drawn, and a folded one stops asking.

- **CI**: the build for the commit you are on, from GitHub or GitLab, using
  your `gh` or `glab` login, with a notice when it fails.
- **Running**: the ports your panes serve, a click (⇧⌘O) from the browser.
- **Containers**: what Docker, OrbStack, Colima or Podman is running, with
  logs and a shell a click away.
- **The dashboard**: the whole panel laid out wide, in a tab of its own
  (⌥⌘B).
- **`scry-ctl`** lets an agent open a pane beside itself, run a dev server
  there and read it back, without blocking its own shell.

## A real terminal first

- Splits, tabs and windows; a command palette (⇧⌘P); search through the
  scrollback (⌘F); ⌘-click links; a quick terminal on a global hotkey.
- Windows, tabs, splits, directories and scrollback come back after a
  restart.
- Input methods, dead keys and dictation; the Kitty keyboard protocol;
  synchronized output; zsh and bash integration without editing your dotfiles.
- A deep scrollback, compressed while the pane is quiet.
- An idle window costs nothing: frames are drawn only when something
  changed.

- Themes are stylesheets that restyle the whole window, not just the
  palette, and reload as you save ([docs/themes.md](docs/themes.md)).

## Install

Scry needs **macOS 14 or later on Apple Silicon**.

**Download** the latest `Scry-<version>.zip` from
[Releases](../../releases) and check it before you open it. Each release
lists its SHA-256; compare it with the hash of your download:

```bash
shasum -a 256 ~/Downloads/Scry-<version>.zip
```

Unzip the file and move `Scry.app` to Applications.

Betas are signed ad hoc and not notarized by Apple, so macOS blocks the
first launch with a warning that it cannot check the app for malware. To
open it anyway:

1. Double-click `Scry.app` and dismiss the warning.
2. Open **System Settings → Privacy & Security**, scroll to the message
   about Scry, and click **Open Anyway**. Confirm with your password or
   Touch ID.

Or remove the download quarantine flag in Terminal, which skips the
warning for this copy:

```bash
xattr -dr com.apple.quarantine /Applications/Scry.app
```

Only do either for a zip whose hash matches the release. Scry's source is
in this repository, so you can also [build it](#install) yourself.

**Or build it**, with Xcode 26. The pinned Zig toolchain and libghostty-vt
source are fetched for you, so nothing else needs installing:

```bash
git clone https://github.com/antwiz/scryterm.git
cd scryterm
./scripts/bootstrap.sh
./scripts/bundle-app.sh --install    # builds Scry.app into ~/Applications
```

[docs/building.md](docs/building.md) has the details.

## Getting started

Open a tab and start your agent the way you always do: Scry follows its
turns from what it already tells the terminal. For exact states, down to
each subagent, an agent can report them through hooks;
[docs/agents.md](docs/agents.md) has the setup for each.

| | |
| --- | --- |
| ⌘T, ⌘D, ⇧⌘D | new tab, split right, split down |
| ⌘B | the side panel |
| ⌘I | what a tab is doing |
| ⇧⌘U | jump to the pane that needs you |
| ⇧⌘P | every command, by name |
| ⌘, | settings |

Settings live in `~/.config/scry/config`, a plain file of `key = value`
lines, and the settings window edits the same file. A hand edit applies
the moment you save it:

```ini
theme = cozy
font-size = 14
quick-terminal-hotkey = ctrl+grave       # a terminal from the top of the screen
theme-rule = host prod-* -> red-alert    # a red pane while on production
```

## Documentation

| | |
| --- | --- |
| [Guide](docs/guide.md) | everything Scry does, every shortcut and every setting |
| [Coding agents](docs/agents.md) | what each agent tells a terminal, hooks, and `scry-ctl` |
| [Themes](docs/themes.md) | writing a theme: palette, chrome, particles, sprites, ornaments |
| [Explainers](docs/explainers/README.md) | how each feature works, one short note each |
| [The stack](docs/stack.md) | each layer from the tty to the GPU, and what it costs |
| [Development](docs/development.md) | the tools, the renderer, benchmarks and the source layout |
| [Building](docs/building.md) | the toolchain, the libghostty-vt build and moving its pin |

## Status

Scry is a beta: version 0.1, used daily by its author, and still moving.
[CHANGELOG.md](CHANGELOG.md) says what each version brought, and
[SECURITY.md](SECURITY.md) what each integration reads and sends.

## Contributions welcome

Scry is open source, and it will stay open source: under the MIT License,
built in the open, every release built from its tagged source.

Bug reports, theme ideas and pull requests are all welcome.
[CONTRIBUTING.md](CONTRIBUTING.md)
says how to build, test and send a change; an issue is the place to start
if you are not sure where something belongs.

## License

Copyright © 2026 Anant Joshi.

Scry is released under the [MIT License](LICENSE): use it, change it and
share it, as long as the copyright and license notice stay with it. It
comes with no warranty.

It includes libghostty-vt and the libraries it links, under their own
licenses; see
[THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), which the app also
carries. Contributions come in under the same license
([CONTRIBUTING.md](CONTRIBUTING.md)).

The license covers the code, not the name. "Scry" and its icon identify
this project: a fork is welcome to the code under the MIT License, but
should go by its own name and icon, so nobody mistakes it for this one.
