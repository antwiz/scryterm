# Shell integration

**What:** the shell tells the terminal what is what on screen.

| Sequence | Means |
| --- | --- |
| `OSC 133;A` | a prompt starts |
| `OSC 133;B` | the user's input starts |
| `OSC 133;C;cmdline_url=…` | a command starts running (and what it was) |
| `OSC 133;D;<status>` | it ended, with its exit status |
| `OSC 7;file://host/path` | the working directory |

Prompt colouring, success and failure particles, `{command}` in sprite speech,
tab details and the end of an agent's turn all depend on these. Most shells
send none of them unless set up to, which is why the terminal installs it.

**Getting in without editing anyone's files.** Each shell has its own way in.

zsh reads its first startup file from `$ZDOTDIR`. Scry sets `ZDOTDIR` to the
shipped `shell-integration/zsh`, whose `.zshenv`:

1. puts `ZDOTDIR` back as it was (kept in `SCRY_ZSH_ZDOTDIR`; unset if there
   was none, and empty if it was empty, which zsh treats differently);
2. runs the user's own `.zshenv`, from there or from home;
3. loads `scry-integration.zsh` into interactive shells, even when the user's
   file failed.

zsh then reads `.zprofile`, `.zshrc` and `.zlogin` from the user's own place,
as it always would.

bash takes a startup file on its command line, `--rcfile`, and Scry gives it
`shell-integration/bash/startup.bash`. That reads the files bash would have
-- `/etc/profile` and the first of `~/.bash_profile`, `~/.bash_login` and
`~/.profile` for a login shell, `~/.bashrc` for another -- and then loads
`scry-integration.bash`. A bash started with arguments is left alone.

**Where:** the scripts in `shell-integration/`; `TTYPty/ShellIntegration.swift`
sets the environment; the app finds the folder with `ShippedResources` (in the
app it is `Contents/Resources/shell-integration`). `shell-integration = false`
in the config turns it off.

**Gotchas -- each one found by running it against a real setup**
- The input mark is sent from zsh's `zle-line-init`, not put in `PS1`: themes
  such as Powerlevel10k rebuild `PS1` after our hooks run.
- That hook waits for the first prompt: the line editor is not loaded while
  `.zshenv` runs, and a hook added then is silently dropped.
- `precmd` is registered early, so it is first and reads `$?` before another
  hook replaces it.
- Directory and command are percent-encoded byte by byte, so spaces and
  non-ASCII survive.
- The user's startup files can set aliases and options that change what a
  script after them means. zsh's `.zshenv` is one command from there on, so it
  is parsed before they run, and the integration loads under
  `emulate zsh -o no_aliases`; bash's loads with alias expansion off. bash
  3.2 parses the inside of `$(…)` each time it runs, so a builtin there is
  quoted as well.
- fish is planned.

**bash's own**
- bash ignores `--rcfile` in a login shell, so it runs as an ordinary one that
  read a login shell's files: `shopt login_shell` is off, `logout` says to use
  `exit`, and `~/.bash_logout` is not read.
- It has no hook before a command, so the start comes from a `DEBUG` trap,
  which runs the user's after itself. A command that is only a subshell,
  `(make)`, runs no trap and is not reported.
- bash puts the `DEBUG` trap away while a function or a sourced file runs and
  brings the user's back after, so one set in `scry-integration.bash` was gone
  at its end. It is set from `PROMPT_COMMAND`, at every prompt, which also
  takes in a trap the user sets later.
- The trap runs inside the redirections of a loop it is about, so marks are
  written to `/dev/tty`; on standard output they ended up in the file.
- The command line comes from the history, since `BASH_COMMAND` is only the
  first command on it. When the history did not grow by exactly one
  (`HISTCONTROL` left the line out), no line is sent: a companion withholds by
  that line, and the one before it would be the wrong one.
- It has no hook for the line editor either, so the input mark is put at the
  end of `PS1`, after everything else in `PROMPT_COMMAND` has had its say.
- After a resize it redraws only the last line of its prompt, which
  `redraw=last` on the prompt mark tells the terminal.
