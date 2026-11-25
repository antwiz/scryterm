# Changelog

## 0.1.0 -- unreleased

The first public release.

- A Metal renderer of its own over libghostty-vt: per-cell glow, particles
  from the cursor, pixel-art and bitmap fonts at integer scale, box drawing
  and Powerline separators drawn to tile.
- Stylesheet themes that restyle the whole window -- palette, typography,
  frame, tab bar, dividers, ornaments, paper surfaces -- and reload as you
  save. Cozy, Cyberpunk, Fantasy and their variants ship with day and night
  versions, plus Red Alert for theme rules.
- Pixel-art sprites in the window, each tab and each pane that act out
  commands, failures, bells and agents' turns, and speak when clicked.
- Splits, tabs and windows; a command palette; search through scrollback;
  ⌘-click links; a quick terminal on a global hotkey.
- Session restore: windows, tabs, splits, directories and scrollback.
- Attention for background panes: dock badge, bounce and desktop
  notifications, rate-limited.
- Agent support: Claude Code, Codex and OpenCode turns are followed, and
  `scry-ctl` lets an agent open, drive and read panes.
- Theme rules that pick a pane's theme by host, directory or program.
- zsh shell integration with no setup; input methods, dead keys and
  dictation.
- A side panel of stacked sections, each folding to a header that keeps
  its state:
  - **Files**: the repository on disk, with each change marked and lit
    where it is being written.
  - **Changes**: a map of what changed.
  - **CI**, detected from the repository: GitHub Actions and GitLab CI,
    plus any CI that reports to GitHub. Each job is a clock of its steps,
    with failed logs one click away.
  - **Running**: each pane's servers, dev-server links (⇧⌘O), and whether
    each is local, on the network or public through a tunnel.
  - **Containers**: the Docker engine's containers and images.
- A dashboard tab (⌥⌘B) with all of the panel at once.
- Each coding agent gets its own colour, on its tab and on the files it
  writes, with its mark on the row it wrote last.
- A tab's activity card (⌘I) says what its panes are doing, in words.
- Focus reporting (mode 1004) for programs that ask for it.
- `scry-ctl ci`, `ports` and `containers`; settings `ci`, `ports` and
  `containers`.

### Fixed

- Arrow keys reach programs that turn on the Kitty keyboard protocol,
  Claude Code among them.
