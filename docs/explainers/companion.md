# Companion panes: your terminal, read by the agent beside it

**What:** a pane in a tab marked as the tab's companion: a terminal for
the user's own commands. The agents in the same tab can read what was run
there, how it ended and what it printed, with `scry-ctl companion`, and
cannot type into it, close it or read its raw screen. So you run the tests
or the deploy yourself, and the agent reads the failure instead of you
pasting it. **Panes › New Companion Pane** splits one off;
**Make Companion** turns the focused pane into one, or back. One per tab:
making another hands the role over.

**How it is marked.** A hollow square in the colour of the agent it serves,
after that agent's filled square on the tab, and at the start of the
pane's directory bar. It fills for a moment each time an agent reads the
pane, so the user sees when it looked. A click on the bar's mark says what
the pane is, in words.

**Commands, not a screen.** With `keepCommands`, the terminal pins where
each command's output starts (OSC 133;C) and ends (133;D) with tracked
grid references, from inside the semantic-prompt callback; libghostty-vt
lets a callback read the terminal and pin a reference, never write. The
references follow the text into the scrollback and through a reflow. Only
when an agent asks is the text between them formatted
(`Terminal.recentCommands`), plain, wrapped lines joined, the last 400
rows of each. A command still running has what it printed so far. A
cleared screen loses the text, not the command. The line comes from
`cmdline_url`, the directory from OSC 7 at the start.

**Fail closed.** Without shell integration a companion cannot tell one
command from the next, so it shares nothing. A command the shell did not
name is withheld.

**What is kept back** (`CompanionFilter`, value logic in `TTYAttention`,
tested against a corpus):

1. A command typed with a leading space is withheld whole, its name too.
2. A command a rule names is withheld: its program's name and exit code go
   out, nothing else. Command rules are words with globs, matched from the
   start of each command in a line, after `sudo`, `time` and leading
   assignments, so `gh auth token` holds back `gh auth token --hostname x`
   and `ls && env` but not `gh pr list`. Options between a rule's words are
   passed over, so `kubectl get secret` covers `kubectl -n prod get secret`.
   Commands inside commands are read too, since they run: a substitution in
   double quotes, the script of `bash -c` or `eval`, and what `ssh`, `xargs`,
   `watch`, `su`, `parallel` or `docker exec` is given. A line nested too
   deep to read is withheld. File rules withhold any command naming a
   matching file, by its whole spelling, its name or any tail from a folder
   down (`.aws/*` names `~/.aws/credentials`), or by a glob that could stand
   for it (`cat .e*`). A line expanding a variable whose name says
   secret (`$GITHUB_TOKEN`, `${apiKey}`) is withheld too; names go by
   their parts, so `$AUTHOR` and `$PWD` are not.
3. What a withheld command reveals is remembered and blanked wherever it
   shows up after or before: the values it assigns, and what it prints, a
   one-word line or a `SECRET_NAME=value`. Paths, expansions and anything
   under six characters are not remembered, or `printenv HOME` would blank
   every listing. Memory only; forgotten with the role.
4. Everything shared has known shapes blanked: issuers' token formats,
   private key blocks, passwords in URLs, `Authorization:` headers,
   `--password`/`--token` arguments, `NAME=value` and `name: value` where the
   name says secret, and on a command line `-p` run into its value, the
   password in `curl -u user:password` and the one `sshpass -p` is given.

The built-in lists are `CompanionRules.builtInCommands` and `builtInFiles`.
`companion-withhold` and `companion-secret-file` lines add to them; a line
with a leading `-` takes a built-in away. The settings window's Companion
tab writes those lines: a built-in turned off is a `-` line, so a file that
never chose follows the built-ins as they grow.

When it cannot tell, it withholds. Where `ssh`'s options and host end only
`ssh` knows, so every place its command could begin is tried, and now and
then a harmless command is held back; the agent still sees its program's
name and how it ended.

It raises the bar against accidents. It is no boundary against an agent
that goes looking: an agent runs as the user and can read what the user
can.

**No agents in a companion.** An agent in the pane -- its title, its
reports, or the tty's foreground process named like one -- pauses it: the
square turns the waiting colour, the bar shows the waiting dot, and
`companion` answers with why. A click on the mark offers to move the agent
to a tab of its own -- the pane leaves with its program running, and a
fresh companion takes its place -- or to make the pane a regular one. A
pane running an agent cannot be made a companion.

**Who reads it.** The tab comes from the socket's peer: the pane whose
program, or one of its descendants, asked. A request cannot name another
tab's companion. Only a program outside every pane, which `control = all`
allows, goes by the pane it names.

**Where:** `TTYVT/Terminal+Commands.swift`,
`TTYAttention/CompanionFilter.swift`, `TTYApp/TerminalView+Companion.swift`,
`TTYApp/PaneContainerView+Companion.swift`, `scry/ControlCommands.swift`.

**Gotchas**
- zsh's `preexec` gets the line as typed, leading space included; the
  test that a private command stays private runs a real zsh.
- Reading output reads history back: `noteHistoryRead()` follows it.
- The formatter reads the active screen, so a companion running a
  full-screen program has no output to give for earlier commands until it
  quits.
- A pane keeps commands from when it became a companion, never earlier:
  making one shares nothing already on its screen.
- Commands from before a restart are not kept: a restored companion keeps
  its role and starts its list again.
