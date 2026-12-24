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
  poster) is filmed by `scripts/demo/video.sh` from the same demo, through
  the app's own renderer; its scenes and captions are in
  `scripts/demo/video.py`. Retake it with the screenshots. It has
  controls and plays when asked; `main.js` plays it muted only while it is
  on screen, and never under reduced motion.
- **Sprites** are not on the site for now. `scripts/site-sprites.sh`
  writes them to `build/site-sprites`, unpublished; a page that shows one
  copies it into `public/sprites`. Each is a
  lossless animated WebP with a clear background,
  and a still `.png` for reduced motion. A GIF with transparency is whole
  frames and ten times the size. Show a sprite at a whole multiple of its
  art (`--n` is its width in art pixels), or the browser resamples it.
- **The icon** (`public/icon.png`, 256 pixels, and `public/favicon.png`,
  64) is the app's `scripts/app/icon.py` output shrunk with `sips -z`.
  Rewrite both when the app's icon changes. Both, and the page, use the
  colours of the app's default theme.

## Working on the page

- **Its links say `__REPO__`, `__NAME__` and `__SITE__`.** `tools/build.sh`
  fills them in from `site.env`, the one place the app's repository and
  the site's address are written, so a rename is one line. Never write an
  address into the page.
- **The page reads complete without its script.** `main.js` only reveals
  sections as they arrive and starts the background field; Three.js comes
  from a CDN, pinned with an integrity hash. A section is hidden only under
  the `.js` class the head sets, and a timer there shows everything if the
  script never runs. Reduced motion reveals everything at once.
- **Fonts are served from the site** (`public/fonts`), never a font
  service, so no font service learns who reads the page. Each family's license
  (all SIL OFL 1.1) sits beside its files and must travel with them; the
  `@font-face` rules are at the top of `style.css`. A new font goes in only
  under a license that allows serving it, with its license file.
- **The pixel icons in the pages are drawn by `tools/icons.py`.** Edit a
  drawing there and rerun it; a hand edit to the SVG in a page is lost.
- **The background field** (`field.js`) renders one shader pass per cell,
  `CELL` CSS pixels square, enlarged with nearest sampling. Its mist, trail
  and rings are measured in `SHAPE` pixels, so the pixel size changes
  without the shapes changing. It settles: the drift slows for about forty
  seconds, the mist sinks to the bottom of the window, and then no frame is
  drawn until the pointer stirs it, a click, a scroll or a resize, and none
  again once that has faded. Never make the loop unconditional. While it
  runs it is capped at 30 frames a second and sleeps on a timer between
  them; at two CSS pixels per cell, keep its per-pixel work as small as it
  is now, and skip the pointer's mist where nothing stirred it.
- Frames, buttons and pins are drawn in whole steps of `--px`, never
  rounded corners, so they read as pixels at any size.
- The page states Scry's design and its reasons, and names no other
  terminal or tool as precedent or comparison.

## Looking at it

`python3 -m http.server 8765 --directory public --bind 127.0.0.1`, or the
`site` entry in `.claude/launch.json`, shows the page with
its placeholders. `wrangler dev` builds and serves it as it will be
deployed, links filled in. A module the browser cached survives a reload:
fetch it with `cache: "reload"` first.

## The app's download

`RELEASE` in `site.env` names the GitHub release the site offers.
`tools/release.sh` fetches its zip, SHA-256, `appcast.xml` and `install.sh`
as the site is built and puts them where installed copies and the `curl`
command look: `/download/`, `/appcast.xml` and `/install.sh`. It fails the
build unless they all name one zip. Never commit one of them here, and never
edit one: the feed is signed. Building with `RELEASE` set needs `gh`, signed
in while the repository is private.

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
