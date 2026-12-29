# Themes

A theme is a stylesheet: one file owns the palette, the typography, the
chrome and the effect parameters. Split across two files, grid colours in
one and chrome in another, the two have to agree, and every colour the
chrome borrows from the grid is a value kept in step by hand. To someone
designing a look these are one thing, so here they are one file, in a
syntax designers already know.

- [The stylesheet](#the-stylesheet)
- [Day and night](#day-and-night)
- [The shipped themes](#the-shipped-themes)
- [Programs inside carry the theme](#programs-inside-carry-the-theme)
- [Surfaces](#surfaces) and [roles](#roles)
- [The tab bar](#the-tab-bar)
- [Panes and dividers](#panes-and-dividers)
- [Attention](#attention)
- [Particles](#particles)
- [Sprites](#sprites)
- [Ornaments](#ornaments)
- [Pixel art](#pixel-art)

## The stylesheet

With no theme chosen, Scry uses `themes/scry.css`: a calm page with a
violet accent, charcoal by night and soft white by day, with room round the
text and no sprites or ornament. It is the page the other themes are laid
on. Pick another in Settings (⌘,), with `theme =` in the config file, or
from the command line:

```bash
scry --theme themes/cyberpunk.css
```

```css
@theme "Neon Rain";
@import "palette.css";             /* imported sheets come first */

:root { --neon: #ff2e88; }

terminal {
  font-family: "SF Mono";
  font-size: 13;
  background: #0b0a12;
  recency-glow: 1.2;
}
selection    { background: #3a1747; color: #ffffff; }
cursor       { background: var(--neon); color: #0b0a12; }
cell.prompt  { color: var(--neon); glow: 0.45; font-weight: bold; }
pane         { opacity: 0.65; }
pane:focused { opacity: 1; border-color: var(--neon); }
```

It is a deliberate subset. Selectors are compound only -- an element,
classes and states (`tab:active`, `cell.prompt`) -- with no descendant
combinators, because nothing here nests. Precedence is CSS's:
`!important`, then specificity, then source order across imports. `var()`
takes a fallback and cycles are caught.

**Every property is validated.** One table describes each element's
properties and their types, and drives both the checker and the resolver,
so a property cannot be accepted by one and ignored by the other. A typo is
reported with its file, line and column and a suggestion rather than
silently doing nothing:

```
cyberpunk.css:14:3: unknown property 'backgound' on 'terminal'; did you mean 'background'?
```

A number outside its property's range is reported the same way, and held to
the nearest end of the range.

Command-line flags (`--font`, `--size`, `--glow`, `--pixelize` …) and the
config file's overrides are a sheet of their own, layered on top as
`!important`, so a flag beats the theme and the theme still decides
everything the flag does not.

**Themes hot-reload**: Scry watches the file *and everything it imports*,
and reapplies on save, including typography, which rebuilds the glyph
atlas and re-derives the grid. A theme being edited is invalid a lot of the
time, so a parse failure keeps the last good version and logs -- a stray
brace never blanks the terminal you are looking at. `--no-watch` or
`theme-watch = false` turns it off.

A variant is an `@import` of its base and the rules that differ, which is
the quickest way to make your own: `themes/fantasy-mimic.css` is
`@import "fantasy.css";` and one sprite. An import, like a sprite's
`source`, is resolved against the file that names it, so keep a variant in
the same folder as its base. Your own themes go in `~/.config/scry/themes`,
and the settings window's gallery shows them beside the shipped ones.

## Day and night

One file can hold both pages of a theme. The window shows the night one
unless `appearance` says `light`, or `system` to follow macOS from one to
the other as it switches. A colour that differs says so where it is used,
and anything else goes in a block for one of them:

```css
:root {
  --page:   light-dark(#fbfbfd, #16151d);   /* by day, by night */
  --accent: light-dark(#6a4fe0, #a48cff);
}

terminal { background: var(--page); recency-glow: 0.8; }

@media (prefers-color-scheme: light) {
  terminal     { recency-glow: 0; min-contrast: 4.5; }
  sprite.pane  { source: "sprites/candle-day.sprite"; }
}
```

`light-dark()` takes two colours, or variables that hold one, and works
anywhere a colour does: in a variable, or for one entry of a palette.
`@media` holds rules, `:root` included, and `prefers-color-scheme` is the
one query it knows. As in CSS, a block adds no weight to its rules: put it
after what it changes.

Both halves are checked whichever is showing, so a typo in the day page is
reported at night. `appearance` in the config file takes `dark` (the
default), `light` or `system`, and the Settings window offers the same
choice while the theme has both; `--appearance` takes `light` or `dark` for
one launch. The theme's name with `-day` or `-night` after it keeps to that
half too, which is how a theme rule asks for one: `theme = cozy-night`. A
theme that uses neither feature has one page, and stays on it.

## The shipped themes

Beside the default, three themes ship, deliberately far apart:
[cyberpunk.css](../themes/cyberpunk.css) is violet-black with a magenta
prompt and a recency glow; [fantasy.css](../themes/fantasy.css) is
iron-gall ink on a textured sheet of aged paper, browned at the edges, with
its tabs kept as a ledger down the margin, and glows at nothing;
[cozy.css](../themes/cozy.css) is cocoa on cream inside a knitted blanket,
with rounded oatmeal tabs and rose and sage accents.

Each is [a day and a night](#day-and-night) in its one file, and opens on
its night:

| Theme | By day | By night |
| --- | --- | --- |
| `scry` | soft white, ink-dark text | charcoal with a violet cast |
| `cyberpunk`, and `cyberpunk-skull` | smog-white concrete and signage ink, in the same dark, lit hardware | violet-black, with everything that just happened still glowing |
| `fantasy`, and `fantasy-mimic` | iron-gall ink on aged rag paper | pale ink on a dark sheet that falls away from the candle |
| `cozy` | cocoa on cream | cream on cocoa, with the blanket lit by a low lamp |

`red-alert` is meant for theme rules: a red pane on production, deep red or
blush to match the window's page.

## Programs inside carry the theme

A TUI decides its own colours, and what it can learn from the terminal is
what reaches it:

- The palette's first sixteen are the theme's, and entries 16-255 -- the
  colour cube and grey ramp -- are derived from them and the theme's
  background (`palette-generate: false` keeps xterm's instead).
- Asked whether the terminal is light or dark (CSI ? 996 n), it answers
  from the theme's background, and a program that opted in (mode 2031) is
  told when a theme change flips it.
- OSC 4, 10 and 11 queries return the theme's colours.
- `COLORTERM=truecolor` and `TERM_PROGRAM=scry` are set for children.

What a program does with that is up to it. opencode's `system` theme and
Claude Code's `dark-ansi`/`light-ansi` themes follow the terminal; their
default themes are hard-coded truecolor and do not.

Colours are set on the *terminal*, not overridden in the renderer, so a
theme changes what `red` means. A program asking for palette index 1 gets
the theme's red, and every tool that colours its own output stays correct.
Selection and cursor-text colours are the exception: the terminal has no
slot for them, so the renderer applies those. A selection with no colours
inverts its cells.

## Surfaces

Surfaces are what a theme paints *under* the grid. A flat colour makes a
beige terminal, not paper; paper is uneven tone, fibres, grain and an edge
that has aged. So `terminal` takes a texture and a vignette:

```css
terminal {
  texture: paper;           /* none | paper */
  texture-strength: 1;      /* 0-1 */
  vignette: 0.55;           /* how far the edges darken, 0-1 */
  vignette-color: #8c5a2a;  /* what they darken toward; black if unset */
}
```

A surface is procedural, computed from pixel position alone, so it takes no
texture memory and never changes between frames: an idle window draws
nothing. It sits under backgrounds only, the padding and every cell's fill,
so text is drawn over it untouched. Its cost is per pixel rather than per
cell -- about 1.1 ms per full redraw of a 6-megapixel window -- and a theme
without one pays nothing.

A light theme asks different things of the rest of the stylesheet. The
ANSI colours become pigments rather than lights, `min-contrast` earns its
keep pulling pale program colours back toward ink, and nothing glows,
because a glow adds light, which on paper reads as a smudge.

## Roles

Roles are the part that needs no cooperation from the shell's config. A
cell knows whether it is a prompt, user input, command output or a
hyperlink -- from OSC 133 shell integration and OSC 8 -- and each is a
class on `cell`, so a theme can style a prompt without the shell knowing a
theme exists:

```css
cell.prompt    { color: #ff2e88; emphasis: 220; glow: 0.45; font-weight: bold; }
cell.hyperlink { color: #c264ff; text-decoration: underline; }
```

A role's colour applies only where the program left the colour undecided.
A program that chose a colour meant it, and repainting would break every
tool that colours its own output -- a theme decorates what was left
undecided. Without shell integration every cell reads as `output`, which is
why the examples leave `output` unstyled.

## The tab bar

The bar is **drawn**, not assembled from controls, because the point is
that a theme decides its shape:

```css
tabbar {
  position: bottom;            /* top | bottom | left | hidden */
  size: 34;                    /* bar thickness */
  tab-size: 40;                /* per-tab height when vertical */
  gap: 6;
  show-single: false;
}
tab        { color: #6c6487; padding: 12; font-size: 11; radius: 6; }
tab:active {
  background: #2a0d1f;
  indicator: glow;             /* none | underline | pill | glow */
  indicator-color: #ff2e88;
}
```

The shipped themes disagree about what a tab bar *is*: cyberpunk puts a
row of glowing magenta pills along the bottom, the scriptorium a quiet
column of labels down the left with a gold inner rule. A theme that says
nothing about tabs still gets a bar that belongs to it, because the
fallbacks come from the terminal palette rather than the system.

A tab can carry more than its title. `lines` picks what it shows, in order,
and the bar grows to fit: a horizontal bar thickens past `size`, a vertical
tab grows past `tab-size`. Each extra line is a `tab-detail`, styled by
class:

```css
tab { lines: title directory branch status; line-spacing: 1; }
tab-detail           { color: #6c6487; font-size: 10; }
tab-detail:active    { color: #b9b0d8; }
tab-detail.status    { color: #7df9ff; font-weight: bold; }
```

| Line | Shows |
| --- | --- |
| `title` | the terminal's title (OSC 0/2) |
| `directory` | the focused pane's directory: OSC 7 if the shell reports it, else the foreground process's own |
| `branch` | the git branch of that directory, read from `.git/HEAD` without running git |
| `command` | the command running at the prompt (OSC 133) |
| `status` | why the tab wants you, from the attention system |
| `panes` | "3 panes", when there is more than one |

A line with nothing to say is left out, not drawn blank.

A line can sit on a banner. `pill` is a capsule of soft colour, the
quietest and the one the shipped themes use; `plate` is a small filled
plate, `ribbon` a band with a notch cut into each end, and `sign` a neon
sign: a lit tube around the text, which glows with it. `icon: true` puts a
small glyph before the line saying what it is -- a folder, a branch, a
prompt -- drawn as pixels, so it stays crisp on a pixel-art bar.

```css
tab-detail        { banner: pill; icon: true; background: #331f12; }
tab-detail:active { background: #5a3a20; }
tab-detail.status { background: #a5301b; font-weight: bold; }
tab-detail.branch { banner: sign; glow: 4; border-color: #ff2e88; }   /* tube = text colour if unset */
```

**Pixel art.** `tabbar { pixel: 2 }` draws the whole bar as pixel art, two
points to an art pixel: every shape is filled art pixel by art pixel on one
lattice, so corners step instead of curving, and glows are flat bands
instead of blur. Nothing but the text is antialiased. The text is drawn
over the bar at the display's own resolution, because labels a dozen points
tall are hard to read as blocks; `tabbar { pixel-text: true }` letters them
aliased at one pixel per point instead -- the look of a pixel font, from any
font. `tabbar { marks: pixel }` draws only the state marks as pixel art, on
a smooth bar.

**Fonts.** `tab { font-family; font-size; font-weight }` sets the title and
`tab-detail { … }` the lines under it, per class if you like. The config
keys `tab-font-family`, `tab-font-size` and `tab-detail-font-size` (and the
flags `--tab-font`, `--tab-font-size`, `--tab-detail-font-size`) override a
theme: the family reaches every line, the sizes only their own.

The bar's size is the user's, not an override: `tab-bar-width` and
`tab-bar-height` in the config, set by dragging the bar's edge.

## Panes and dividers

Themes style the chrome through `pane`, `pane:focused` and `divider`:
`opacity` dims a pane, `border-color` on `pane:focused` rings the focused
one once there is more than one, and `divider` takes `background` and
`thickness`. `pane` matches a focused pane too, as in CSS, so a theme that
dims panes gives `pane:focused` its own opacity.

## Attention

Themes decide how attention looks -- the app keeps no colours, sizes or
shapes of its own. A theme that says nothing gets the defaults (an orange
dot and ring), which are themselves theme values:

```css
pane:attention { border-color: var(--ice); border-width: 2; }  /* 0 turns it off */
tab:attention  { color: #ffffff; }          /* an inactive tab's text and background */

badge           { position: leading; }      /* leading | trailing, for every state */
badge:attention { shape: diamond; size: 9; color: var(--ice); glow: 1.5; }
badge:finished  { shape: ring; border-width: 1; }
badge:activity  { shape: dot; size: 4; }    /* dot | ring | square | diamond | none */

progress               { color: var(--neon); background: var(--violet); thickness: 2; }
progress:failed        { color: #ff5555; }
progress:paused        { color: #ffcc00; }
progress:indeterminate { opacity: 0.35; }
```

The rest of the chrome is the same: `pane:focused { border-width }`,
`tabbar { border-width }`, `tab { font-family; font-weight }`, and the
states `tab:attention`, `tab:finished` and `tab:activity` for tab colours.
As everywhere in a stylesheet, a bare `badge` or `progress` rule reaches
every state, so a theme that sets `progress { color }` sets the failed
colour too unless it also says `progress:failed`. And because it is all
theme, it all hot-reloads: saving the file restyles rings and badges
already on screen.

## Particles

Themes can add bursts of particles, each a class on `particles` for what
sets it off:

| Trigger | Fires |
| --- | --- |
| `typing` | on each keystroke, at the cursor |
| `enter`, `erase` | on Return, and on Backspace or Delete; without one, those keys are `typing` |
| `bell` | on a bell |
| `success`, `failure` | when a shell command finishes (OSC 133), by its exit status |
| `alert` | when a pane raises an alert: a notification, or a program blocked on you |

```css
particles         { pixel: 0.08; blend: add; }   /* a bare rule reaches every trigger */
particles.enter   { count: 14; shape: spark; speed: 16; gravity: 40; drag: 2; }
particles.success { count: 24; shape: glow; origin: line; growth: -0.8; flicker: 0.3; }
particles.alert   { count: 2; shape: ring; growth: 6; speed: 0; }
```

| Property | |
| --- | --- |
| `count`, `color`, `size`, `lifetime`, `variation` | how many, picked from which colours, how big, for how long, how unevenly |
| `speed`, `spread`, `direction`, `gravity` | the launch: `direction` 0 is right, 90 down, 270 up; negative gravity rises |
| `shape` | `square`, `dot`, `spark` (a streak along its motion), `star`, `ring`, `glow` |
| `origin` | `cursor`, or `line`: anywhere along the cursor's row |
| `drag` | how fast the launch speed bleeds away, per second |
| `growth` | size change over a lifetime: -0.5, the default, ends at half; 6 makes a ring a shockwave |
| `flicker`, `wobble` | stepped flicker in opacity; sway across the line of flight |
| `blend` | `normal` covers, `add` makes light -- right on a dark ground, a smudge on paper |
| `pixel` | cell heights per art pixel: hard-edged blocks on a shared lattice that fade by dithering |

Units are cell heights, so a theme's sparks look the same on any display
and magnify in pixel mode. They are bursts, never ambient: the GPU computes
each particle's motion from its birth values, and the frame loop rests the
moment the last one dies.

## Sprites

Sprites are experimental and off unless `sprites = true` is in the config
(Settings › Appearance): themes keep them, and none is drawn otherwise.

A theme can keep small pixel-art sprites that act out what the terminal is
doing, the way a pet would. One can live in three places:

| Anchor | Where | Acts out |
| --- | --- | --- |
| `sprite.pane` | a corner of each pane | that pane |
| `sprite.tab` | inside each tab, as a tracker | that tab's panes |
| `sprite.window` | the window's bottom edge | every pane in every tab |

Each picks an animation per mood -- `:idle`, `:working` (a command running,
a program reporting work or progress, or an agent's turn), `:waiting` (a
program or agent blocked on you), `:done` and `:failed` (the last command's
exit status, or how an agent's turn ended) -- and whether it loops or rests
between plays:

```css
sprite.window          { source: "sprites/owl.sprite"; position: bottom-right; scale: 1;
                         track: pace; animation: idle; rest: 7; }   /* blink every 7s */
sprite.window:working  { animation: working; loop: true; }           /* flap and pace */
sprite.window:failed   { animation: failed; rest: 0; }               /* play once, hold */
sprite.tab             { source: "sprites/drone.sprite"; animation: none; }  /* hidden... */
sprite.tab:working     { animation: working; loop: true; }           /* ...until work */
```

`position` is a corner or edge; `scale` is points per sprite pixel, rounded
to whole screen pixels so pixels stay square and crisp -- on a Retina
display 0.5 and 1.5 are as sharp as 1 -- and shrunk, a screen pixel at a
time, when the sprite would not fit where it lives. `track: pace` walks it
back and forth along its edge, facing its way, while there is work, and
`track: progress` stands it at the fraction of OSC 9;4 progress reported.
The window's sprite keeps to the pane whose mood it is acting out -- the one
waiting on you, else the one working, else the focused one -- and a pacing
one runs over when that changes, so where it stands says which pane wants
you. `source` is relative to the theme; `particles: false` silences the
bursts a sheet throws.

To make every sprite bigger or smaller without editing a theme, set
`sprite-scale` in the config file (or `--sprite-scale`): it multiplies each
sprite's `scale`, and is the same as `terminal { sprite-scale: 2; }` in a
theme.

### The `.sprite` format

A sprite is a `.sprite` file: a key from characters to colours, then
animations of frames drawn in those characters:

```
colors
  k #2b2119
  o #a7791b
animation idle 6        # name, frames per second
  .k..k.
  .oooo.
                        # a blank line ends a frame
  .k..k.
  .kkkk.
```

Rows are indented for reading, so leading spaces are not pixels; a clear
pixel at a row's start is `.`. An animation's size is its first frame's.

A sheet can throw particles too -- sparks, embers, smoke -- which fly past
its edges, where a frame cannot draw. `particles` defines a kind, and an
`emit` line before a frame throws a burst of it each time that frame is
shown:

```
particles ember
  color y o r           # palette keys, its colour over its life
  count 4
  life 0.4 0.9          # seconds: one number, or a range
  speed 16 32           # sprite pixels a second
  direction 195         # degrees: 0 is right, 90 is down
  spread 20             # degrees either side
  gravity -14           # pixels a second squared, down
  size 2 1              # pixels across at birth and at death
  shape plus            # square, plus, diamond, star, heart, ring or dot
  sway 2                # drifts this many pixels side to side as it flies
animation waiting 8
  emit ember 3 10
  ...
```

Particles move on the sprite's own pixel grid and stay where they were
thrown, so a sprite pacing along an edge leaves a trail. Each burst dies on
its own; nothing emits unless a frame does.

### Speech

**Click a sprite and it speaks.** A thought cloud pops out of it with one
of its lines for its mood, filled in with facts about the session it
watches. The lines live in the `.sprite` file, so each character has its
own voice:

```
says working
  {command} is still burning: {elapsed} so far.
  Wings beating for {elapsed} now. Something is being forged.
says failed
  {last} fell in battle: exit {exit}.
says any                # for a mood with no line that fits
  This lair is {dir}.
```

The facts are `{dir}`, `{branch}`, `{command}` (running now), `{elapsed}`,
`{last}` and `{exit}` (the command that finished), `{status}`,
`{progress}`, `{panes}`, `{tabs}` and `{title}`. A line is said only when
every fact it names is known, so nothing reads "on the  branch" outside a
repository. A tab's sprite only says lines that name a fact: it is there to
tell you how its tab is doing. A sprite with no lines of its own speaks
plainly from a built-in set. Clicking again says something else; clicking
the cloud waves it away.

The cloud is the theme's:

```css
bubble { background: #f7ecd0; color: #3a2818; border-color: #8a6216;
         font-family: "Palatino"; font-size: 11;
         pixel: 2;            /* points per art pixel; 0 draws it smooth */
         duration: 5;         /* seconds it stays up */
         max-width: 180; }    /* points before the line wraps */
```

### The shipped cast

The shipped themes keep a cast in `themes/sprites/`:

| Theme | Pane corner | Tab tracker | Window edge |
| --- | --- | --- | --- |
| `fantasy.css` | a candle that dances, flares and gutters out | a dragon whelp that dozes, flies and breathes fire | an owl that blinks, flaps and paces |
| `cyberpunk.css` | a drone that spins up and flashes its visor | a glitch ghost, there only while work is | a cyber-cat that prowls, bristles and glitches |
| `cozy.css` | a kawaii neko mug that steams, wobbles and spills | a calico loaf that sleeps, kneads and beckons | a hachiware kitten that chases its yarn and gets tangled in it |
| `fantasy-mimic.css` | | | a mimic chest that chomps |
| `cyberpunk-skull.css` | a hologram skull that chatters and glares | | |

The shipped sprites are generated by the scripts in `scripts/sprites/`,
too many pixels to type by hand; [development.md](development.md#sprites)
says how to draw and preview one.

## Ornaments

The same pixel art decorates the chrome. An ornament is a `.sprite` file
whose animations are named parts; edges tile, corners and caps sit at the
ends, and a centrepiece marks the middle:

| Anchor | Decorates | Parts |
| --- | --- | --- |
| `ornament.window` | a frame round the window | `top-left`, `top`, `top-right`, `left`, `right`, `bottom-left`, `bottom`, `bottom-right`, and `top-center` and so on |
| `ornament.divider` | each divider between panes | `horizontal`, `horizontal-start`, `horizontal-end`, `horizontal-center`, and `vertical-...` |
| `ornament.tab` | between neighbouring tabs | as a divider |
| `ornament.tabbar` | the seam where the bar meets the panes | as a divider |

```css
ornament.window  { source: "ornaments/gilt-frame.sprite"; scale: 1; inset: 0; }
ornament.divider { source: "ornaments/gilt-rod.sprite"; }
```

Nothing is covered: the window keeps its contents inside the frame's
edges, a divider widens to hold its rod and the gap between tabs to hold
its separator. A part the sheet lacks is left out. The shipped themes'
ornaments are in `themes/ornaments/`, generated by the scripts in
`scripts/sprites/`.

## Icons

The app's small drawings can be the theme's too: the side panel's
pictures, the commit graph's nodes, a CI job's mark and the tab bar's
pixel marks. `icons` names a `.sprite` file whose animations are parts by
these names; a part the sheet leaves out is drawn as built in, so a sheet
can redraw one thing or all of them.

```css
icons { source: "icons/fantasy.sprite"; }
```

Some keys have a role: the app colours them, whatever the sheet says, so a
drawing in the theme's own colours still says what state it is in. Every
other key keeps the sheet's colour.

| Part | Draws | Keys the app colours | At most |
| --- | --- | --- | --- |
| `container` | a running container | | 18×13 |
| `container-starting`, `container-failed`, `container-stopped` | its other states; each falls back to `container`, faded when stopped or starting | | 18×13 |
| `server` | a dev server | `l`, `m`, `n`: its lights, bright to dim | 14×17 |
| `clock` | a scheduled job; one frame per position of the hand, picked by how far the job is from its last run to its next | `h`: the hand | 16×16 |
| `run-next`, `run-working`, `run-waiting`, `run-done`, `run-failed`, `run-missed`, `run-stopped` | a job's runs | `s`: the screen, `g`: what it shows | 14×13 |
| `commit`, `merge` | the commit graph's nodes | `a` rim, `b` body, `c` light, `d` the page | 5×5 |
| `commit-agent` | a commit an agent co-wrote | as `commit` | 7×7 |
| `uncommitted` | work not yet committed | `a` | 5×5 |
| `file` | a changed file | `a` its colour, `b` faint, `c` the page | 5×7 |
| `ci-job`, `ci-queued` | a CI job, done or running; one queued | every key | 10×10 |
| `mark-working` | a working tab's spinner, one frame per step | every key | 5×5 |
| `mark-waiting`, `mark-done`, `mark-activity`, `mark-failed` | a tab's state | every key | 5×5 |
| `mark-job` | a job under the tabs; one frame per position of the hand | every key | 5×5 |
| `row-working`, `row-waiting`, `row-done`, `row-failed`, `row-idle` | the marks of rows under a tab and on its card | every key | 3×3 |

A mark is one colour, the state's, in tones: `x` and `a` at full
strength, `b`, `c` and `d` fading, so a spinner can leave a tail. The tab
bar's marks are drawn only under `tabbar { marks: pixel }`. A part larger
than its room is drawn as built in, since it would cover its row or the
next lane.

A user can choose a set of status symbols instead (`status-symbols` in the
config). It replaces a sheet's `mark-` and `row-` parts for a tab's state,
in the theme's colours, and nothing else; `mark-job` stays the sheet's.

The shipped themes' sheets are in `themes/icons/`, a day and a night each,
generated by the `icons_*.py` scripts in `scripts/sprites/`:

| Theme | Containers | Dev servers | Jobs | Runs | Commits |
| --- | --- | --- | --- | --- | --- |
| `fantasy` | a gold-bound treasure chest | a wizard's tower, lit at its windows | an hourglass | scrying glasses | gems, compass stars, a set ring |
| `cyberpunk` | a cargo pod banded in neon | a rack of blades | a holographic dial | CRTs | chips, bolts, a socket |
| `cozy` | a picnic basket | a dresser, lit at its knobs | a kitchen clock with cat's ears | embroidery hoops | buttons, hearts |

## Pixel art

A terminal renderer is already a tile engine, so the grid itself can be
pixel art:

```bash
scry --size 12 --pixelize --pixel-scale 2   # 1-bit from any font
scry --bdf ~/fonts/cozette.bdf --pixel-scale 2
```

The same in a theme or the config: `pixel-mode = threshold`,
`pixel-scale = 2`, `bitmap-font = ~/fonts/cozette.bdf`.

- **BDF fonts** are the format the classic terminal pixel fonts ship in
  (Cozette, Creep, Tamzen, Terminus). Pixels, not outlines: the designer
  already decided what every character looks like at this exact size.
- **Pixelize** hard-thresholds any font's coverage to one bit, so
  pixel-art text needs no font file. It is not a substitute for a designed
  bitmap font -- a threshold cannot recover what a designer decides at
  6x11 -- but it works with whatever is installed, for every codepoint.
- **Pixel scale** draws the grid at its native cell size and magnifies it
  with nearest-neighbour sampling. Integers only: any other factor
  resamples the grid, which is the one thing pixel art cannot survive.

Known limits: emoji pass through in colour and at full resolution, because
thresholding them makes blobs. A bitmap font maps codepoints rather than
grapheme clusters, so combining marks fall back to the base character.
