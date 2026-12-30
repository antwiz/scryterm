// The app's icon at the top of the page, moving. It is the drawing in
// scripts/app/icon.py, at rest pixel for pixel (scripts/site-icons.sh --check):
// a crystal ball in mist, forty art pixels across, shaded with an ordered
// dither. Here its mist drifts and parts round the pointer, the light on the
// ball leans towards it, and a click blows the mist open.
//
// It is a link to the terminal below, and the plain picture without this
// script. Under reduced motion it is drawn once and holds still.

const GRID = 40;
const CX = 0.5, CY = 0.425, R = 0.31;
const FPS = 24;
const AWAKE = 6; // seconds it goes on moving after it was last stirred
const BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]];
const LIGHT = { x: -0.52, y: -0.6 }; // where the icon is lit from

// Darkest to lightest, as in icon.py.
export const NIGHT = {
  sky: ["#16151d", "#2b2446", "#4a3a96", "#7560d6"],
  ball: ["#3f2f8a", "#7560d6", "#a690ff", "#cec2ff", "#f4f0ff"],
  rim: "#3f2f8a",
  mist: ["#3f2f8a", "#7560d6", "#a690ff", "#cec2ff", "#f4f0ff"],
  neck: ["#4a4756", "#8e8b9c", "#cfcbdc"],
  foot: ["#33303f", "#6a6678", "#9a96a8"],
  prompt: "#16151d",
  glint: "#ffffff",
};
export const DAY = {
  sky: ["#e8e1fc", "#d3c8f8", "#b9a8f6", "#9d86f2"],
  ball: ["#3f2f8a", "#6a55d2", "#917cf4", "#bbaaff", "#f0ebff"],
  rim: "#3f2f8a",
  mist: ["#a898ee", "#c6b9f7", "#ded6fc", "#f4f0ff", "#ffffff"],
  neck: ["#5a5668", "#8e8b9c", "#cfcbdc"],
  foot: ["#4a4756", "#7b778a", "#aaa6b8"],
  prompt: "#16151d",
  glint: "#ffffff",
  edge: "#a08cf0",
};

export const clamp = (v, low = 0, high = 1) => Math.min(high, Math.max(low, v));
export const threshold = (x, y) => (BAYER[y % 4][x % 4] + 0.5) / 16;

function lattice(x, y, seed) {
  let n = (Math.imul(x, 374761393) + Math.imul(y, 668265263) + Math.imul(seed, 982451653)) >>> 0;
  n = Math.imul(n ^ (n >>> 13), 1274126177) >>> 0;
  return ((n ^ (n >>> 16)) & 0xffff) / 65535;
}

function noise(x, y, seed) {
  const a = Math.floor(x), b = Math.floor(y);
  let f = x - a, g = y - b;
  f = f * f * (3 - 2 * f);
  g = g * g * (3 - 2 * g);
  return (lattice(a, b, seed) * (1 - f) + lattice(a + 1, b, seed) * f) * (1 - g)
    + (lattice(a, b + 1, seed) * (1 - f) + lattice(a + 1, b + 1, seed) * f) * g;
}

export const cloud = (x, y, seed) => 0.55 * noise(x, y, seed) + 0.3 * noise(2 * x, 2 * y, seed + 1) + 0.15 * noise(4 * x, 4 * y, seed + 2);

export function step(a, b, v) {
  const t = clamp((v - a) / (b - a));
  return t * t * (3 - 2 * t);
}

function dither(tones, v, x, y) {
  const p = clamp(v) * (tones.length - 1);
  const i = Math.min(Math.trunc(p), tones.length - 2);
  return tones[p - i > threshold(x, y) ? i + 1 : i];
}

// Smoke drawn out sideways. `drift` carries its strands along.
function wisps(u, v, seed, drift) {
  const a = cloud(u * 2.4 + seed - drift, v * 3.2, seed);
  const b = cloud(u * 3.1 + drift * 0.6, v * 3.6 + seed, seed + 5);
  return step(0.34, 0.66, cloud(u * 2.6 + 2.2 * a, v * 7.5 + 2.6 * b, seed + 9));
}

const REST = { drift: 0, light: LIGHT, rise: 0, stir: null, gust: 0, cursor: true };

function pixel(x, y, tones, { drift, light, rise, stir, gust }) {
  const u = (x + 0.5) / GRID, v = (y + 0.5) / GRID;
  if (Math.abs(2 * u - 1) ** 5 + Math.abs(2 * v - 1) ** 5 > 1) return null;
  const away = Math.hypot(u - CX, v - CY);
  const side = step(0.12, 0.5, Math.abs(u - 0.5));
  // Where the pointer or a gust has pushed the mist aside.
  let clear = 1;
  if (stir) clear -= stir.much * step(0.24, 0.05, Math.hypot(u - stir.x, v - stir.y));
  if (gust) clear *= 1 - step(gust * 1.1, gust * 1.1 - 0.3, Math.hypot(u - CX, v - 0.75)) * step(1, 0.55, gust);

  const haze = cloud(u * 3 + 1.6 * cloud(u * 2.2 - drift * 0.5, v * 4, 12), v * 7.5, 3);
  const halo = (0.42 + 0.1 * rise) * step(0.26, 0, away - R) * (0.55 + 0.9 * haze);
  const behind = 0.75 * step(0.49 - 0.12 * side - 0.08 * rise, 0.9, v) * (0.12 + 0.95 * wisps(u, v, 23, drift * 0.7))
    * (0.35 + 0.65 * step(0, 0.09, away - R)) * clear;
  let colour = dither(tones.sky, halo + behind, x, y);

  const gx = u * 40, gy = v * 40;
  if (gy >= 28.2 && gy < 31 && Math.abs(gx - 20) < 6.5) colour = dither(tones.neck, 0.75 - (gx - 14) / 14 - (gy - 28) * 0.05, x, y);
  else if (gy >= 31 && gy < 33.5 && Math.abs(gx - 20) < 9.5) colour = dither(tones.foot, 0.8 - (gx - 10) / 19, x, y);

  if (away < R) {
    const nx = (u - CX) / R, ny = (v - CY) / R;
    const lit = light.x * nx + light.y * ny + 0.6 * Math.sqrt(Math.max(0, 1 - nx * nx - ny * ny));
    const swirl = cloud(u * 5 + 2.4 * cloud(u * 4 - drift, v * 5, 7), v * 9, 9);
    colour = dither(tones.ball, 0.29 + 0.05 * rise + 0.36 * lit + 0.75 * (swirl - 0.5) * step(-0.1, 0.7, ny), x, y);
    if (away > R - 1.05 / GRID) colour = tones.rim;
  }

  const top = 0.69 - 0.16 * side - 0.05 * rise;
  const deep = step(top, top + 0.27, v);
  const strand = wisps(u, v, 43, drift);
  let cover = deep * (0.26 + 0.9 * strand) * step(1.0, 1.5, Math.hypot((u - 0.5) / 0.2, (v - 0.45) / 0.13)) * clear;
  if (away < R) cover *= 0.75;
  if (cover > 0.1 && Math.min(1, cover * 1.05) > threshold(x + 1, y + 2)) {
    colour = dither(tones.mist, 0.06 + deep * (0.16 + 0.62 * strand), x + 2, y + 1);
  }
  return colour;
}

// The icon as GRID x GRID colours, row by row, null where it is clear.
export function drawOrb(tones, state = REST) {
  const art = [];
  for (let y = 0; y < GRID; y++) for (let x = 0; x < GRID; x++) art.push(pixel(x, y, tones, state));
  if (tones.edge) {
    const inside = (x, y) => x >= 0 && y >= 0 && x < GRID && y < GRID && art[y * GRID + x] !== null;
    const rim = [];
    for (let y = 0; y < GRID; y++) for (let x = 0; x < GRID; x++) {
      if (inside(x, y) && !(inside(x - 1, y) && inside(x + 1, y) && inside(x, y - 1) && inside(x, y + 1))) rim.push(y * GRID + x);
    }
    for (const at of rim) art[at] = tones.edge;
  }
  const block = (left, top, width, height, colour) => {
    for (let y = top; y < top + height; y++) art.fill(colour, y * GRID + left, y * GRID + left + width);
  };
  const shine = [Math.round((state.light.x - LIGHT.x) * 12), Math.round((state.light.y - LIGHT.y) * 12)];
  block(12 + shine[0], 8 + shine[1], 3, 1, tones.glint);
  block(11 + shine[0], 9 + shine[1], 2, 2, tones.glint);
  for (let i = 0; i < 5; i++) {
    block(13 + i, 13 + i, 3, 1, tones.prompt);
    block(13 + i, 21 - i, 3, 1, tones.prompt);
  }
  if (state.cursor) block(21, 19, 6, 3, tones.prompt);
  return art;
}

// --- On the page -----------------------------------------------------------------

const rgb = (colour) => (colour[0] === "#"
  ? [1, 3, 5].map((i) => parseInt(colour.slice(i, i + 2), 16))
  : colour.match(/[\d.]+/g).slice(0, 3).map((c) => Number(c) * (colour.startsWith("color(") ? 255 : 1)));
const mix = (a, b, by) => a.map((c, i) => Math.round(c + (b[i] - c) * by));

// The same roles from another theme's page and accent.
function themed(page, accent, day) {
  const dark = [22, 21, 29], white = [255, 255, 255];
  const tone = (end, by) => mix(accent, end, by);
  const stand = day ? DAY : NIGHT;
  return {
    ...stand,
    sky: day ? [tone(white, 0.86), tone(white, 0.72), tone(white, 0.54), tone(white, 0.34)] : [page, mix(page, accent, 0.15), mix(page, accent, 0.36), mix(page, accent, 0.66)],
    ball: day ? [tone(dark, 0.4), tone(white, 0.06), tone(white, 0.3), tone(white, 0.56), tone(white, 0.88)] : NIGHT_BALL(tone, dark, white),
    rim: tone(dark, day ? 0.4 : 0.58),
    mist: day ? [tone(white, 0.44), tone(white, 0.62), tone(white, 0.78), tone(white, 0.92), white] : NIGHT_BALL(tone, dark, white),
    ...(day && { edge: tone(white, 0.36) }),
  };
}
const NIGHT_BALL = (tone, dark, white) => [tone(dark, 0.58), tone(dark, 0.28), tone(white, 0), tone(white, 0.46), tone(white, 0.86)];

export function startOrb(link, { still }) {
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = GRID;
  canvas.setAttribute("aria-hidden", "true");
  const pen = canvas.getContext("2d");
  if (!pen) return null;
  link.replaceChildren(canvas);
  const image = pen.createImageData(GRID, GRID);

  let tones = null;
  let state = { ...REST, light: { ...LIGHT } };
  let aim = LIGHT;           // where the light is leaning to
  let pointer = null;        // over the icon, in its own units
  let hot = false;           // under the pointer or holding the keyboard
  let struck = -Infinity;
  let stirred = -Infinity;
  let before = 0;
  let timer = 0;
  let seen = true;

  // The icon's own colours in the app's default theme, and the theme's in
  // another. While the demo waits on the reader, the glass is the waiting colour.
  function recolour() {
    const root = document.documentElement.dataset;
    const day = root.page === "day";
    const style = getComputedStyle(canvas);
    const plain = (root.theme ?? "scry") === "scry" && !document.documentElement.style.getPropertyValue("--accent");
    tones = plain ? { ...(day ? DAY : NIGHT) } : themed(rgb(style.borderTopColor), rgb(style.color), day);
    if (link.dataset.mood === "waiting") {
      const { ball, rim } = themed(rgb(style.borderTopColor), rgb(style.outlineColor), day);
      Object.assign(tones, { ball, rim });
    }
    for (const [role, value] of Object.entries(tones)) {
      const parse = (c) => (typeof c === "string" ? rgb(c) : c);
      tones[role] = Array.isArray(value) && typeof value[0] !== "number" ? value.map(parse) : parse(value);
    }
    paint();
  }

  function paint() {
    drawOrb(tones, state).forEach((colour, i) => {
      if (colour) image.data.set(colour, i * 4);
      image.data[i * 4 + 3] = colour ? 255 : 0;
    });
    pen.putImageData(image, 0, 0);
  }

  function frame() {
    timer = 0;
    const now = performance.now() / 1000;
    const pace = Math.min(now - before, 0.1);
    before = now;
    // It slows to a stop, with its cursor lit.
    const left = clamp((stirred + AWAKE - now) / 2.5);
    const ease = (from, to, rate) => from + (to - from) * (1 - Math.exp(-pace * rate));
    state.drift += pace * (0.09 + 0.22 * state.rise) * left;
    state.rise = ease(state.rise, hot ? 1 : 0, 5);
    state.light = { x: ease(state.light.x, aim.x, 7), y: ease(state.light.y, aim.y, 7) };
    const much = ease(state.stir?.much ?? 0, pointer ? 1 : 0, pointer ? 9 : 2.5);
    const at = pointer ?? state.stir;
    state.stir = at && much > 0.01 ? { x: at.x, y: at.y, much } : null;
    state.gust = now - struck < 0.9 ? (now - struck) / 0.9 : 0;
    state.cursor = left < 0.2 || !hot || now % 1 < 0.55;
    paint();
    // A pointer left lying on it keeps its hole in the mist, not the frames.
    if (left > 0 || state.gust || (state.stir && !pointer)) timer = setTimeout(() => requestAnimationFrame(frame), 1000 / FPS - 8);
  }

  function wake() {
    stirred = performance.now() / 1000;
    if (still || timer || !seen || document.hidden) return;
    before = stirred;
    timer = setTimeout(() => requestAnimationFrame(frame), 0);
  }

  recolour();
  new MutationObserver(recolour).observe(document.documentElement, { attributeFilter: ["data-theme", "data-page", "style"] });
  new MutationObserver(recolour).observe(link, { attributeFilter: ["data-mood"] });
  if (still) return null;

  new IntersectionObserver(([entry]) => {
    seen = entry.isIntersecting;
    if (seen) wake();
    else {
      pointer = null;
      stirred = -Infinity; // Nobody is looking, so it only finishes what it was at.
    }
  }).observe(link);
  addEventListener("pointermove", (event) => {
    if (!seen || event.pointerType === "touch") return;
    const box = canvas.getBoundingClientRect();
    const x = (event.clientX - box.x) / box.width, y = (event.clientY - box.y) / box.height;
    // The light leans towards the pointer, from as far as it can be.
    const reach = Math.max(0.5, Math.hypot(x - CX, y - CY));
    aim = { x: ((x - CX) / reach) * 0.62, y: ((y - CY) / reach) * 0.62 };
    pointer = x > 0 && x < 1 && y > 0 && y < 1 ? { x, y } : null;
    wake();
  }, { passive: true });
  document.documentElement.addEventListener("pointerleave", () => {
    pointer = null;
    aim = LIGHT;
    wake();
  });
  const warm = (on) => () => {
    hot = on;
    wake();
  };
  link.addEventListener("pointerenter", warm(true));
  link.addEventListener("pointerleave", warm(false));
  link.addEventListener("focus", warm(true));
  link.addEventListener("blur", warm(false));
  wake();
  return {
    // The mist blown open, for a click.
    open() {
      struck = performance.now() / 1000;
      wake();
    },
  };
}
