---
name: spritty
description: Open panes and tabs in the Spritty terminal you are running in, run commands in them, type into them and read what they show. Use when running inside Spritty (SPRITTY_PANE_ID is set) and a long-running process -- a dev server, a test watcher, a build, logs -- should run beside you where the user can see it, instead of blocking your own shell.
---

# Driving Spritty

You are in a Spritty pane when `SPRITTY_PANE_ID` is set. `spritty-ctl`
is on PATH there and talks to the terminal you are in.

## Run something beside you

```bash
pane=$(spritty-ctl split right -- npm run dev)   # or: split down
pane=$(spritty-ctl split right -- './build.sh && ./serve.sh')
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
spritty-ctl read --pane "$pane" --lines 40    # the last 40 lines
spritty-ctl read --pane "$pane" --all         # all of its scrollback
```

Plain text, wrapped lines joined. Poll it to wait for something, rather
than sleeping a fixed time:

```bash
until spritty-ctl read --pane "$pane" --lines 20 | grep -q "ready on"; do sleep 1; done
```

## Type into a pane

```bash
spritty-ctl send --pane "$pane" --enter "npm test -- --watch"
spritty-ctl send --pane "$pane" $'\x03'       # Ctrl-C
```

`--enter` presses Return after the text. Without it the text is typed and
left on the line.

## Everything else

```bash
spritty-ctl list              # every pane: id, window, tab, mood, program, directory
spritty-ctl list --json
spritty-ctl focus --pane 4    # bring a pane forward, when the user should look
spritty-ctl close --pane 4    # close it, and whatever runs in it, without asking
spritty-ctl id                # your own pane
```

## Manners

- Do not `send` to the user's own panes, or to yours, unless asked: it types
  where they are typing.
- Do not `focus` unless the user should look now; it takes the keyboard.
- Close the panes you opened when you are done with them, unless the user
  wants to keep watching.
- A pane's `mood` in `list` says what it is doing: `working`, `waiting` for
  someone, `done`, `failed`.
