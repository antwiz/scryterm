# The side panel: sections, CI, ports and containers

What the build is doing, what is listening on localhost and which
containers are up all bear on the work in a pane. Scry learns them from
the forge, the panes' own processes and the container engine, and shows
them in one column beside the panes. ⌘B or the title-bar button
opens it, and ⇧⌘E opens it on Changes. ⌥⌘B opens a dashboard tab.

## Sections

The panel is a stack of sections: Files, Worktrees (`worktrees.md`), CI,
Running, Containers,
Scheduled (`scheduled-jobs.md`), History (`history.md`) and Changes. Each has a header that opens
and closes it, and a mark at the header's right drawn from the shared
state vocabulary. While CI runs its
header shows the spinner, a failure shows a red ring, and Running shows
the port it serves. Collapsing a section hides its detail, never its
status.

- **A section with nothing to say is not drawn.** Worktrees needs a
  repository with a linked worktree, CI needs a CI file and a
  forge, Running needs a pane that serves or connects to something, and
  Containers needs an engine that answers and holds containers.
- **A collapsed section stops its source.** Each body is told two things
  (`PanelBody`). `isActive` means the panel is on screen, and only cheap
  detection may run. `isExpanded` means the section is open, and only
  then does it poll or stream.
- The panel splits its height between the sections that are open. A body
  gets what it asks for, up to a share; Files and Changes fill the rest.
- **The dashboard tab** shows the same sections in three columns, all
  open. A tab's panes are optional in `TabbedPaneHost`, and a tab without
  them is the dashboard, whose content is the window's own panel laid out
  wide. One set of views and sources serves both layouts, so nothing
  polls twice. There is one per window, opened beside the tab in front,
  which it follows (`homePanes`) and goes back to. Pane commands act on
  that tab while the dashboard is in front, and a saved session leaves
  the dashboard out: it holds nothing to restore.
- **The button at a header's right end** makes the section a pane beside the
  terminals, as dragging the header out does; closing that puts it back
  ([moving-panes.md](moving-panes.md)).

## CI

**Detection.** Which CI comes from the files a repository carries,
checked for presence and never parsed: `.github/workflows`,
`.gitlab-ci.yml`, `.circleci/config.yml`, `Jenkinsfile` and seven more.
Where its API lives comes from the remote in `.git/config`. That file is
read directly, like the branch from `HEAD` and the commit from the refs
or `packed-refs`. A worktree's `gitdir:` and `commondir` are followed.

github.com and gitlab.com are what they say. A self-hosted host is told by
the CI file it carries: a `.gitlab-ci.yml` means GitLab, `.github/workflows`
means GitHub Enterprise. Nothing is probed, and no token is sent anywhere
until the CLI says it has a login for that exact host.

**Fetching.** `CISource` asks the forge's API with the token `gh auth
token --hostname` or `glab config get token --host` gives it.

- On GitHub it reads Actions' runs for the commit and their jobs. It
  also reads the commit's check runs and statuses, which is how CircleCI,
  Buildkite or Jenkins show up with no provider of their own.
- On GitLab it reads the commit's newest pipeline and its jobs, in stage
  order.
- A forge answers a stranger asking about a private repository with 404 or
  403, never "sign in". With no token, such an answer makes the next fetch
  ask the CLI again, so signing in is noticed without a relaunch. A token
  once found is kept.
- Each request carries the last `ETag`. An unchanged answer comes back as
  a 304, served from memory, which on GitHub costs no rate limit.

**When it fetches.** `PollSchedule.ci` sets the rhythm: every 5 seconds
while a build runs and the section is open, every minute once it has
settled, and every 30 seconds with the panel closed while something
still runs. Errors back off. A commit or a push is always asked about at
once, because the beat sees `HEAD` and `refs/remotes/<remote>/<branch>`
move. That is also when the agent working in the repository, if exactly
one is, is noted as the push's author.

**What it shows.**
- Each pipeline is a bar of its jobs, sized by how long each ran. A running
  job is striped, and a job that just changed glows.
- A failed job's log opens in a split through the CLI. Rerunning failed
  jobs is confirmed first.
- The open pull or merge request gets a line of its own.
- The directory bar shows the build's mark beside the branch.
- A build that fails, or waits for approval, while the window is not in
  front posts a notice. Success does not.

## Running

`ProcessInspector` reads a pane's process tree and each process's TCP
sockets with libproc: `proc_listchildpids`, `PROC_PIDLISTFDS`, and then
`PROC_PIDFDSOCKETINFO` on each socket descriptor. Swift reaches all of it
without a shim. `PaneNetwork.build` turns that into what the section
draws:

- **Servers.** A listening socket is a server, one per port, however many
  addresses it holds. It counts as a dev server when it, or a process
  above it in the pane, is a package manager or a known dev server. It is
  then named after what was typed (`pnpm dev`): a package manager runs as
  `node /path/to/pnpm`, so the interpreter is looked through.
- **The URL** is the one the server printed, when its host is a loopback
  name and its port is one this pane listens on. A program cannot print
  a link that sends the click elsewhere. Otherwise the URL is
  `http://localhost:<port>/` for something likely to be HTTP. A printed
  URL is remembered after it scrolls away.
- **The configured port** comes from the command line (`--port`, `-p`,
  `PORT=`), and marks a dev server that is still starting. It cannot come
  from the environment: macOS withholds another process's environment
  even from the same user.
- **Connections.** A server's accepted connections are counted from its
  own descriptors. Naming who is on the other end means reading every
  process the user owns, so it runs once per hover, never on the beat.
  Connections out of the pane to a port on this machine are named after
  the pane or container that serves it. Other hosts are folded by
  address, shown as numbers, and collapsed.
- **A port in use.** The pane's output can say a program could not take a
  port (`EADDRINUSE`, uvicorn's "address already in use"). The section
  then shows a red ring and the pane that holds the port.

Scans run off the main thread: every second while the section is open,
and every five while the panel or a directory bar needs the links. The
directory bar's `:5173` link and View › Open Dev Server (⇧⌘O) open the
focused pane's dev server, or the tab's only one.

## Containers

`DockerEngine.locate` finds the engine the way the Docker CLI does, without
running it:

1. `DOCKER_HOST`, when it is a `unix://` socket.
2. The current context from `~/.docker/config.json`, whose `meta.json` is
   found by its `Name`.
3. The sockets Docker Desktop, OrbStack, Colima, Rancher Desktop and
   Podman put in known places.

`UnixSocketTransport` speaks HTTP/1.1 over the socket, chunked bodies
included, since `URLSession` cannot open a socket file. `DockerClient`
negotiates the API version from `/version`, reads `/containers/json` and
`/images/json`, and follows `/events`. Every event is a cue to read the
snapshot again, a burst of them a moment later as one read. When the
engine is not running, the section tries again on a backoff, so starting
Docker brings it back.

Containers are grouped by Compose project, this repository's first by
its `working_dir` label. A click shows a container's logs in a split.
Its menu opens a shell, opens a published port, and restarts, stops or
removes it, each confirmed. Remove is refused for a container holding a
named volume.

## How each thing is drawn

Each of these is drawn as what it is (`PixelArt`), in art pixels snapped
to whole device pixels. What follows is the built-in art. A theme can
redraw any of it with an icon sheet (`ThemeIcons`, and the Icons section
of [themes.md](../themes.md)): a chest for the box, a tower for the
server. Its drawing keeps the state the built-in shows, because the keys
with a role -- a server's lights, a screen's glyph -- are coloured by the
app, and a container state the sheet does not draw falls back to its
running one, faded.

- **A container is a shipping box**, in the engine's blue while it runs,
  half stacked while it starts, red while it fails and grey once stopped.
  A change of state, from the engine's event stream, throws a few blue
  pixels off its lid for two and a half seconds. A box that is restarting
  shakes as each restart lands. Between changes it is still: a running
  container is not news.
- **A dev server is a small server.** Its three lights are amber while it
  boots and green once the port is open, and the same server with red
  lights marks a port it could not take. A cable carries pixels for a
  moment when its connection count changes. A chip says who can reach it:
  - **local**, bound to loopback;
  - **network**, bound to every interface, with this Mac's LAN address as
    a second link (`LocalNetwork.address`);
  - **public**, when a tunnel in any pane forwards its port:
    `ngrok http 5173`, `cloudflared tunnel --url`, `lt --port`,
    `tailscale funnel`. The tunnel's address is shown only when it printed
    one on a tunnel service's own host.
- **A CI job is a clock of its steps.** GitHub reports each step's state
  and times, so the clock has one dot per step from twelve. Finished
  steps are filled, the running one pulses, and an arc goes as far round
  as the job has got. The current step's share grows with its time but
  never reaches the next dot, since how long it will take is not known.
  Each pipeline's jobs are a row of dots above, and a click puts one on
  the clock. Hovering a dot names the step and its time. A click opens a
  failed step's log in a split, or any other step's page at that step
  (`#step:N:1`). GitLab reports jobs, not steps, so there the clock shows
  the pipeline's jobs.

Every motion here comes from a change or from a build still running: a
burst with a lifetime, or the pulse while a job runs. Nothing animates at
rest.

## What bit us

- **Loops that outlived their views.** A `Poller` sleeping in its actor
  keeps the actor alive, and the containers monitor kept knocking on the
  Docker socket after its window closed. Both now end with their owner,
  and a test checks that a poller whose owner has gone stops. Measured
  afterwards: forty panes and tabs opened and closed through `scry-ctl`
  left exactly one of each object alive, and `leaks` reports nothing that
  grows.
- **Reading screens on the beat.** The Running section read every cell of
  every pane each second, for printed URLs, which kept an idle window at
  5-8% CPU in a debug build. It reads a pane again only once it has
  printed (`TerminalSession.outputGeneration`), and the same window idles
  below 1%.

- **A section must clip.** A view on macOS 14 draws past its bounds unless
  told not to, and the CI clock, cut short by the panel, painted over the
  header below. Bodies are installed with `clipsToBounds`.

- **A remote ending in `.git/`** kept its `.git` until the slash was
  trimmed first.
- **`/tmp` and `/private/tmp`.** The repository was found as one and the
  pane reported the other, so the directory bar never showed the build.
  Both are compared in standardized form.
- **`KERN_PROCARGS2` returns arguments only.** The environment a server's
  `PORT` would come from is withheld, even for the same user.
- **A printed URL keeps the punctuation around it** unless it is trimmed:
  Python prints `(http://127.0.0.1:5180/)`.
