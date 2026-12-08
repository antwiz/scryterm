# Links

**What:** Cmd-click a link to open it. Holding Command over one shows a hand.

**Two kinds of link.**
- **OSC 8**: a program marks text as a link explicitly (`ls --hyperlink`,
  `gcc`, many CLIs). libghostty-vt stores the URI on the cells;
  `Terminal.hyperlink(column:row:)` reads it.
- **Printed URLs**: most output just prints one. `Links.detect` reads the row
  as text and finds a URL covering the clicked column.

- **Printed paths**: `Links.detectFile` finds a path, with its `:line:col`,
  and `Links.resolve` keeps it only if it names a file that exists under the
  pane's directory. Files open in the editor beside the pane
  ([editor.md](editor.md)) unless `file-links = system`; the editor never
  runs one, so scripts go there too.

OSC 8 wins where both apply. Reading the row goes cell by cell
(`Terminal.rowText`), so a wide character before a URL still maps to the right
columns: it is one character and two cells.

**Which URLs open.** Program output is untrusted -- a log line, a file name, a
page fetched with curl can all put a URL on screen. Opening one hands it to
whatever app claims its scheme, and some apps act on the URL alone, so only
`http`, `https`, `ftp`, `mailto` and `file` are followed.

**Files that would run are shown, not opened.** Opening a file hands it to
its default app, and for some that app runs it: an application, a `.command`
script, an executable, a `.py` under Python Launcher, a `.webloc` that opens a
URL of any scheme. Those are selected in the Finder instead (`Links.opening`).

**Trimming.** "see https://example.com." should not open `example.com.`:
trailing punctuation is dropped, and a closing bracket only stays if the URL
opened it (`…/Swift_(language)` keeps its pair).

**Where:** `Links.swift` (pure, tested), `TerminalView+Links.swift`,
`TTYVT/Terminal+Text.swift`.

**Gotchas**
- Cmd-click is the terminal's even when a program has mouse tracking on, so
  it is checked before the click goes to the program.
- A URL wrapped onto the next row is not joined up yet.
