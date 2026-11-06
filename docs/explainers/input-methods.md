# Input methods

**What:** typing anything that is not one key, one character. Japanese, Chinese
and Korean input; accents typed as a dead key then a letter (Option-E, E → é);
the emoji picker; dictation.

**The idea.** macOS gives a view this only if the view runs its keys through
`interpretKeyEvents` and speaks `NSTextInputClient`. Composition is then a
conversation with the input method:

```
key ─▶ interpretKeyEvents ─▶ setMarkedText("にほ")   still composing: show it, send nothing
                         └─▶ insertText("日本")      committed: this is what the key typed
                         └─▶ doCommand(moveLeft:)    not wanted: encode the key ourselves
```

`interpretKey` in `TerminalView+TextInput.swift` decides afterwards:

1. Text was committed during the key → encode the key with that text.
2. Something is still marked, or the key just ended a composition → send
   nothing. The key belonged to the input method (Backspace through the last
   of a composition must not also delete a character in your shell).
3. Otherwise → encode the key as before, through libghostty-vt.

Marked text is drawn as an underlined overlay at the cursor (`PreeditView`),
not in the grid: the program has not been sent it. `firstRect` puts the
candidate window over the cursor cell.

**Where:** `TerminalView+TextInput.swift`; `KeyEncoder.encode(_:text:composing:)`.

**Gotchas**
- Text committed outside a key (dictation, the emoji picker) goes to the
  program as typing, never as a paste.
- `NSTextInputClient` predates actor annotations; the conformance is
  `@preconcurrency`, because AppKit only calls it on the main thread.
- Tests cannot drive a real input method, so they call the protocol the way
  AppKit does (`TextInputTests.swift`).
