# Secure keyboard entry

**What:** while a password is typed at a prompt, no other program can read
the keyboard. macOS calls it secure event input. It is on by itself, for the
prompt and no longer; `secure-keyboard-entry = false` turns it off.

**Knowing it is a password.** The program says so by how it sets the tty:
echo off, and whole lines still wanted (`ICANON`). That is `read -s`,
`getpass`, `ssh`, `sudo`. A shell's line editor, a pager and an editor turn
echo off too, but read a key at a time. `sudo` set to show asterisks also
reads by the key, and is told apart by the other modes it leaves alone
(`TTYPty/PasswordPrompt.swift`). Nothing reads what the prompt says.

**When it looks.** Nothing announces a change to a tty's modes, so the pane
with the keyboard looks when it may have changed: output came, the frame loop
went to rest, focus moved, or the window's one-second beat. The last is for a
program that prints its prompt and then turns echo off. No timer is added,
and a pane without the keyboard is never asked.

**One switch.** Secure input belongs to the whole login session, and the
calls to it are counted. `SecureInput` turns it on once, remembers which pane
asked, and lets go when that pane's prompt ends, loses the keyboard, or
leaves its window, or Scry stops being the front app.

**Gotchas**
- It stops text expanders and some launchers' shortcuts too, in every app,
  which is why it is never left on.
- A password asked for by a program on another machine is not seen: over
  `ssh` the tty here is only passing keys along.

**Where:** `TTYPty/PasswordPrompt.swift`, `TTYApp/SecureInput.swift`.
