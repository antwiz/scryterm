# The editor pane and recaps

**What:** Cmd-click a file, or a path an agent printed (`Sources/a.swift:12:5`),
and it opens in an editor pane beside the terminal, at that line. Double-click
in the panel's tree and File › Open File… (⌘O) do the same. It edits, saves
(⌘S), finds (⌘F), undoes, numbers lines and colours code. The × in its
header, or ⌘W, closes it. `file-links = system` sends files to their own
apps instead.

**Changes.** A file in a repository shows how it differs from the last
commit: changed lines tinted, a bar in the gutter (green new, blue
rewritten, a red tick where lines went), a new file tinted whole. A click
on a file in the changes panel opens it at its first change.

**The file on disk is the truth.** `FileWatch` watches the file and its
folder, so a save by rename is followed. An untouched buffer reloads at
once, keeping its caret and scroll; one with edits shows a banner and asks.
A save writes in place, in the file's own encoding, line endings and BOM
(`TextFile`), so an executable stays executable and the diff shows only
what was typed. A file whose lines do not all end one way keeps each line's
own ending (`MixedEndings`): the saved text is matched to the lines that
were read, and a new line gets the ending most of them have. Putting such a
file right is the user's to decide. Binary files and files over 16 MB are
not opened.

**In the pane tree.** An editor is a leaf like a terminal
(`PaneContainerView.editors`). A clean editor takes the next file in place;
one with unsaved edits is kept and a new one splits. `focusedView` stays
the last terminal, so splits and titles behave. Sessions save terminals
only. Closing a pane, tab or window, or quitting, asks about unsaved files
(`UnsavedEdits`).

**Formatted Markdown** is where a Markdown file opens; the header's switch
or ⌥⌘P shows the source. It is editable. `FormattedMarkdown` parses the
source itself, recording where every visible character came from, so a
keystroke in the formatted text becomes an edit of the source -- made
through the source view, so undo and the unsaved mark are shared -- and
the formatted text is rebuilt from the result. Enter means what the block
means: a new paragraph, the next list item, a line of code. Only text is
editable for now: the markers the formatting hides or draws (`#`, `**`,
bullets, the gap between blocks) refuse an edit with a beep. Images are
named, never loaded; a link follows on Command-click, through the editor
or `Links.isSafeToOpen`.

**Recaps.** Each pane keeps a `PaneJournal`: agent turns (from the title
and OSC 7501), finished commands, and files written under the repository
while an agent is there. Coming back to a pane after 30 s away shows a card
of what was missed (`RecapCardView`); it goes at the first key, a click or
after 12 s. The activity card adds the agent's last turn. `recaps = false`
turns the card off.

**Where:** `Sources/TTYEditor` (pure, tested), `EditorView.swift`,
`PaneContainerView.swift` (Editors), `TerminalView+Links.swift`,
`TTYAttention/PaneJournal.swift`, `TerminalView+Recap.swift`, `RecapCard.swift`.

**Gotchas**
- The line-number gutter floats over the clip view as a content inset. A
  text view that scrolls sideways starts under it unless scrolled to
  `-contentInsets.left`, and the gutter may only change width outside
  drawing, followed by `tile()`.
- The formatted view's delegate refuses every change and applies it to
  the source instead; letting it edit itself as well would apply each
  keystroke twice. An input method's marked text is the exception, until
  it commits, when it goes where the marking began.
