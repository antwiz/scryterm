# Scry's website

It is hosted on a Cloudflare Worker with no script, static assets only
(`wrangler.jsonc`). `tools/build.sh` copies `public/` into `dist/` and
Wrangler publishes `dist/`; nothing outside `public/` is published. Keep
notes, drafts and tools out of `public/`.

## What comes from the rest of the repository

- **Screenshots** (`public/images/*.webp`) are taken by the
  `site-screenshots` skill: `scripts/demo/shoot.sh` runs the app
  on a scripted demo and writes them here, and the page's sizes, alt text
  and pins are brought in line by hand. Never take one from a real shell: a
  prompt, a directory or a window title shows whoever took it.
- **The intro video** (`public/videos/intro.mp4`, and `intro.webp`, its
  poster) is made by `scripts/demo/video.sh`: takes of the same demo, filmed
  through the app's own renderer, with a camera moved over them by
  `scripts/demo/film`. It is made of pieces, each a shot of whole bars with
  its captions and sounds, in `pieces.js`; `cuts.json` puts them in order,
  and `music.js` writes the music to fit whatever the order is. `node
  scripts/demo/film/studio.mjs` is a page for trying orders and levels. It
  shows the themes by night only. The choir in `film/voices` is Chimera's
  (MIT), and nothing in it is a recording. It borrows this page's
  own `orb.js`, `sound.js` and fonts, so a change to those shows in the next
  film; its mist has `field.js`'s noise in a shader of its own. Every frame
  is drawn from its time alone, so nothing there may use a clock or keep
  state. Retake it with the screenshots. It has
  controls and plays when asked; `main.js` plays it muted only while it is
  on screen, and never under reduced motion. It stands right under the demo,
  never above it: a reader should try Scry before watching it. The README
  links to it there, as `#film`, from a still with a play button
  (`docs/images/film.webp`), since GitHub plays no video in a README.
- **Sprites** are not on the site for now. `scripts/site-sprites.sh`
  writes them to `build/site-sprites`, unpublished; a page that shows one
  copies it into `public/sprites`. Each is a
  lossless animated WebP with a clear background,
  and a still `.png` for reduced motion. A GIF with transparency is whole
  frames and ten times the size. Show a sprite at a whole multiple of its
  art (`--n` is its width in art pixels), or the browser resamples it.
- **The icons** (`public/icon.png`, 256 pixels, `public/favicon.png`, 64,
  and the `-day` of each) are the app's `scripts/app/icon.py` output shrunk
  by `scripts/site-icons.sh`. Rerun it when the app's icon changes. They, and
  the page, use the colours of the app's default theme.

## Working on the page

- **Its links say `__REPO__`, `__NAME__` and `__SITE__`.** `tools/build.sh`
  fills them in from `site.env`, the one place the app's repository and
  the site's address are written, so a rename is one line. Never write an
  address into the page.
- **The vision's words are `vision.md`**, the owner's own message, written
  by hand. `tools/vision.py` puts them into the page at build time, in
  place of `__VISION__`. Never reword them; the file's markup is in that
  script's header. The demo prints them from there, in a tab the Vision
  link and `/vision` open; the page shows them itself only without its
  script.
- **The page reads complete without its script.** `main.js` puts the demo
  over a screenshot and the vision inside it. What it replaces or hides is
  hidden only under the `.js` class the head sets, and a timer there takes
  it away if the script never runs. Reduced motion shows everything at once.
- **Fonts are served from the site** (`public/fonts`), never a font
  service, so no font service learns who reads the page. Each family's license
  (all SIL OFL 1.1) sits beside its files and must travel with them; the
  `@font-face` rules are at the top of `style.css`. A new font goes in only
  under a license that allows serving it, with its license file.
- **The pixel icons in the pages are drawn by `tools/icons.py`.** Edit a
  drawing there and rerun it; a hand edit to the SVG in a page is lost.
- **The demo (`demo.js`) is a drawing of Scry's window, and says so** under
  it. It runs no agent and sends nothing. Its steps are the `STEPS` table:
  each types its words (`ready`) and waits for Enter, the button above, or
  a click on what it is about. It shows only what the latest release does,
  in the app's own state marks (`px.js`), so a change to the window's look
  is brought here with the screenshots.
- **The side panel is drawn in `tree.js`**, for the demo and the toys alike: a
  port of the app's `RowLight`, `DirectoryView` and `HistoryView`, with their
  numbers. When one of those changes, change it there. Its frames run only
  while a row is lit and on screen.
- **The feature list's toys are in `features.js`**, one for each `.toy` in
  the page. Each does what the app does, with the app's words and rules, on
  made-up files; the status symbols in `px.js` are copied from
  `Sources/TTYTheme/StatusSymbols.swift`. An empty toy is not shown, so the
  words stand alone without the script. A feature that can be set says so. In
  the two-agent toy it is the agent that runs `git worktree`, since Scry
  shows worktrees and makes none. The history plays as music, which the
  app does not do, and the page says "here".
- **A benchmark on the page was measured, on the release it describes**, and
  the page says on what and how. Show the slow results with the fast. The
  bars replay the second they measured; they are never decoration.
- **An agent's look is in `agents.js`**: its welcome, prompt, tool lines and
  "working" line. Each is an impression in the page's own type and pixels,
  never a copy of its logo or screen, with no version or model to go stale.
  The last tab opens one by name, and its answers say they are only drawn.
- **The last tab gives the install command** with a copy icon, and never
  pretends to run it. The command is the page's `data-install`, and fetches the
  script from the newest GitHub release, so readers can see where it is from.
  GitHub's `latest` skips pre-releases: a beta is not what it installs.
- A restart raises `run`, and whatever the last run was waiting on throws
  `Stopped`. Wait only through `wait()`, or an old run writes into the new.
- Enter belongs to the demo only while it is on screen and nothing else has
  the focus. Text typed into its last tab reaches the page as text nodes,
  never as markup.
- **The mist behind the page** (`field.js`) is plain WebGL, with nothing loaded
  from anywhere else. It takes its colours from `#field` in `style.css`, and
  again when the root's theme changes. It renders one shader pass per cell,
  `CELL` CSS pixels square, enlarged with nearest sampling. Its mist, trail
  and rings are measured in `SHAPE` pixels, so the pixel size changes
  without the shapes changing. Under reduced motion it is one still frame.
  It settles: the drift slows for about forty
  seconds, the mist sinks to the bottom of the window, and then no frame is
  drawn until the pointer stirs it, a click, a scroll or a resize, and none
  again once that has faded. Never make the loop unconditional. While it
  runs it is capped at 30 frames a second and sleeps on a timer between
  them; at two CSS pixels per cell, keep its per-pixel work as small as it
  is now, and skip the pointer's mist where nothing stirred it.
- **The icon at the top (`orb.js`) is the app's, live**, and a link to the
  demo. At rest it is `scripts/app/icon.py`'s drawing pixel for pixel, which
  `scripts/site-icons.sh --check` proves, so change the two together. It moves
  only while it is on screen and for a few seconds after the pointer does. In
  another theme it takes that theme's colours.
- **The Windows teaser (`blood.js`)** is text in the page, with the mist and
  drips drawn round it. It names no date, and comes out when there is a build.
- **The toy (`tides.js`) settles**: frames stop once the water is still and
  start again when the moon moves. Nothing on the page may loop
  unconditionally but the CSS that shows a state.
- **Sounds (`sound.js`) are made in the browser, from no files.** One plays
  only for something the reader did or set going, never before their first
  click or key, and never in a hidden tab. The header's button mutes them
  and the choice is kept.
- **Clicks on the page itself are spells (`spell.js`).** One with no sound of
  its own swishes, so give a new control its own and it is never doubled.
  Three quick ones call a fireball out of the crystal ball in the icon onto the pointer,
  and the third fireball in a row is a meteor; three with a pause after each
  send five darts to the nearest control, which mark it and never press it;
  holding parts the mist. The canvas exists only while something is in the
  air. Clicks on controls count towards nothing, three quick ones on words
  still select them, and under reduced motion there is only the swish.
- **The page's themes are the app's**, by day and by night: the colours in
  `style.css` come from `themes/<name>.css`, deepened where small text
  would fall under 4.5:1. The page opens in the default theme, at night.
- Headings, buttons and marks are pixel art, drawn in whole steps of
  `--px`; the demo's window is smooth and rounded, as the app's is.
- The page states Scry's design and its reasons, and names no other
  terminal or tool as precedent or comparison.

## Looking at it

`tools/serve.py`, or the `site` entry in `.claude/launch.json`, serves
the page at http://127.0.0.1:8765 and builds it again on every load, so
an edit to `public/` or `vision.md` shows on reload. `wrangler dev` builds
and serves it as it will be deployed.

## The app's download

`RELEASE` in `site.env` names the GitHub release the site offers.
`tools/release.sh` fetches its zip, SHA-256, `appcast.xml` and
`install.sh` as the site is built and puts them where installed copies and
the script look: `/download/` and `/appcast.xml`. `/install.sh` stays for
the command as it was first given out. It fails the build unless they all
name one zip. Never commit one of them here, and never edit one: the feed
is signed. The page's download button (`__DMG__`) leads to that release's
disk image on GitHub, and the build fails if it has none. Building with
`RELEASE` set needs `gh`, signed in while the repository is private.

## Deploying

**A push to `main` that touches `site/` deploys**
(`.github/workflows/site.yml`). Every pull request and push that touches
it first builds and runs `wrangler deploy --dry-run`, which
needs no account; a push to `main` then deploys, which attaches
`scryterm.com` as the Worker's custom domain. The workflow pins Wrangler;
bump the pin on purpose. It needs the repository secrets
`CLOUDFLARE_API_TOKEN` (the "Edit Cloudflare Workers" template, scoped to
this account and the `scryterm.com` zone) and `CLOUDFLARE_ACCOUNT_ID`.

`wrangler deploy` in `site/` does the same by hand, after `wrangler
login`; so does running the workflow from the Actions tab.

The site should describe the app's latest release, not its `main`: merge
a page change for an unreleased feature only once the release is out.

Keep `compatibility_date` no newer than the installed Wrangler's runtime
supports, or `wrangler dev` refuses to start. With no script, the date
changes nothing about how assets are served.
