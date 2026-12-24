---
name: scry
description: Open panes and tabs in the Scry terminal you are running in, run commands in them, type into them and read what they show, and read the commands the user ran in their companion pane. Use when running inside Scry (SCRY_PANE_ID is set) and a long-running process -- a dev server, a test watcher, a build, logs -- should run beside you where the user can see it, instead of blocking your own shell; or when the user mentions something they ran, a failure they saw, or their companion pane.
---

# Driving Scry

You are in a Scry pane when `SCRY_PANE_ID` is set. `scry-ctl`
is on PATH there and talks to the terminal you are in.

## Run something beside you

```bash
pane=$(scry-ctl split right -- npm run dev)   # or: split down
pane=$(scry-ctl split right -- './build.sh && ./serve.sh')
```

The command is typed into a new shell in a new pane, in your directory,
and the pane's id is printed. Focus stays where it was: the user keeps
typing to you. When the command exits the pane's shell stays, so its output
can still be read. Several words after `--` are quoted one by one; a
single quoted argument is typed as a whole command line, so `&&`, `;`
and pipes work there. Use `tab` instead of `split` for something the user need
not watch: it opens behind the current tab.

## Read what a pane shows

```bash
scry-ctl read --pane "$pane" --lines 40    # the last 40 lines
scry-ctl read --pane "$pane" --all         # all of its scrollback
```

Plain text, wrapped lines joined.

## Wait for a pane

```bash
scry-ctl wait --pane "$pane" --timeout 100
```

Returns when the pane's command ends, or its agent finishes a turn or needs
someone, and prints how with the exit status if known: `done 0`, `failed 2`,
`waiting`, `idle`. It exits 0 for done and idle, 1 for failed, 3 for waiting
and 4 if the time ran out, so ask again then. A 2 means it could not wait:
the pane is gone, say. Keep `--timeout` under your own
shell's limit. After `split`, `tab` or `send --enter` it waits for what you
just asked for, not what ran before.

A server never ends. For one, look for the line that says it is ready:

```bash
until scry-ctl read --pane "$pane" --lines 20 | grep -q "ready on"; do sleep 1; done
```

## Read what the user ran

The user may keep a companion pane in your tab: their own terminal, beside
you. When they say they ran something, saw a failure, or "check the
companion", read it rather than asking them to paste:

```bash
scry-ctl companion --last          # the last command, its exit code and output
scry-ctl companion --failed        # the last one that failed
scry-ctl companion --count 5 --json
```

Some commands come back withheld -- their name and exit code only -- and
some text as `[redacted]`: the user's secrets are kept from you on purpose.
Do not try to recover them another way. You cannot type into a companion,
close it, or `read` it; it is the user's keyboard. If `companion` says the
tab has none, carry on without it.

## Type into a pane

```bash
scry-ctl send --pane "$pane" --enter "npm test -- --watch"
scry-ctl send --pane "$pane" $'\x03'       # Ctrl-C
```

`--enter` presses Return after the text. Without it the text is typed and
left on the line.

## When another agent is in your checkout

`scry-ctl list --json` gives each pane's `checkout`, `worktree`, `branch`
and `mood`, and in `contested` the files that pane's agent and another have
both changed and nobody has committed. Look before a task that edits many
files:

- Another agent `working` in your `checkout` will break your builds and
  tests as it goes, and you its. Say so to the user and offer to work in a
  git worktree of your own.
- A failure in a file you did not touch may be that agent halfway through
  a change. Check before fixing it.
- Commit only your own changes, by path. Never revert or commit a
  contested file whole without asking: part of it is not yours.

## Everything else

```bash
scry-ctl list              # every pane: id, window, tab, mood, program, worktree, directory
scry-ctl list --json
scry-ctl focus --pane 4    # bring a pane forward, when the user should look
scry-ctl close --pane 4    # close it, and whatever runs in it, without asking
scry-ctl id                # your own pane
scry-ctl ci                # the branch's CI, as JSON: pipelines and jobs
scry-ctl ports             # what your pane's programs serve, as JSON
scry-ctl containers        # the container engine's containers, as JSON
```

## Manners

- Do not `send` to the user's own panes, or to yours, unless asked: it types
  where they are typing.
- Do not `focus` unless the user should look now; it takes the keyboard.
- Close the panes you opened when you are done with them, unless the user
  wants to keep watching.
- A pane's `mood` in `list` says what it is doing: `working`, `waiting` for
  someone, `done`, `failed`. A `failed` nobody has looked at stays while the
  next command runs; `wait` answers for the latest one.
