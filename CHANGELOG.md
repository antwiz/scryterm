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
  `spritty-ctl` lets an agent open, drive and read panes.
- Theme rules that pick a pane's theme by host, directory or program.
- zsh shell integration with no setup; input methods, dead keys and
  dictation.
