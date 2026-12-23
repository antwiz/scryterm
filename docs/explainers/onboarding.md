# Onboarding

**What:** the first time Scry opens, a window of five screens asks for a
theme, a font, a set of status symbols and a few settings, beside a live
preview. When it ends, the window turns into the first terminal. It can be
skipped at any point, and Scry → Welcome to Scry… opens it again.

| Screen | Sets |
| --- | --- |
| Welcome | nothing |
| Theme | `theme`, `appearance` |
| Font | `font-family`, `font-size` |
| Status symbols | `status-symbols` and `status-symbol-<status>`, `desktop-notifications`, `changes-panel`, `recaps` |
| Shortcuts | `quick-terminal-hotkey`; lists four shortcuts |

**Choices take the road every setting takes.** There is no "apply" at the
end and no state of onboarding's own, so leaving at any point keeps what
was chosen so far, and choosing nothing writes no file.

```
click ─▶ SettingsModel ─▶ config file ─▶ AppDelegate.apply ─▶ present(theme)
                                                                │
              preview.apply, the controls' colours, a wave ◀────┘
```

**The window is three layers**, back to front:

1. **The pixel field** (`PixelField`, a value; `PixelFieldView` shows it):
   a bitmap of one pixel per 8 pt cell, enlarged by the layer. A choice
   sends a wave of the new colours out from the click. Its display link is
   paused whenever no wave is crossing.
2. **The preview** (`OnboardingPreview`): a real `TabbedPaneHost` with
   real panes, running `/bin/sh` scripts that report their state as an
   agent's hooks do (OSC 7501). So a theme, a font and the tabs' marks are
   the real thing, and none of it needs keeping in step with the app.
3. **The controls** (`OnboardingView`): one transparent SwiftUI view over
   everything, in colours taken from the theme on screen
   (`OnboardingLook`).

**The end.** The controls and preview fade, the field clears to the plain
page, and the window grows into the frame of the terminal window that has
opened, invisible, underneath; then the one fades to the other.

**Who is new** (`FirstRun`): no marker at `~/Library/Application
Support/scry/welcomed`, no config file and no saved session, and only in
the app's own session, never a capture, a test or a launch with a command.

**Where:** `Sources/TTYApp/Onboarding/`, `Sources/TTYConfig/FirstRun.swift`,
`AppDelegate`'s Onboarding section. Look at a screen with
`scry --capture-welcome out.png --capture-welcome-step theme`
(`welcome`, `theme`, `font`, `status`, `shortcuts`).

**Gotchas**
- **The words are plain**: a screen is titled with the setting it changes,
  and a line under a switch says what it does. No slogans.
- The status screen's first row is the theme's own marks, read from its
  icon sheet, so the table always matches the preview's tabs. Plain shapes
  are offered only under a theme that has marks of its own; elsewhere they
  are the same row twice.
- **The preview must never have the keyboard.** A tab host gives its
  focused pane the keyboard as it is shown, and that pane then swallows
  Return and Escape. `OnboardingWindow.makeFirstResponder` turns it away.
- The marker is written before the window shows. After would make a crash
  in onboarding a crash at every launch.
- `/bin/sh` is bash 3.2, which reads the first byte of `✓` in `$green✓` as
  part of the name. The scripts brace a variable before such a character.
- The preview's panes start in `/` and have no control id: nothing they
  show names the user, and `scry-ctl` cannot reach them.
- Reduce Motion turns the page at once, moves nothing sideways, and swaps
  the windows with no growing.
- A theme's accent need only show as a cursor. As a button it must carry
  words, so `OnboardingLook` moves it until they read at 4.5:1; the test
  holds every offered theme to that, day and night.
