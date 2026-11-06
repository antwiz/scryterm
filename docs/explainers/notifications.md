# Desktop notifications

**What:** when a pane you are not looking at needs you -- a bell, a
program's own notification, an agent waiting for permission, a command that
failed -- or an agent there finishes its turn, macOS shows a notification:
what happened, and the pane's directory. Click it and that pane comes
forward. Look at the pane and the notification goes away.

**The idea.** Nothing new decides what is worth telling. `PaneAttention`
already says when a change is an alert worth more than a badge (`raised`),
and rate-limits it so a program spinning on BEL cannot flood anything.
`DesktopNotifier` posts for exactly those, plus one thing that is not an
alert: an agent's turn ending unseen. That asks nothing of anyone, but it
is what running agents in the background is for, so it is told once per
turn.

```
pane event ─▶ PaneAttention ─raised─▶ dock bounce, badge
                   │                 └▶ DesktopNotifier ─▶ notification
                   └─ hasUnseenReply ───┘        ▲
user looks at pane ─▶ withdraw ──────────────────┘
click ─▶ onActivate(id) ─▶ the pane it came from ─▶ window, tab, focus
```

**Where it can run.** `UNUserNotificationCenter.current()` throws in a
process with no app bundle -- `swift run`, tests. `DesktopNotifier.system()`
returns nil there, and the dock badge and bounce stand in. Tests give the
notifier a recorder (`NotificationPosting`).

**Permission** is asked for with the first notice, not at launch, so the
question arrives with its reason. Notices show even while the app is
frontmost (`willPresent`), because one is only posted for a pane the user is
not looking at, which may be in another tab.

**Where:** `TTYApp/DesktopNotifier.swift`; `TabbedPaneHost.reveal` and
`TerminalWindow.reveal` for the click; `desktop-notifications` in the config.

**Gotchas**
- The notice's text is program text: it is the attention summary, which
  went through `Untrusted.text` on the way in.
- An ad hoc signed app is a new signature each rebuild, and macOS may ask
  for permission again after one.
