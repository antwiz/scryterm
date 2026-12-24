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
- an update being accepted without a valid signature from Scry's key
  ([docs/explainers/updates.md](docs/explainers/updates.md));
- a forge token borrowed from `gh` or `glab` reaching any host but the
  one it belongs to, being written to disk, or appearing in a log or a URL
  ([docs/explainers/side-panel.md](docs/explainers/side-panel.md));
- a link taken from a CI service, a container engine or program output
  opening somewhere it should not: off the forge's own host, or a
  "localhost" URL that is not a port the pane really listens on;
- a CI id, container name or path from outside typed into a shell in a
  way that runs more than the command shown;
- a scheduled job starting a run that its file did not ask for, with more
  permission than its `may` key gives, or in a capture or test; a job file
  that was not approved, or changed since, running on its schedule; a
  job's prompt file being readable by other users.

## What Scry reads, and sends

- **Updates**: a downloaded release asks `scryterm.com` for the list of
  versions, once a day if you said it may (`update-checks`), or when you
  choose Check for Updates…. The request names Scry's version and nothing
  else about you or your Mac. The list and the download must both be signed
  with Scry's key, and nothing is installed until you choose to. A build
  from source never asks.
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
- **Scheduled jobs** start the agent the job's file names, in a tab, with
  the permission its `may` key maps to; the agent then talks to its own
  service as it would if you had typed the command. Scry itself sends
  nothing. Before a Claude run it asks `claude auth status` whether the
  CLI is signed in, through your login shell so the answer sees what your
  startup files set; it never reads, stores or passes on a credential,
  never logs the environment, and signing in is typed into a tab for you
  to finish. Prompts are kept in files only you can read, under
  `~/Library/Application Support/Scry`.
- **Job approval.** A job runs on its schedule only if its file is the
  one you approved: saving it in the job sheet, approving it in the
  Scheduled section, or running it now records a SHA-256 of the file's
  bytes beside the run history in Application Support. A job file
  written or changed by anything else -- an agent running in a pane, say
  -- is not run when it comes due, and a notice says so. This raises the
  bar for a program that drops or alters a job file. It is not a
  boundary against code running as you, which can write the approval
  store as easily as the jobs folder
  ([docs/explainers/scheduled-jobs.md](docs/explainers/scheduled-jobs.md)).

## Supported versions

Only the latest release gets fixes.
