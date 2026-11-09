# Security

A terminal runs everything you type and displays whatever programs print,
so Spritty treats program output as untrusted and keeps its control socket
to itself. If you find a way around either, please tell us privately.

## Reporting

Use GitHub's **Report a vulnerability** button on the repository's Security
tab, which opens a private advisory. Please do not open a public issue.
Include the version (Spritty ▸ About Spritty), what an attacker controls,
and the steps to reproduce.

## What counts

Anything that lets text printed in a terminal, a link in it, or a local
program do more than it should, for example:

- output that runs a command, opens an app, or reaches the clipboard
  without the user acting (link handling is described in
  [docs/explainers/links.md](docs/explainers/links.md));
- text shown outside the grid -- titles, notifications, sprite speech --
  that escapes `Untrusted.text`;
- a process outside Spritty's panes driving it through `spritty-ctl` while
  `control = panes`, the default
  ([docs/explainers/control.md](docs/explainers/control.md));
- scrollback saved for session restore being readable by other users.

## Supported versions

Only the latest release gets fixes.
