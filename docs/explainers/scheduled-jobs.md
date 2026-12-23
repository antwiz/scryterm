# Scheduled jobs

**Experimental: off unless `scheduled-jobs = true`.** While it is off the
scheduler never starts, so no job runs, and since windows show jobs only
from a running scheduler, the sidebar, the panel and the dashboard have
none; the Shell menu hides its two commands, which also takes them out of
the palette. Files, history and open runs' tabs are left alone. Turning it
on in a running app catches nothing up (`start(catchingUp: false)`), as
resuming a paused job does not: a switch must not start agents at once.

A scheduled job is an agent, a prompt and a time. Shell › New Scheduled
Job… (⌥⌘J) makes one. When its time comes, the run opens as a tab behind
the one in front, with the agent's own interface in it. A run is a
mini-job: open it, answer it or keep talking to it, now or later.

## What a job is

One file per job, `~/.config/scry/jobs/<name>.md`:

```
---
agent: claude
model: sonnet
schedule: 0 9 * * 1-5
folder: ~/Projects/scry
each-run: folder
may: edit
catch-up: true
paused: false
---
Check the dependencies and say which are out of date.
```

The file is the source of truth, like the config file. The New job sheet
writes it and the scheduler reads it back, the same path a hand edit takes.
`JobsWatcher` watches the folder and the files in it: a folder hears of a
file renamed into it but not of one written in place, and an editor may do
either.
Unknown keys are ignored. A file that does not parse shows in the
Scheduled section in red, with why, rather than silently not running.

- `schedule` is a 5-field cron line, or `@daily` and its family. A job that
  runs once says `once: 2026-12-05 09:00` instead, in local time: a date,
  because a cron line has no year. As one, a time that had already passed
  came round again next year, and a missed one fired a year late. The job
  pauses itself once its run's tab has opened -- not before: a run that
  fails its sign-in check or cannot start leaves the job unpaused, with the
  reason on the run, so Run Now can still run it. It is not retried by
  itself: the reason needs the user, and its time has gone by. Files from
  before (`repeats: false` over a cron line) are rewritten to `once:` the
  first time they are read, every other line kept; read as they were, their
  moment was the line's next coming after each reload, and moved.
- `each-run: worktree` gives each run a detached git worktree of its own,
  so a run never touches uncommitted work. It goes in the job's folder, at
  `.scry/worktrees/<job>/<time>`, and Scry adds `.scry/` to the
  repository's own exclude file (`.git/info/exclude`, never committed) so
  `git status` stays clean. Inside, because Claude Code asks "do you trust
  this folder?" of any folder it has not been told to trust, and a folder
  inside a trusted one inherits the trust: a worktree anywhere else stopped
  every unattended run at that question. The job's folder itself has to be
  one Claude Code trusts. Scry makes the worktree itself, off the main
  thread, with git's repository-named programs turned off as for every git
  run on a folder it did not choose, and only then types the command, which
  is just `cd <tree> && claude …`: no shell code that assumes which shell
  it is typed into.
- `may` is what a run can do without asking. It maps to each agent's own
  setting, and anything more makes the agent ask, which shows as the run
  waiting on you:

  | `may` | Claude Code | Codex | Gemini CLI |
  | --- | --- | --- | --- |
  | `read` | `--permission-mode plan` | `--sandbox read-only` | `--approval-mode default` |
  | `edit` | `acceptEdits` | `--sandbox workspace-write` | `auto_edit` |
  | `run` | `auto` | `workspace-write`, `--ask-for-approval never` | `yolo` |

  Only Claude Code's flags have been checked against the installed CLI.
  The others are from each agent's documentation, so `may: run`, which
  turns their approvals off altogether, is refused for them until checked:
  the file shows as a problem, and the sheet greys the choice out.

## Approval

A run is unattended, with whatever permission its file names, and anything
that can write `~/.config/scry/jobs` -- an agent running in a pane, say --
could drop a job there with `may: run`, any folder and any prompt. So a job
runs on its schedule only if its file is the one the user approved.

- **An approval is a SHA-256 of the file's bytes**, kept with the ledger in
  Application Support, not in the jobs folder. Saving the job in the sheet
  approves what it wrote. Pausing or resuming from the panel, and the
  `once:` rewrite above, carry an approval over when the bytes they changed
  were the approved ones.
- **A file that does not match** -- edited by hand, written by another
  program, or from before approvals existed -- runs nothing when it comes
  due. The time is recorded as not run for want of approval, and a desktop
  notice says so once per change of the file, not once per time.
- **The panel shows such a job as needing approval.** *Review…* opens a
  sheet with what it would do: agent and model, folder, permission,
  schedule and the first lines of the prompt, all through `Untrusted.text`.
  *Approve* records the digest of the file as the panel read it, never as
  it is by the time the button is pressed. Run Now is approving too, and an
  unapproved job's Run Now goes through the same sheet.
- Job files from before this are unapproved on first launch. That is the
  safe default, and the sheet makes approving each one a click.

This raises the bar for a program that drops or changes a job file. It is
not a boundary against code running as the user, which can write the
approval store as easily as the jobs folder.

## How a run starts

The run's command is typed into a new tab's shell, so it is plain what
ran. The prompt is not typed. It goes to a file only its owner can read,
`~/Library/Application Support/Scry/prompts/<run>.txt`, created 0600 in a
0700 folder from its first byte, and the command reads it (`"$(cat …)"`): a
prompt of several lines, or with quotes in it, would otherwise have to
survive being typed into an interactive shell.

The prompt is the last argument, after `--` for Claude Code and Codex: a
prompt is often a Markdown list, and a first line of `- fix the tests` was
read as an option the CLI did not know. Gemini CLI takes it joined to its
option, `--prompt-interactive="$(cat …)"`, since its parser reads a
separate value that starts with `-` as the next option.

The command is typed once the shell is at its prompt. Typed sooner, it
reaches whatever runs first: a startup file's question takes it as the
answer. With shell integration the shell says when its line editor reads
input (OSC 133;B) and nothing else will do; without it, the prompt is taken
to be up once output has come and gone quiet for 0.4 s. Ten seconds at
most, so a shell that never says still gets it.

Claude Code is started with `--session-id`, so Scry knows the run's
session before it begins. A finished run whose tab was closed can then
be continued with `claude --resume <id>` in a new tab, where it ran.
Codex is continued with `codex resume`, which asks which session. Gemini
CLI's runs can only be run again.

A run's state is the tab's: `TerminalView.attentionDidChange` carries the
pane's mood (working, waiting, done, failed), and the scheduler records it
in the ledger by `RunRules`. A closed tab ends its run as stopped.

- **A run whose agent never shows is stopped, not left working.** If no
  agent has shown itself, by its title or its reports, 75 s after the tab
  opened, or the shell says the command ended with none, the run is
  recorded as stopped because the agent did not start. Left working, it
  skipped every later time for as long as its tab stayed open. An agent
  that started and never took a turn is at a question of its own, and
  reads as waiting.
- **A new run closes the tabs of the job's earlier runs that are
  finished** -- done, failed or stopped -- and that nobody typed or pasted
  into since they opened. Each run is an agent session that never exits,
  so an hourly job left a day's tabs and processes behind. The tab closes
  as a pane closed by the user does, processes and all, without asking. A
  run still working or waiting is not finished, and a tab the user typed
  into is theirs. Typing is counted on the pane from the key, paste and
  text-input paths, never from text typed for the user.
- **A closed run's worktree is removed when nothing in it would be lost**:
  no changes, tracked or not, and a HEAD that is where it started or that
  a branch holds, by `git worktree remove` without `--force`. Otherwise it
  is kept, and the run's history says where. A file git ignores counts,
  since git deletes it without a word: a `.env`, a report, a `dist` folder.
  Caches do not, or every worktree a package was installed in would stay:
  `node_modules`, `.build` and the others in `RunWorktree.caches`, and any
  folder its tool marked with a `CACHEDIR.TAG`. `git worktree prune` would
  not do: it only drops the records of trees already deleted. Continue
  This Run makes a removed worktree again, at the commit it was left at,
  since the agent finds its session by the folder it ran in.

## Signing in

Scry never signs an agent in, stores a token or reads a credentials file.
It runs the CLI the user signed in to, and signing in is that CLI's job: a
terminal that held agents' tokens would be one more place for them to leak.

So before a Claude run starts, Scry asks the CLI, `claude auth status
--json`, off the main thread. It exits 1 and says `"loggedIn": false` for an
expired login as well as a missing one.

It asks through the user's shell, started as a login shell and interactive
as a run's tab starts it, with `-i -c '…'`. What signs the CLI in can come from the shell's
startup files -- `ANTHROPIC_API_KEY`, `CLAUDE_CONFIG_DIR`, a cloud
provider's variables, a key helper -- and asked in a bare environment the
CLI said signed out for runs that would have started. The shell starts from
only `HOME`, `USER`, `SHELL`, `LANG`, `TERM` and a plain `PATH`, so nothing
of Scry's points the CLI at another account; its answer is read from between
two marker bytes, past whatever the startup files print. The shell leads a
process group of its own, its output is read against a ten-second deadline,
and the group is killed at the deadline: a background program the startup
files launched could otherwise hold the output open, and the read with it.
A shell that takes too long answers "unknown", and the run goes ahead.

- **Signed out:** the run fails with that reason, a notification says so,
  and no tab opens. Started anyway, it sat at "Login reached its time limit
  · Please run /login" in a tab that looked as if it were waiting on you.
- **The fix is one click:** the run's menu has *Sign In to Claude Code…*,
  which opens a tab in the job's folder typing `claude auth login`, for
  the user to finish there.
- **The New job sheet** asks too, and warns before anything is scheduled.
- **Codex and Gemini** go ahead unasked: `codex login status` documents no
  output to read, and Gemini CLI has no status command.

## When a run starts

`TTYSchedule` decides, `JobScheduler` acts.

- **One timer, armed for the earliest next run.** It never polls each
  minute: a job that runs twice a day wakes the app twice a day. The timer
  is a Dispatch timer on wall-clock time, re-armed on wake, a clock change
  and a time-zone change. Apple's engineers say the clock ordinary timers
  run on stops during sleep, and a local "9:00" moves with the zone.
- **Finding the next run** skips whole months, days and hours with one
  bitset per field: about a microsecond a call. Testing every minute takes
  up to seconds for a leap day. A test checks it against the every-minute
  way over hundreds of runs.
- **Schedules are Gregorian**, in the Mac's time zone, whatever calendar the
  Mac shows. Cron's months and days are that calendar's; read in another,
  "Mondays at 9:00" came on some other day.
- **Cron's own rules**: when both day of month and day of week are given,
  either matching is enough (crontab(5), and launchd's man page). A time
  skipped as clocks go forward runs when the clock reaches it on the far
  side (2:30 becomes 3:30), and a time repeated as they go back runs once.
  An expression no date can match is refused when it is read.
- **Approval first.** A time that comes for a job whose file is not the
  approved one is recorded, never run, late or not (see Approval).
- **Catching up.** On launch and on wake, a job looks back to when it was
  last checked, up to a week. If any times went by, the latest one runs
  once, marked caught up: one run with the newest state is worth more than
  a burst of stale ones. With `catch-up: false`
  the time is recorded as missed instead.
- **A new or resumed job runs nothing that has gone**: it starts being
  checked from the moment it was made or unpaused.
- **One run at a time.** A time that comes while any of the job's runs is
  still working or waiting is recorded as skipped. Any, not the newest
  entry: the skip is newer than the run, and checking only the newest let
  every second time through. A stopped or failed run holds nothing up.

The ledger, `~/Library/Application Support/Scry/jobs.json`, keeps when
each job was last checked and its last 30 runs, and never drops one still
going: thirty skipped times used to push out the run they were skipped for,
and the next time started a second beside it. A job whose file stops
parsing -- caught mid-save, a typo -- keeps its history until it is fixed,
and a job renamed in the sheet takes its history with it, a run under way
included: what that run does next is filed by its id (`JobLedger.job(of:)`),
not by the name it began under. It is state, not settings,
so it lives apart from the job files. A ledger that cannot be read is copied
aside as `jobs.json.bad-<time>` before an empty one replaces it, and the
Scheduled section says so: the next save would otherwise have overwritten
every job's history without a word. Runs still live when the app quit
are closed as stopped on the next launch, since their tabs went with it.

The scheduler runs only in the app's own session. A capture, a test, or a
`swift run` with a command shows no jobs and starts none: a job firing
there would start an agent nobody asked for.

## The Scheduled section

A section of the side panel and the dashboard, drawn only when there are
jobs or a broken job file.

- **Each job is a pixel alarm clock.** Its hand is the share of the time
  from its last due time to its next that has passed, so it reaches twelve
  as the run comes due. The hand is the accent colour while a run works,
  and a paused job's clock is faint.
- **Its last six runs** are squares in the state vocabulary's colours,
  newest first. A missed or skipped time is a hollow square.
- **The selected job's runs are pixel terminals.** Each screen shows one
  glyph: a check for done, a cross for failed, a question mark for waiting
  on you, scrolling lines while working, a bar for closed, and a "zz" for
  missed. The empty one first is the next run. Hovering says when and how
  it went. Clicking brings its tab to the front, or offers to continue it
  when the tab is gone.
- **The header's mark** is the most pressing run's state, and its label is
  when the next run comes, or "needs approval" while a job's file does.
- **A file that does not parse**, cannot be read, is not UTF-8 or is a
  folder named like a job is listed with why. File names and reasons go
  through `Untrusted.text`, as does everything else the panel shows from a
  job file.

Nothing animates at rest. The clocks move once a minute, on a timer that
exists only while the section is open.

## In the sidebar

When the tabs run down a side, the jobs are listed under them, below a
quiet `SCHEDULED` heading: a line each, with a small clock, the name and a
word or two at the trailing edge -- when it runs next, or `running`,
`waiting`, `paused` or `needs approval`. Across the top or bottom there is
no room; the side panel has them.

- **A line says what the panel would, in the state vocabulary's colours**:
  accent while a run works, amber while one waits or the file needs
  approval, red after a run that failed until the next. A run that went
  well says nothing, as a tab at rest does, and a paused job is faint.
- **A click goes where the job is happening**: to its run's tab while a
  run is live, otherwise to the job, selected, in the side panel's
  Scheduled section. The run is already a tab in the list above; the line
  does not repeat it.
- **The bar's width never moves**, and the names line up with the tabs'
  titles. More than six jobs and the sixth line counts the rest.
- **It reads the ledger, never `JobScheduler.runs(of:)`**: the list is
  rebuilt on the tab bar's one-second beat, and `runs(of:)` may refresh
  runs. The clock's hand moves in 48ths and the countdown by the minute,
  so the bar redraws only when a line changed.
- `TabbedPaneHost.scheduledJobs` builds the lines; `TabBarView` draws
  them.

## Not built yet

Runs while Scry is closed, through a Login Item helper that starts Scry
hidden, and a 24-hour dial of today's runs.

## What bit us

- Worktrees under Application Support, outside the user's folders, stalled
  every run at Claude Code's trust question. Checked with the real CLI: a
  new folder gets the question, a folder inside a trusted one does not.
- A misnamed file (`My Job.md`) was skipped without a word; it is now
  listed with why, like any file that does not parse.
- Pausing did nothing to a file saved with CRLF line endings: split on
  line feeds, its closing `---` still ended in a carriage return and was
  not found. Keys are now set on lines split by the file's own ending, and
  written back with it.
- The sign-in check read its pipe to end of file, and a grandchild of the
  CLI holding the pipe kept it waiting past the watchdog that killed the
  CLI. The deadline now bounds the read itself.
- A once-a-year clock read zero: finding the previous due time gave up
  after about 170 days. It now looks back as far as a leap-day line's
  eight years.
- A run's view outlives its tab for a while, so "is the tab still open"
  is whether the pane still has a `TabbedPaneHost` above it, not whether
  it has a superview: a closed tab's container keeps its panes.
- A cron line `0 */4` is "every 4 hours" in words only if the sheet's
  presets are not the only words: `Job.cadence` reads a few common
  shapes beyond them, and shows the cron line for anything else.
