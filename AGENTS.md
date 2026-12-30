# Agents

Scry is a macOS terminal in Swift 6, on libghostty-vt, with its own Metal
renderer. [CLAUDE.md](CLAUDE.md) is the handbook for every agent, whatever
its name says. It is long, so read it in parts: "Build", "Layout" and
"Conventions" first, then the "Working with …" section for each thing you
change. Each rule there is there because breaking it caused a bug.

## Build and check

```bash
./scripts/bootstrap.sh                          # once: pinned Zig, libghostty-vt
swift build                                     # a warning counts as a failure
swift test --no-parallel
swift format lint --strict -r Sources Tests Package.swift
scripts/bench.sh --compare                      # frame path, theme loader, renderer creation
```

In Claude Code, hooks in `.claude/settings.json` format each edit and build,
lint and test before a turn ends. In any other agent nothing does: run the
commands above yourself before you say you are done.

To look at a change, `swift run scry --capture shot.png` draws the window to
a file, with no Screen Recording permission.

## Never

- Edit `vendor/ghostty`, or install Zig: both are pinned in
  `scripts/versions.sh`.
- Import `GhosttyVt` outside `Sources/TTYVT`, or AppKit outside
  `Sources/TTYApp` and `Sources/scry`.
- Echo typed input into the terminal: it goes to the pty, and the program
  decides what shows.
- Make the frame loop, a timer or a poll run while nothing changes.
- Show program text outside the grid without `Untrusted.text`.
- Bring in code under the GPL.

## Where to read

| Changing | In CLAUDE.md, "Working with …" | Code |
| --- | --- | --- |
| Terminal state, keys, modes | libghostty-vt; the window | `TTYVT`, `TTYSession` |
| Processes, the tty | ptys on macOS | `TTYPty`, `CTTYPty` |
| Drawing, fonts | the renderer; glyph providers | `TTYRender` |
| Splits, tabs | panes; tabs | `TTYPanes`, `TTYApp` |
| Agent state, notices, recaps | attention; agents; recaps | `TTYAttention` |
| Themes, sprites | themes; stylesheets; sprites; ornaments; icons | `TTYTheme`, `themes`, `scripts/sprites` |
| The side panel | the changes panel; the panel's tree; history; worktrees; the side panel's integrations | `TTYChanges`, `TTYIntegrations` |
| The editor | the editor | `TTYEditor` |
| Settings | settings | `TTYConfig`, `scry/Effective.swift` |
| `scry-ctl` | the control socket; companions | `TTYControl`, `scry-ctl` |
| Scheduled jobs | scheduled jobs | `TTYSchedule` |
| The website | [site/CLAUDE.md](site/CLAUDE.md) | `site` |

Each feature also has a note in [docs/explainers](docs/explainers/README.md).

## With the change

- Tests through the public API, which wait for output rather than sleep.
- The explainer, `docs/guide.md` for a setting or shortcut, and
  `CHANGELOG.md` for anything a user would notice.
- Commit only what you changed, by path: other agents may share the checkout.
