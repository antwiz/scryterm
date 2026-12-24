---
name: site-screenshots
description: Retake the website's screenshots from the scripted demo and bring the website's page in line with them (image sizes, alt text, pins, the copy beside each shot). Use after a change to anything the window shows (the tab sidebar, the side panel, the editor, the activity card, the dashboard), before a release, or when asked to update the website's images.
---

# Retaking the website's screenshots

The website is in `site/`; its `CLAUDE.md` has the page's own rules. Its
screenshots, in `site/public/images`, are taken by `scripts/demo/shoot.sh`, which
runs the app on a scripted demo (`scripts/demo/pane.py` as the `command`
setting, repositories invented by `scripts/demo/seed.py`) and captures it
through the app's own renderer. Never take one from a real shell or a real
window: a prompt, a tab's directory, a window title or a LAN address shows
whoever took it.

| Shot        | Shows                                              | On the page        |
|-------------|----------------------------------------------------|--------------------|
| `window`    | sidebar, an agent beside its companion, changes panel | the picture without the script, og:image |
| `activity`  | the card a tab opens on hover                      | README only        |
| `dashboard` | the dashboard tab: history, changes map, sections  | README only        |
| `editor`    | a Markdown file the agent changed, formatted       | README only        |

The README shows these same files, so a retake updates it too. Both show
the default theme only, by night: the demo's config names no theme and pins
`appearance = dark`, so a light Mac takes the same pictures, and the other
themes stay out of the website and the README.

## 1. Before you shoot

- `~/Projects/ferry` and `~/Projects/atlas-api` must not exist; the script
  creates them, deletes them afterwards, and refuses to run over them. If
  one exists, ask the user; never move or delete it yourself.
- `cwebp` must be on `PATH` (`brew install webp`).
- The script rebuilds `build/Scry.app` first, so a shot never shows an old
  build. `NO_BUILD=1` skips that when you have just built it.
- It takes about 15 seconds a shot: each one waits 12 seconds for the demo's
  agent to get going. Run it in the foreground.

## 2. Shoot into the scratchpad and look

```bash
FORMAT=png scripts/demo/shoot.sh <scratchpad>/shots
```

`SHOTS=window,activity` takes only the ones a change touches. Open every PNG
with the Read tool and check it by eye; a test cannot tell you that a shot
reads well. Look for:

- **Nobody's details.** No real user name, host, home path outside `~/`,
  e-mail address or token. Everything should come from the demo.
- **The feature you changed is visible**, and what it should look like. The
  demo's agent should be mid-turn, with its marks, rows and lit files.
- **Nothing is cut off or overlapping**, and the card, the panel and the
  sidebar are not clipped at the window's edge.
- **Every tab is in a state worth showing**: working, waiting, done, a
  server. A shot taken before the demo settles shows idle shells.

If a feature needs something the demo does not do, teach the demo rather
than staging the shot by hand:
- *A pane's behaviour* goes in `pane.py`: a role, or a new step in one.
  Agents report through OSC 7501 the way `scripts/agents/scry-status`
  would, so every mark in the chrome is real.
- *A repository's history or files* go in `seed.py`. Everything is
  invented: people, projects and dates.
- *A new shot* is a `shot <name> <scry flags>` line in `shoot.sh`;
  `scry --help` lists the `--capture-*` flags. Add it to the table above.

## 3. Write them into the site

Publish the PNGs you just looked at, not a fresh take: every run differs a
little, and only the ones you checked are known to be right.

```bash
PUBLISH=<scratchpad>/shots scripts/demo/shoot.sh
```

This writes `site/public/images/<name>.webp` for each PNG there and then runs
`scripts/demo/page-sizes.py`, which lists every `<img>` whose `width` and
`height` no longer match its shot and exits 1 if any are wrong. Fix those
attributes in `site/public/index.html`.
`scripts/demo/shoot.sh` with no `FORMAT` shoots straight into the site,
for when there is nothing to look at first; there is almost always
something.

## 4. Bring the page in line

For each shot that changed, read its `<figure>` and the text beside it in
`site/public/index.html`:

- **Alt text** describes what this shot shows now: the tabs, their states,
  what the agent is doing, what the card or panel says. Keep it specific,
  so someone who cannot see the image learns the same thing.
- **Pins** (`<span class="pin" style="--x: …; --y: …">`) are percentages
  of the image. Check each one still sits on the thing its legend entry
  names, and that the legend's words still describe it.
- **The copy beside the shot** still describes what the app does. A
  renamed or removed feature changes the words too.
- Leave `__REPO__`, `__NAME__` and `__SITE__` as they are; the website's
  `tools/build.sh` fills them in from its `site.env` when it is built.
  Never write the repository's address into a page.

Run the website's `tools/icons.py` if you changed a pixel icon in it; it
is not needed for screenshots alone.

## 5. Preview the page

Start the `site` server from `.claude/launch.json` with `preview_start`
and look at the page in the browser pane:
- at desktop width and at the `mobile` preset;
- that every image loads, and the console has no errors;
- that the pins land where they should at both widths.

The page has to read complete without its script, so a shot that only
works once an animation has run is wrong.

## 6. The intro video

The page's video is made from takes of the same demo. Retake it with the shots:

```bash
NO_BUILD=1 scripts/demo/video.sh
```

It writes `site/public/videos/intro.mp4`, its poster, `intro.webp`, and the
README's still of it, `docs/images/film.webp`.
Its pieces, with their captions and sounds, are in
`scripts/demo/film/pieces.js`, their order in `cuts.json`, and the moments
things land in the takes in `times.js`. `PIECES=city` draws one of them
again and joins them, and `node scripts/demo/film/studio.mjs` is for trying
another order.
`TAKES=agent KEEP_FILMS=<dir>` films one take without drawing the film, and
`USE_FILMS=<dir>` draws it again from takes already kept. Look at the takes
first: only the invented repositories may show, and nothing typed while it
filmed. Then pull frames with ffmpeg and look at them as you would a shot: a
caption should be on screen when what it names happens, a light on the beat
of its sound, and no shot should open on the window still arranging itself. Fix the video's `aria-label` in `index.html` if the story changed.

## 7. Report

Send the user the new shots (`SendUserFile`) and say what changed on the
page. Do not commit unless asked. Nothing checks an image's content
automatically, so the check by eye in step 2 is the only one it gets.
