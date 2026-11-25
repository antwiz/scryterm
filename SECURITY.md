# Security

A terminal runs everything you type and displays whatever programs print,
so Scry treats program output as untrusted and keeps its control socket
to itself. If you find a way around either, please tell us privately.

## Reporting

Use GitHub's **Report a vulnerability** button on the repository's Security
tab, which opens a private advisory. Please do not open a public issue.
Include the version (Scry ▸ About Scry), what an attacker controls,
and the steps to reproduce.

## What counts

Anything that lets text printed in a terminal, a link in it, or a local
program do more than it should, for example:

- output that runs a command, opens an app, or reaches the clipboard
  without the user acting (link handling is described in
  [docs/explainers/links.md](docs/explainers/links.md));
- text shown outside the grid -- titles, notifications, sprite speech --
  that escapes `Untrusted.text`;
- a process outside Scry's panes driving it through `scry-ctl` while
  `control = panes`, the default
  ([docs/explainers/control.md](docs/explainers/control.md));
- scrollback saved for session restore being readable by other users;
- a forge token borrowed from `gh` or `glab` reaching any host but the
  one it belongs to, being written to disk, or appearing in a log or a URL
  ([docs/explainers/side-panel.md](docs/explainers/side-panel.md));
- a link taken from a CI service, a container engine or program output
  opening somewhere it should not: off the forge's own host, or a
  "localhost" URL that is not a port the pane really listens on;
- a CI id, container name or path from outside typed into a shell in a
  way that runs more than the command shown.

## What Scry reads, and sends

- **CI** asks GitHub's or GitLab's API about the current branch's commit,
  and only that forge's API, with the token `gh auth token` or `glab`
  gives for that exact host. It never stores the token. It sends nothing
  for a repository whose CI file and remote do not name a forge. Set
  `ci = off` to turn it off.
- **Running** reads the processes and sockets of programs in Scry's panes,
  through the system's process-info library, without root. It never sends
  a request to a port, and does no reverse DNS lookups. `ports = off`
  turns it off.
- **Containers** talks to the container engine over its local socket, and
  never to a remote one. `containers = off` turns it off.

## Supported versions

Only the latest release gets fixes.
