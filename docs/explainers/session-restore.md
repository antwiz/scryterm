# Session restore

**What:** quit with windows open, or have Scry stop without warning, and the
next launch puts them back: each window's frame, its tabs, each tab's splits
and focus, each pane in its directory with its scrollback above a fresh
shell. Where a coding agent was running, the command that resumes its
conversation waits at the prompt. A dim line marks where the old session
ends. Close every window instead, and the next launch starts fresh.

**The idea.** A session is a plain value, `SessionArchive`: windows of tabs
of `SplitTree<Pane>`, where a pane is a directory and the name of a history
file. As the app runs and when it quits, the live windows become an archive;
at launch an archive becomes windows. The tree type is the one panes already use, given `map` and
`Codable`, so a saved layout and a live one cannot disagree about shape.

```
save:   windows ─▶ SessionArchive ─▶ session/session.json + 0.vt 1.vt …
launch: session.json ─▶ SplitTree<Pane>.map(start a pane) ─▶ windows
```

**Scrollback** comes from libghostty-vt's formatter, which writes a screen
as VT sequences: the text with its colours, soft-wrapped lines whole so they
wrap again at the new width. A restored pane's terminal is given those bytes
before its program starts (`TerminalSession(history:)`), and before any
handler is installed, so nothing in them is answered to the new shell or
raised as an event. The formatter reads only the active screen; under vim,
the terminal is copied through a snapshot, the copy is sent back to the
primary screen, and that is read -- the shell's history, not the editor.

**While it runs.** `SessionSaver` looks every 15 seconds and writes only what
changed. The look is on the main thread and is a few reads per pane;
scrollback is read and written on the saver's own queue. Reading holds the
pane's terminal lock, so it takes the last 5,000 rows (about 2 ms), where a
quit takes up to 4 MiB. A pane that keeps printing is written at most once a
minute, and a history that has not changed is hard-linked into the new
folder rather than written again. Under a full-screen program the shell's
history stands still and reading it means copying the terminal, so what was
saved before is kept. A quit goes through the same queue, so a save under way
cannot land on top of it.

**A session that crashes the app** would do it at every launch. So opening
one leaves a count in its folder, which the next save replaces along with the
folder. After two openings with no save in between, the session is moved to
`session-set-aside` and Scry starts fresh, saying where it went.

**Agents.** The pane's foreground process says which agent runs. Claude Code
writes a record of each of its processes, `~/.claude/sessions/<pid>.json`,
naming the conversation, so `claude --resume <id>` opens the very one, with
nothing to set up. The record counts only if it is no older than the process,
since pids are reused, and the conversation only once it has a transcript:
with nothing said there is nothing to resume. Codex and pi keep no such
record, so theirs is the command that opens their own list, `codex resume`
and `pi --resume`, and only where the pane showed an agent at work. The
archive holds the agent's name and the id, never a command, because it is a
file and the command goes into a shell.

The pane comes back in the folder the agent was started in, where it looks for
the conversation. That is not always what the shell last reported: after
`cd project && claude`, the shell has not had a prompt since the `cd`.

The command is typed once the shell is at its prompt and waits for Return: a
window of agents would otherwise all start at launch. It stays out of a pane
the user has typed in first. Quit again without answering, and it is offered
again next time. Only the conversation comes back, not the options the agent
was started with, such as its model or permission mode.

**Directories** are what the pane reports (OSC 7), else the foreground
process's working directory. One that has gone since is skipped: a spawn
into a missing directory fails outright. New splits, tabs and windows use
the same answer, so they open where the focused pane is.

**On disk.** `~/Library/Application Support/scry/session`, 0700, files
0600: scrollback holds whatever was on screen. Written to a staging folder
and swapped in, so a crash mid-save keeps the last good session. Each pane
keeps at most 4 MiB of history, cut at a line break.

**Who keeps one.** Only the app. A bare executable is a checkout's build or
a test; one launched with a command or arranged by flags is not the user's
session. A capture restores but never saves.

**Settings:** `restore-session = false` turns it off; `restore-scrollback =
false` keeps layout and directories but writes no history. `resume-agents`
is `type`, `run` (press Return too) or `off`.

**Where:** `TTYApp/SessionArchive.swift` (the value and the store),
`SessionSaver.swift`, `AgentConversation.swift`,
`Terminal+History.swift`, `PaneContainerView(tree:focusing:)`,
`TabbedPaneHost.addTab`, `AppDelegate`'s Sessions section.

**Gotchas**
- After a crash, up to 15 seconds of layout and a minute of scrollback are
  missing, and the line says "recovered" rather than "restored".
- Programs do not go on running: an agent stopped mid-turn is resumed from
  what it had saved, and any other program is started again by hand.
- An agent that keeps its files elsewhere (`CLAUDE_CONFIG_DIR`) is not found
  there: macOS withholds another process's environment. It gets the list.
- History names come from a file the user can edit, so only bare file names
  are read.
- The snapshot format is unversioned upstream; it is used only in memory,
  never stored, so a pin bump cannot strand a saved session.
