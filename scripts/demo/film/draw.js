// What every piece of the film is drawn with: the takes, the camera, the
// words, the crystal ball and the city of commits. A frame depends on its time
// alone: nothing here is carried from one to the next.

import { drawOrb, NIGHT, step, clamp } from "/site/orb.js";
import { mist } from "./mist.js";
import { stage, project } from "./stage.js";
import { BEAT } from "./times.js";

export const FPS = 30, W = 1920, H = 1080;
export const PAGE = "#16151d", TEXT = "#e4e2ec", DIM = "#8e8b9c", ACCENT = "#a690ff";
export const canvas = document.getElementById("screen");
export const ctx = canvas.getContext("2d");

export const mix = (a, b, by) => a + (b - a) * by;
export const ease = (from, to, t) => step(from, to, t);

export { clamp };

// --- The takes -------------------------------------------------------------------

// video.sh's frames.ffconcat gives each frame the time until the next.
async function openTake(name) {
  const list = await (await fetch(`/takes/${name}/frames.ffconcat`)).text();
  const frames = [];
  let at = 0;
  for (const line of list.split("\n")) {
    if (line.startsWith("file")) frames.push({ file: line.split("'")[1], at });
    if (line.startsWith("duration")) at += Number(line.split(" ")[1]);
  }
  const kept = new Map();
  return async (t) => {
    let index = frames.findLastIndex((frame) => frame.at <= t);
    index = clamp(index, 0, frames.length - 1);
    if (!kept.has(index)) {
      if (kept.size > 3) { const [old] = kept.keys(); kept.get(old).close(); kept.delete(old); }
      const data = await (await fetch(`/takes/${name}/${frames[index].file}`)).blob();
      kept.set(index, await createImageBitmap(data));
    }
    return kept.get(index);
  };
}

// --- The camera ------------------------------------------------------------------

// Where it looks at `t`: keys are [t, x, y, width, tilt, yaw, roll], as
// stage.js has them. It flows through them without stopping (a Catmull-Rom
// curve through uneven times) and is still moving at a cut. Widths go by
// ratio, so a zoom feels even.
const NAMES = ["x", "y", "width", "tilt", "yaw", "roll"];
export function camera(keys, t) {
  const at = clamp(t, keys[0][0], keys.at(-1)[0]);
  let i = keys.findLastIndex((key) => key[0] <= at);
  i = clamp(i, 0, keys.length - 2);
  const value = (key, n) => (n === 2 ? Math.log(key[3]) : key[n + 1] ?? 0);
  const slope = (k, n) => {
    const a = keys[Math.max(0, k - 1)], b = keys[Math.min(keys.length - 1, k + 1)];
    return (value(b, n) - value(a, n)) / (b[0] - a[0]);
  };
  const long = keys[i + 1][0] - keys[i][0], s = (at - keys[i][0]) / long;
  return Object.fromEntries(NAMES.map((name, n) => {
    const v = (2 * s ** 3 - 3 * s ** 2 + 1) * value(keys[i], n) + (s ** 3 - 2 * s ** 2 + s) * long * slope(i, n)
      + (3 * s ** 2 - 2 * s ** 3) * value(keys[i + 1], n) + (s ** 3 - s ** 2) * long * slope(i + 1, n);
    return [name, n === 2 ? Math.exp(v) : v];
  }));
}

// A small push in on each beat, that eases off before the next.
export const pulse = (t, much = 0.012) => 1 - much * Math.exp(-(t % (BEAT * 2)) * 7);
export const pushed = (view, by) => ({ ...view, width: view.width * by });

// Four corners of the take as a shape on the screen, each [x, y, lift].
export function patch(view, points, colour) {
  ctx.beginPath();
  points.forEach(([x, y, lift = 0], i) => ctx[i ? "lineTo" : "moveTo"](...project(view, x, y, lift)));
  ctx.closePath();
  ctx.fillStyle = colour;
  ctx.fill();
}

// Pixel corners that close round part of a take, as the website's magic missile
// marks what it hits. They float a little above the window. `closed` is 0 to 1.
export function corners(view, [x, y, width, height], closed, dot = 4) {
  if (closed <= 0) return;
  const arm = 6 * dot, off = (1 - closed) * 70, lift = 10 + (1 - closed) * 120;
  ctx.save();
  ctx.globalAlpha = Math.min(1, closed * 2);
  for (const sx of [1, -1]) for (const sy of [1, -1]) {
    const cx = sx > 0 ? x - off : x + width + off, cy = sy > 0 ? y - off : y + height + off;
    for (const [w, h] of [[arm, dot], [dot, arm]]) {
      patch(view, [[cx, cy, lift], [cx + sx * w, cy, lift], [cx + sx * w, cy + sy * h, lift], [cx, cy + sy * h, lift]], "#cec2ff");
    }
  }
  ctx.restore();
}

// --- Moving panes ----------------------------------------------------------------

// What the app shows while a pane is moved (PaneDragOverlay.swift), which its
// own capture leaves out: a sheet over the panes with a rounded hole for each,
// a slot where a drop would go, and a card, the picture of what is held.
// Rectangles are [x, y, width, height] in the take's pixels, two to a point.
export function onTake(view, draw) {
  const near = W / view.width;
  ctx.save();
  ctx.translate(W / 2, H / 2);
  ctx.scale(near, near);
  ctx.translate(-view.x, -view.y);
  draw(ctx);
  ctx.restore();
}
const rounded = (rect, radius) => { ctx.beginPath(); ctx.roundRect(...rect, Math.max(0, radius)); };
export function sheet(area, holes, radius, alpha) {
  ctx.globalAlpha = alpha;
  ctx.beginPath();
  ctx.rect(...area);
  for (const hole of holes) ctx.roundRect(...hole, radius);
  ctx.fillStyle = "#0c0c10";
  ctx.fill("evenodd");
  ctx.strokeStyle = "rgba(228, 226, 236, 0.16)";
  ctx.lineWidth = 2;
  for (const hole of holes) { rounded(hole, radius); ctx.stroke(); }
  ctx.globalAlpha = 1;
}
export function slot(rect, alpha) {
  ctx.globalAlpha = alpha;
  rounded(rect, 22);
  ctx.fillStyle = "rgba(166, 144, 255, 0.22)";
  ctx.fill();
  ctx.strokeStyle = ACCENT;
  ctx.lineWidth = 4;
  ctx.stroke();
  ctx.globalAlpha = 1;
}
export function card(image, from, rect, alpha) {
  if (alpha <= 0) return;
  ctx.save();
  ctx.globalAlpha = alpha;
  ctx.shadowColor = "rgba(0, 0, 0, 0.6)";
  ctx.shadowBlur = 40;
  ctx.shadowOffsetY = 12;
  rounded(rect, 22);
  ctx.fillStyle = PAGE;
  ctx.fill();
  ctx.shadowColor = "transparent";
  ctx.save();
  ctx.clip();
  ctx.drawImage(image, ...from, ...rect);
  ctx.restore();
  ctx.strokeStyle = "rgba(228, 226, 236, 0.3)";
  ctx.lineWidth = 2;
  ctx.stroke();
  ctx.restore();
}

// The pointer, in the film's own pixels. `pressed` is from 0 to 1.
const POINTER = ["#", "##", "#.#", "#..#", "#...#", "#....#", "#.....#", "#......#", "#.......#", "#........#", "#.....#####", "#..#..#", "#.# #..#", "##  #..#", "#    #..#", "     ###"];
export function pointer(view, x, y, pressed = 0) {
  const near = W / view.width, size = 4 - pressed, left = W / 2 + (x - view.x) * near, top = H / 2 + (y - view.y) * near;
  POINTER.forEach((row, j) => [...row].forEach((dot, i) => {
    if (dot === " ") return;
    ctx.fillStyle = dot === "#" ? "#0c0c10" : "#ffffff";
    ctx.fillRect(left + i * size, top + j * size, size + 0.3, size + 0.3);
  }));
}

// --- The city --------------------------------------------------------------------

// The history's skyline as the take drew it, read back building by building:
// where the first stands, how far apart they are, how wide, and the size of an
// art pixel. Then each is folded up out of the window on its own beat.
const CITY = { x: 464, foot: 1080, step: 12, wide: 8, dot: 4, count: 24, tall: 11 };
let city = null;
async function readCity() {
  const image = await takes.dashboard(0.5);
  const still = new OffscreenCanvas(image.width, image.height).getContext("2d");
  still.drawImage(image, 0, 0);
  const at = (x, y) => [...still.getImageData(x, y, 1, 1).data.slice(0, 3)];
  const ground = at(CITY.x + CITY.wide + 2, CITY.foot - 6);
  const same = (c) => c.every((v, i) => Math.abs(v - ground[i]) < 10);
  city = { ground: `rgb(${ground})`, buildings: [] };
  for (let i = 0; i < CITY.count; i++) {
    const cells = [];
    for (let up = 0; up < CITY.tall; up++) for (let across = 0; across < CITY.wide / CITY.dot; across++) {
      const colour = at(CITY.x + i * CITY.step + across * CITY.dot + 2, CITY.foot - up * CITY.dot - 2);
      if (!same(colour)) cells.push({ up, across, colour });
    }
    if (cells.length) city.buildings.push({ x: CITY.x + i * CITY.step, cells, tall: 1 + Math.max(...cells.map((c) => c.up)) });
  }
}
const shade = (colour, by) => `rgb(${colour.map((v) => Math.min(255, Math.round(v * by)))})`;

export function drawCity(view, risen) {
  const { dot, wide, foot } = CITY, left = CITY.x - 2, right = CITY.x + CITY.count * CITY.step;
  patch(view, [[left, foot - CITY.tall * dot], [right, foot - CITY.tall * dot], [right, foot], [left, foot]], city.ground);
  // From the sides inwards, so the nearer one covers the one behind it.
  const order = city.buildings.map((b, i) => ({ ...b, up: risen(i) })).sort((a, b) => Math.abs(b.x - view.x) - Math.abs(a.x - view.x));
  for (const { x, cells, tall, up } of order) {
    // Flat on the window at 0; upright at 1, a little past it on the way.
    const turn = up * Math.PI / 2, stretch = 1 + 0.45 * Math.min(1, up);
    const point = (across, height, back = 0) => [x + across, foot - height * stretch * Math.cos(turn) - back, height * stretch * Math.sin(turn)];
    const deep = wide * Math.min(1, up);
    const from = x + wide / 2 > view.x ? 0 : wide; // which side can be seen
    if (up > 0.02) {
      for (const { up: row, across, colour } of cells) {
        if (across !== (from ? wide / dot - 1 : 0)) continue;
        patch(view, [point(from, row * dot), point(from, (row + 1) * dot + 0.15), point(from, (row + 1) * dot + 0.15, deep), point(from, row * dot, deep)], shade(colour, 0.5));
      }
      const roof = cells.find((c) => c.up === tall - 1).colour;
      patch(view, [point(0, tall * dot), point(wide, tall * dot), point(wide, tall * dot, deep), point(0, tall * dot, deep)], shade(roof, 1.25));
    }
    for (const { up: row, across, colour } of cells) {
      patch(view, [point(across * dot, row * dot), point((across + 1) * dot + 0.12, row * dot), point((across + 1) * dot + 0.12, (row + 1) * dot + 0.15),
        point(across * dot, (row + 1) * dot + 0.15)], shade(colour, 1));
    }
  }
}

// --- Words -----------------------------------------------------------------------

// One line at the foot of the shot, on the page's colour fading up behind it.
// The words on the film are in the website's headline font. Its pixels are an
// eighteenth of its size, so sizes are multiples of 18 and every pixel is whole.
export function say(words, t, from, to, { page = "22, 21, 29", text = TEXT } = {}) {
  const there = ease(from, from + 0.45, t) * (1 - ease(to - 0.4, to, t));
  if (there <= 0) return;
  ctx.save();
  ctx.globalAlpha = there;
  const fade = ctx.createLinearGradient(0, H - 260, 0, H);
  fade.addColorStop(0, `rgba(${page}, 0)`);
  fade.addColorStop(0.6, `rgba(${page}, 0.8)`);
  fade.addColorStop(1, `rgba(${page}, 0.97)`);
  ctx.fillStyle = fade;
  ctx.fillRect(0, H - 260, W, 260);
  ctx.font = "90px Pixel";
  ctx.textAlign = "left";
  ctx.fillStyle = text;
  ctx.fillText(words, 96, H - 70 + Math.round((1 - ease(from, from + 0.6, t)) * 3) * 5);
  ctx.restore();
}

export function centred(words, font, colour, y, alpha) {
  if (alpha <= 0) return;
  ctx.save();
  ctx.globalAlpha = alpha;
  ctx.font = font;
  ctx.fillStyle = colour;
  ctx.textAlign = "center";
  ctx.fillText(words, W / 2, y);
  ctx.restore();
}

// --- The ball --------------------------------------------------------------------

// The icon's drawing without its square or its mist, only the ball and its
// stand, as [column, row, colour] of its art pixels: the film has mist of its
// own. A gust is how orb.js clears it.
export function ballArt(t, { drift = t * 0.35, rise = 0 } = {}) {
  const art = drawOrb(NIGHT, { drift, rise, gust: 0.55, stir: null, cursor: true, light: { x: -0.52 + 0.12 * Math.sin(t * 0.8), y: -0.6 } });
  return art.map((colour, i) => [i % 40, Math.floor(i / 40), colour]).filter(([column, row, colour]) => colour
    && (Math.hypot((column + 0.5) / 40 - 0.5, (row + 0.5) / 40 - 0.425) < 0.31 || NIGHT.neck.includes(colour) || NIGHT.foot.includes(colour)));
}
export function ball(t, x, y, size, state) {
  const dot = size / 40;
  for (const [column, row, colour] of ballArt(t, state)) {
    const left = Math.round(x + column * dot), top = Math.round(y + row * dot);
    const right = Math.round(x + (column + 1) * dot), bottom = Math.round(y + (row + 1) * dot);
    if (right < 0 || bottom < 0 || left > W || top > H) continue;
    ctx.fillStyle = colour;
    ctx.fillRect(left, top, right - left, bottom - top);
  }
}

export const BALL = 520, BALL_X = (W - BALL) / 2, BALL_Y = 96;

export const page = (colour = PAGE) => { ctx.fillStyle = colour; ctx.fillRect(0, 0, W, H); };

// What the window floats over: the mist far below, dim.
export function depths(t, { cover = 0.3, colours, colour = PAGE } = {}) {
  page(colour);
  mist(ctx, t * 1.6, { cover, colours });
  ctx.globalAlpha = 0.5;
  page(colour);
  ctx.globalAlpha = 1;
}

export const THEMES = ["scry", "cozy", "cyberpunk", "fantasy", "red-alert"];
export const takes = {};
export async function load() {
  await Promise.all([document.fonts.load("216px Pixel"),
    ...["agent", "tests", "tabs", "dashboard", "tiles-1", "tiles-2", "tiles-3", "tiles-4", ...THEMES.map((name) => `theme-${name}`)].map(async (name) => { takes[name] = await openTake(name); })]);
  await readCity();
}
