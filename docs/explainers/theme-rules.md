# Theme rules

**What:** a pane changes theme by what it is doing. On a production host,
in the payments repository, inside `psql`, the page turns red; leave and it
turns back. Written in the config, one rule per line, first match wins:

```ini
theme-rule = host prod-* -> red-alert
theme-rule = directory ~/work/payments -> red-alert
theme-rule = command psql -> fantasy
```

**What a pane is doing** (`TerminalView.themeContext`), asked once a second
while there are rules, on the same beat as titles:

- **host**: what a shell on the other end reported with its directory
  (OSC 7's `file://host/path`), when that is not this Mac. Most remote
  shells report nothing, so failing that, the target of the `ssh`, `mosh`
  or `et` in the foreground, read from its arguments (`KERN_PROCARGS2`):
  `ssh -p 2222 deploy@prod-1` is `prod-1`, an alias from `~/.ssh/config` as
  typed. Host names ignore case.
- **directory**: the pane's directory, and a rule for a directory covers
  everything inside it. `~` is home.
- **command**: the foreground program's name.

Patterns are shell globs (`fnmatch`): `*`, `?`, `[…]`.

**Laid over, not instead.** A rule's theme is loaded *over* the window's:
the window theme's sheets, then the rule theme's, then the command-line
overrides, in plain cascade order. A theme that sets only colours, like the
shipped `red-alert`, recolours the pane and keeps the window's font,
padding and sprites. A full theme would restyle the pane entirely.

**By day or by night.** A rule's theme with both halves shows the one that
matches the window's page. Name one to keep to it: `-> red-alert-night`.

```
window theme sheets ─┐
rule theme sheets  ──┼─▶ Cascade ─▶ the pane's ResolvedTheme
command-line flags ──┘
```

The pane holds both (`apply` for the window's, `ruleTheme` for the rule's),
so a window theme reload does not undo a rule, and a rule letting go shows
the window's theme again. The chrome -- tab bar, frame, dividers -- stays
the window's: it is shared by panes the rule does not match.

**Where:** `TTYConfig/ThemeRule.swift` (parsing, matching),
`TTYPty/ForegroundCommand.swift` (arguments, `RemoteHost`),
`TerminalView+ThemeRules.swift` (the context), `ThemeLoading.load(path:over:)`,
`AppDelegate`'s Theme rules section.

**Gotchas**
- Only panes whose answer changes are restyled; a restyle rebuilds the
  renderer's options, and a new font rebuilds glyphs.
- Comparing an OSC 7 host with this Mac uses `gethostname`, not
  `ProcessInfo.hostName`, which can wait on DNS.
- The setting is the first that repeats: `ConfigFile.setAll` rewrites its
  lines in place, so the settings window saving leaves hand-written rules
  and their comments where they were.
