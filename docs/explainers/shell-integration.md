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

**Getting in without editing anyone's files.** zsh reads its first startup
file from `$ZDOTDIR`. ttyerminal sets `ZDOTDIR` to the shipped
`shell-integration/zsh`, whose `.zshenv`:

1. puts `ZDOTDIR` back as it was (kept in `TTYTERM_ZSH_ZDOTDIR`);
2. runs the user's own `.zshenv`;
3. loads `ttyerminal-integration.zsh` into interactive shells.

zsh then reads `.zprofile`, `.zshrc` and `.zlogin` from the user's own place,
as it always would.

**Where:** the scripts in `shell-integration/zsh/`; `TTYPty/ShellIntegration.swift`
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
- Only zsh for now. Apple's `/bin/bash` is 3.2 and has no way in; fish is planned.
