# Coding agents

An agent runs as one long command, so to a terminal that only knows about
commands, a Claude Code session is "working" from the moment it starts to
the moment you quit it. What you want to know is different: is it working,
is it waiting on you, or has it replied? Scry reads that from the
agent itself, and the sprites, badges and rings act it out.

## What each agent tells a terminal

Checked against each agent's own code (Claude Code 2.1.289, Codex's
`terminal_title.rs`, pi 1.8.0), not its documentation:

| Agent | Working | Waiting on you | Replied |
| --- | --- | --- | --- |
| Claude Code | title `◐ task` / `◑ task`, alternating | title `✳ task`; a notification, *if it was told how* | title `✳ task` |
| Codex | title starts with a braille spinner `⠋ project` | title `[ ! ] Action Required` | title drops back to `project` |
| OpenCode | nothing (its title is fixed for a session) | nothing | nothing |
| pi | OSC 7501 `state=working:app=pi`, also while it compacts | `state=blocked` with a kind, while a dialog waits | `state=done`, or `error` with its message |
| anything, with hooks | OSC 7501 `state=working` | `state=blocked` | `state=done` |

Claude Code sends desktop notifications and OSC 9;4 progress only to
terminals it recognises by `TERM_PROGRAM` (iTerm2, kitty, Ghostty, Apple
Terminal), and Scry is honest about its name, so by default it gets
neither. Its title is the one channel every terminal receives. The title
alone cannot tell "waiting on a permission dialog" from "replied" -- both
show `✳` -- which is what a notification or a hook settles.

## How Scry reads it

Every pane's title is read on the same one-second beat that refreshes tab
titles. The first sign of an agent starts tracking one for that pane, and
from then on its turn outranks "a command is running":

- **Working** -- a spinner in the title, or `state=working`.
- **Waiting** -- `[ ! ] Action Required`, `state=blocked`, or a bell or
  notification *while a turn is running* (Claude's permission prompt). A
  wait known only from a notification ends when you type into the pane.
- **Replied** -- the spinner stops with no notification, or `state=done`.
  It stays the user's move until the next turn starts. A reply in a pane
  you were not looking at marks it finished, the hollow badge.
- **Gone** -- the command ends, the shell draws a prompt, or the title
  becomes something no agent shows.

An agent that reports itself over OSC 7501 is believed over its title: a
report is exact and a title is a convention.

## What the sprites do with it

| Turn | Mood | Cozy theme, for example |
| --- | --- | --- |
| ready | idle | the calico dozes, the kitten sits by its yarn |
| working | working | the calico kneads; the kitten chases its yarn |
| waiting | waiting | the calico beckons like a maneki-neko; the kitten meows |
| replied | done | hearts and petals |
| error | failed | rain cloud, tangled yarn |

Where the window's sprite stands says *which* pane: it keeps to the pane
whose state it is acting out -- the one waiting on you, else the one
working, else the focused one -- and runs over, in its working animation,
when that changes. It paces only while there is work; otherwise it sits at
its spot in that pane, so a sprite that meows at you is under the pane that
wants you.

Click a sprite and it says something about the agent: every shipped cast
has lines naming `{agent}` ("Claude replied. Your move.") and `{elapsed}`,
which for an agent is how long its turn has been where it is.

## Setting up

**Claude Code** works with nothing set up: working and replied come from
its title. For waiting, either:

- tell it how to notify: set `preferredNotifChannel` to `iterm2` (OSC 9)
  or `terminal_bell` in `/config`, and its permission prompts arrive as
  notifications Scry reads; or
- install the hooks, which report every state exactly:

  ```sh
  ln -s "$PWD/scripts/agents/scry-status" ~/.local/bin/
  claude --settings scripts/agents/claude-hooks.json
  ```

  or merge `scripts/agents/claude-hooks.json` into `~/.claude/settings.json`.

  The hooks also report each subagent while it runs (`SubagentStart`,
  `SubagentStop`), and its tab lists them under its name. And they report
  each file Claude edits (`scry-status wrote`), which is what lets Scry
  tell two agents apart when both are working in one checkout.

**Codex** needs nothing: its title says all three. Do not point its
`notify` setting at `scry-status` -- it fires only at the end of a turn,
and an agent that reports anything is believed over its title, so the
spinner would never be read again.

**pi** needs nothing: it asks the terminal whether it takes program
status reports (`OSC 7501 ; ?`), Scry answers through libghostty-vt, and
pi reports every state itself. `PI_PROGRAM_STATUS=0` turns its reports
off, and `=1` sends them without asking. Run against pi 1.8.0 in Scry:
the tab followed its turns, working and then replied, and the files it
wrote lit in its colour.

**OpenCode** needs the plugin: copy `scripts/agents/opencode-scry.js`
into `~/.config/opencode/plugin/`. It is written against OpenCode's
documented plugin events and has not yet been run against OpenCode itself.

**Anything else** can report through `scripts/agents/scry-status <state>
[kind] [app] [message]`, which writes OSC 7501 to the controlling terminal.
Hooks run with their output captured, so it writes to `/dev/tty` -- and
never fails, since a failing hook can block the agent it reports on.
`scry-status subagent <start|stop> [app]` reads a hook's JSON on standard
input (`agent_id`, `agent_type`) and reports the subagent as a record
beneath the agent's own, `id=agents/<id>`, titled with its type, and
clears it when it stops. Another agent's subagents can be reported the
same way, as long as each has a stable id.

## Two agents, one repository

Each pane's directory bar names the worktree it is in, and shows a square
for every other agent in the same checkout. Once two agents have changed
the same file the mark turns amber, with how many files, and stays until
the file is committed; a click goes to it. The side panel's Worktrees
section lists every checkout and who is in it.

Who changed a file is exact for an agent that reports its edits: Claude
Code and OpenCode with the hooks and plugin above, or any agent that runs
`scry-ctl wrote <file>` after an edit. Without that, Scry can tell only
while one agent at a time is working, and two at once show as sharing the
checkout and no more. An edit made by a shell command is not reported.

Scry makes no worktrees itself. Ask the agent for one, or start it in one
(`claude --worktree`); the bar follows it there.

## After a restart

Scry reopens a pane where an agent was running with the command that resumes
its conversation at the prompt. Claude Code's opens the conversation itself;
Codex's and pi's open their list to pick from. OpenCode and Gemini CLI get
nothing yet. How each is found is in
[explainers/session-restore.md](explainers/session-restore.md).

## Letting an agent drive the terminal

`scry-ctl` opens panes and tabs, runs commands in them, types into them
and reads them back, so an agent can start a dev server or a test watcher
beside itself, where you can see it, and check on it without blocking its
own shell:

```sh
pane=$(scry-ctl split right -- npm run dev)
scry-ctl read --pane "$pane" --lines 20
scry-ctl wait --pane "$pane"     # until its command ends or its agent stops
```

And it reads what you ran yourself, in the tab's companion pane
(**Panes › New Companion Pane**), filtered for secrets:

```sh
scry-ctl companion --failed      # the last command that failed, with its output
scry-ctl companion --count 3     # the last three
```

It is on PATH in every pane. To teach Claude Code to use it, install the
skill:

```sh
cp -R scripts/agents/skills/scry ~/.claude/skills/
```

Only programs running in Scry's panes may use it -- an agent, the
commands an agent runs -- unless `control = all`; `control = off` turns it
off. How it works is in [explainers/control.md](explainers/control.md).
