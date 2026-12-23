# Driving the terminal from outside: scry-ctl

**What:** a command an agent or a script runs to work the terminal it is
in. `scry-ctl split right -- npm test` opens a pane beside it running
the tests and prints the pane's id; `read --pane 4` returns what that pane
shows; `send --pane 4 --enter …` types into it; `list`, `tab`, `focus`,
`close` do what they say. Focus stays where it was, so the user keeps
typing to the agent while its work appears beside it.

**The wire.** The app listens on a Unix socket, one per running app,
`control-<pid>.sock` in the user's private temporary folder. One request
per connection, a line of JSON each way:

```
scry-ctl ──{"command":"split","pane":"3","run":"npm test"}──▶ app
            ◀─{"ok":true,"pane":"7"}──────────────────────────
```

Every pane is told the socket and its own id (`SCRY_SOCKET`,
`SCRY_PANE_ID`), and the folder holding `scry-ctl` is put on the end
of its PATH. So inside a pane the tool reaches the right app, "this pane"
is the default target, and nothing needs installing. Pane ids are numbers
never reused while the app runs, so a script holding a stale id gets an
error, not someone else's pane.

**Who may use it.** Anything that can connect could type into any pane --
run commands in it -- so by default only programs running in the app's own
panes may. The socket itself says who connected (`LOCAL_PEERPID`, from the
kernel, not from the request), and the app walks that process's parents
looking for one of its panes' shells: an agent's subprocess's subprocess
qualifies, a script started from another terminal does not.
`control = all` allows any program of the user's; `control = off` keeps the
socket closed. The socket file is 0600 in a 0700 folder either way.

**Running a command in a new pane** is typing it into the new shell, as a
person would, so when it exits the shell stays and its output can still be
read. It is typed once the shell has drawn its prompt: sent sooner, the
tty echoes it ahead of the line editor and it shows twice. Several words
after `--` are quoted one by one, so an argument with a space stays whole;
a single argument is a command line already and goes in as written, so
`-- 'npm i && npm run dev'` means the `&&`. An agent's first try quoted
exactly that into one word, and the shell looked for a file by that name.

The command the *app* is launched with (`scry -- claude`) runs in the
first pane only; later panes get the shell. Given to every pane, it made
an agent that split a pane start itself again in the split, which split
again -- a dozen Claude sessions before anyone noticed.

**A companion pane** is the exception: `send`, `close` and `read` refuse
it, and its commands are read with `companion`, filtered, from the asking
program's own tab ([companion.md](companion.md)). `list` leaves out its
title and program, which would name the command it is running.

**`wrote`** is how an agent's edit hook says which file it just changed, so
two agents in one checkout can be told apart ([worktrees.md](worktrees.md)).
It names no pane: the pane is the one the socket's peer runs in, so a
program can speak only for itself. `list --json` gives each pane's
checkout, worktree and branch, and the files another agent has changed too.

**Reading** uses libghostty-vt's formatter in plain-text mode: the active
screen and its scrollback, wrapped lines joined -- the words an agent
wants, without the colours.

**Where:** `TTYControl` (messages, socket client and server, process
ancestry -- Foundation only, which is all the tool links),
`Sources/scry-ctl`, `scry/ControlCommands.swift`;
`scripts/agents/skills/scry/SKILL.md` teaches Claude Code to use it.

**Gotchas**
- A request is checked before it is used, whoever is allowed to send one:
  `read` with a negative count ended the app, and now reads nothing
  (`ControlRequest.selection`).
- zsh has a builtin called `ttyctl`, which is why the tool is not called
  that.
- A killed app leaves its socket file; `find` skips sockets whose process
  is gone, and the next app to start removes them.
- A client can hang up before its answer, and a write to it then raises
  SIGPIPE, which ends the app. `SO_NOSIGPIPE` goes on the listener, which
  connections inherit it from: set on a connection whose client has gone,
  it fails with EINVAL.
- `control` is read on each request, but the socket opens only at launch:
  turning it on from `off` needs a restart.
