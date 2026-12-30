// The film in pieces. Each is a shot that stands by itself: a whole number of
// bars long, drawn from its own time, with its own sounds and a mood for the
// music under it (music.js). cuts.json puts them in order; studio.mjs is for
// playing with the order. A new piece needs only an entry here. The window lies
// back in the agent's, the city's and the themes'; in the others it faces the
// camera.
//
//   bars   its length; a bar is two seconds, and four beats
//   mood   mist, reveal, rise, drive, full, breath, stabs or home
//   draw   draws the moment `t` seconds into it
//   cues   its sounds: cue(t, name, ...) plays one of the website's, and
//          sea(t, level) turns the wind up or down

import { mist, tones } from "./mist.js";
import { stage, project } from "./stage.js";
import { glass } from "./glass.js";
import { agentTake, testsTake, LINES, WRITES, READ } from "./times.js";
import { W, H, ctx, PAGE, TEXT, DIM, ACCENT, BALL, BALL_X, BALL_Y, THEMES, takes, mix, ease, clamp,
  camera, pulse, pushed, corners, say, centred, ball, ballArt, drawCity, page, depths, onTake, sheet, slot, card, pointer } from "./draw.js";

// A number from 0 to 1 that is always the same for the same `i`.
const chance = (i, salt = 0) => { const v = Math.sin(i * 127.1 + salt * 311.7) * 43758.5453; return v - Math.floor(v); };
const hex = (colour) => [1, 3, 5].map((i) => parseInt(colour.slice(i, i + 2), 16));
const blend = (a, b, by) => `#${hex(a).map((v, i) => Math.round(mix(v, hex(b)[i], by)).toString(16).padStart(2, "0")).join("")}`;

const name = (there, y = 728) => centred("Scry", "216px Pixel", ACCENT, y, there);
const line = (there) => centred("A visual terminal for agentic work", "90px Pixel", TEXT, 828, there);

// The app's five themes at night: name, page and accent, for what is round them.
const LOOKS = {
  scry: ["Scry", "#16151d", "#a690ff"],
  cozy: ["Cozy Corner", "#1f1714", "#e89a8c"],
  cyberpunk: ["Neon Sublevel", "#07060f", "#ff2e88"],
  fantasy: ["Candlelit Scriptorium", "#140d07", "#e3b862"],
  "red-alert": ["Red Alert", "#140405", "#ff5a3c"],
};
const looks = Object.fromEntries(Object.entries(LOOKS).map(([key, [label, dark, accent]]) => {
  const light = hex(accent).map((v) => v / 255);
  return [key, {
    label, dark, accent,
    mist: tones(blend(dark, accent, 0.05), blend(dark, accent, 0.14), blend(dark, accent, 0.36), blend(dark, accent, 0.66), accent),
    slab: { edge: light.map((v) => v * 0.55), glow: light.map((v) => v * 0.8) },
  }];
}));

// --- Code into the crystal ball --------------------------------------------------

const CODE = "const await => {} () [] ; + - 0 1 if else return fn let diff git push test pass src main.rs * / < > = ! ? $ # & | ~ ^ % : , .".split("").filter((c) => c !== " ");
function letters(t) {
  page();
  mist(ctx, t, { cover: mix(1, 0.12, ease(0.2, 2.6, t)), bank: 0.24 * ease(1.5, 3, t) });
  const art = ballArt(t, { rise: 1 }), dot = BALL / 40;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  // Characters adrift in the mist, coming past the camera. One for each art
  // pixel of the ball goes to its place and turns into it; the rest fly by.
  const loose = 620;
  const drawn = [];
  for (let i = 0; i < art.length + loose; i++) {
    const [column, row, colour] = art[i] ?? [];
    const angle = chance(i, 1) * Math.PI * 2 + t * 0.12, wide = 0.35 + 2.3 * Math.sqrt(chance(i, 2));
    const z = 0.35 + ((chance(i, 3) * 5 - t * (1.0 + 0.25 * t) + 20) % 5);
    let x = W / 2 + Math.cos(angle) * wide / z * 1100, y = H / 2 + Math.sin(angle) * wide / z * 800;
    let size = 74 / z, alpha = clamp((5.2 - z) / 2.2) * clamp((z - 0.35) * 3);
    let settled = 0;
    if (colour) {
      const from = 0.9 + 1.7 * chance(i, 4) + 0.35 * (row / 40);
      const go = ease(from, from + 0.95, t);
      settled = ease(from + 0.8, from + 0.95, t);
      const tx = BALL_X + (column + 0.5) * dot, ty = BALL_Y + (row + 0.5) * dot;
      const swirl = Math.sin(go * Math.PI) * 190 * (chance(i, 5) - 0.25), turn = Math.atan2(ty - y, tx - x) + Math.PI / 2;
      x = mix(x, tx, go) + Math.cos(turn) * swirl;
      y = mix(y, ty, go) + Math.sin(turn) * swirl;
      size = mix(size, dot * 1.5, go);
      alpha = mix(alpha, 1, go);
    } else alpha *= 0.75 * (1 - ease(2.4, 3.4, t));
    if (alpha > 0.01) drawn.push({ z, x, y, size, alpha, settled, colour, i });
  }
  for (const { x, y, size, alpha, settled, colour, i } of drawn.sort((a, b) => b.z - a.z)) {
    ctx.globalAlpha = alpha;
    if (settled < 1) {
      ctx.font = `600 ${Math.min(size, 230)}px Menlo`;
      ctx.fillStyle = colour && settled > 0 ? "#f4f0ff" : i % 5 ? "#8e84c8" : i % 3 ? "#cec2ff" : "#6fd6c4";
      ctx.fillText(CODE[Math.floor(chance(i, 6) * CODE.length)], x, y);
    }
    if (settled > 0) {
      ctx.globalAlpha = settled;
      ctx.fillStyle = colour;
      ctx.fillRect(Math.round(x - dot / 2), Math.round(y - dot / 2), Math.ceil(dot), Math.ceil(dot));
    }
  }
  ctx.globalAlpha = 1;
  ctx.textBaseline = "alphabetic";
  if (t > 3.8) ball(t, BALL_X, BALL_Y, BALL, { rise: 1 });
  mist(ctx, t, { cover: 1 - ease(0, 0.6, t) });
}

// --- The name --------------------------------------------------------------------

function title(t) {
  page();
  mist(ctx, t + 4, { cover: 0.12, bank: 0.24 });
  ball(t + 4, BALL_X, BALL_Y, BALL, { rise: 1 });
  // The hit throws the mist outwards.
  const out = ease(0, 1.1, t);
  if (t < 1.1) mist(ctx, t + 4, { cover: 0.95 * (1 - out), hole: [0.5, 0.5, 0.34 + out * 1.2, 1], rush: [0.5, t * 0.6] });
  name(ease(0, 0.08, t));
  line(ease(0.9, 1.3, t));
}

function opening(t) {
  page();
  mist(ctx, t, { bank: 0.24 });
  ball(t, BALL_X, BALL_Y, BALL, { rise: ease(0.6, 2, t) });
  name(ease(1.9, 2.1, t));
  line(ease(2.8, 3.3, t));
  const open = ease(0.25, 2.5, t);
  mist(ctx, t, { cover: 1 - 0.15 * open, hole: [0.5, 0.46, 0.05 + open * 1.45, Math.min(1, t * 3)], rush: [0.5, Math.max(0, t - 0.25) * 0.5] });
}

// --- Into the ball ---------------------------------------------------------------

// What the ball shows: from when, the take, its time, and [x, y, width] of it.
const SEEN = [
  [0, "agent", 6.6, [2090, 420, 900]],
  [1, "tabs", 2, [330, 250, 900]],
  [1.5, "dashboard", 1, [580, 1010, 560]],
  [2, "theme-cyberpunk", 0, [1196, 760, 2500]],
  [2.5, "theme-fantasy", 0, [1196, 760, 2700]],
  [3, "agent", 1.6, [900, 330, 1500]],
];
async function lookIn(t) {
  page();
  mist(ctx, t + 8, { cover: 0.12 + 0.2 * ease(0, 1, t), bank: 0.24 });
  const near = ease(0, 1.1, t), through = clamp((t - 3) / 0.95) ** 2.6;
  const radius = mix(0.31 * BALL, 420, near) * (1 + 0.06 * clamp(t - 1, 0, 2)) * 3.6 ** through * (2 - pulse(t, 0.03));
  const x = W / 2, y = mix(BALL_Y + 0.425 * BALL, H / 2 - 20, near), size = radius / 0.31;
  ball(t + 8, x - size / 2, y - 0.425 * size, size, { rise: 1 });
  name(1 - ease(0, 0.25, t));
  line(1 - ease(0, 0.25, t));
  const [from, take, at, [lx, ly, wide]] = SEEN.findLast((seen) => seen[0] <= t);
  const next = SEEN.find((seen) => seen[0] > t)?.[0] ?? 99;
  const turning = Math.max(from ? 1 - ease(from, from + 0.22, t) : 0, ease(next - 0.16, next, t));
  glass(ctx, await takes[take](at + (t - from)), {
    centre: [x, y], radius: radius * 0.985, look: [lx + (t - from) * 40, ly, wide * (1 - (t - from) * 0.08) * mix(1, 0.75, through)],
    bend: 1 - ease(0.3, 1, through), mist: turning * 0.85, there: ease(0.3, 0.75, t), time: t,
  });
  if (t > 3.6) mist(ctx, t * 2, { cover: ease(3.6, 4, t) * 0.9, hole: [0.5, 0.5, 0.45, 1] });
}

// --- The agent, and its files ----------------------------------------------------

async function agent(t) {
  depths(t);
  const view = pushed(camera([
    [0, 1080, 90, 640, 62, -16, 4], [0.8, 905, 240, 930, 44, -6, 1], [1.6, 960, 285, 960, 42, -3, 0], [2.8, 1890, 285, 930, 42, 6, -1],
    [7.2, 2000, 320, 860, 46, 12, -2], [8.6, 1240, 620, 2420, 50, 4, -1], [10, 1190, 650, 2620, 42, -9, 1],
  ], t), pulse(t));
  stage(ctx, await takes.agent(agentTake(t)), view, { sheen: (t - 7.9) / 1.6 });
  mist(ctx, t, { bank: 0.15 + 0.1 * ease(7.5, 8.9, t) });
  if (t < 0.5) mist(ctx, t, { cover: 0.9 * (1 - ease(0, 0.5, t)), hole: [0.5, 0.5, 0.4 + t * 2, 1] });
  say("Watch an agent work.", t, 0.4, 2.1);
  say("Each file lights up as it's written.", t, 2.5, 7.5);
}

// --- Its tests, and yours --------------------------------------------------------

async function tests(t) {
  depths(t);
  const view = pushed(camera([[0, 900, 330, 1080], [1.2, 940, 335, 1040], [2.5, 1800, 380, 1040], [4, 1840, 385, 980]], t), pulse(t));
  stage(ctx, await takes.tests(testsTake(t)), view);
  mist(ctx, t, { bank: 0.15 });
  say("You run the tests.", t, 0.15, 1.9);
  say("The agent reads the results.", t, 2.2, 4);
}

// --- The tab that waits ----------------------------------------------------------

async function tabs(t) {
  depths(t);
  const view = pushed(camera([[0, 760, 400, 1560], [1.3, 560, 310, 1200], [2.5, 345, 200, 790], [4, 325, 195, 730]], t), pulse(t));
  stage(ctx, await takes.tabs(t), view);
  corners(view, [16, 162, 412, 72], ease(1.6, 2, t));
  mist(ctx, t, { bank: 0.15 });
  say("Every tab shows what its agent is doing.", t, 0.15, 1.75);
  say("This one is waiting for you.", t, 2, 4);
}

// --- Panes moved about -----------------------------------------------------------

// Where things stand in the takes tiles-1 to tiles-4, in their pixels.
const PANES = [440, 0, 1896, 1630], AGENT = [440, 0, 948, 1630], TESTS = [1390, 0, 946, 1630];
const ABOVE = [440, 0, 1896, 814], BELOW = [440, 816, 1896, 814];
// A section's button in the panel, the section, and the tile it becomes.
const POPS = [
  { at: 2.5, button: [2894, 636], from: [2338, 616, 598, 680], to: [1736, 0, 600, 1630] },
  { at: 3.5, button: [2894, 1044], from: [2338, 1024, 598, 606], to: [1736, 816, 600, 814] },
];
const GRAB = 0.5, DROP = 1.5, GRABBED = [1660, 24], PATH = [[0, 1960, 760], [0.45, ...GRABBED], [GRAB, ...GRABBED], [0.8, 1690, 560],
  [1.1, 1330, 1080], [1.35, 960, 1190], [1.6, 940, 1200], [2.4, ...POPS[0].button], [2.7, ...POPS[0].button], [3.4, ...POPS[1].button], [3.8, ...POPS[1].button], [5, 2560, 1440], [6, 2560, 1460]];
const inset = ([x, y, w, h], by = 10) => [x + by, y + by, w - by * 2, h - by * 2];
const between = (a, b, by) => a.map((v, i) => mix(v, b[i], by));
function pointing(t) {
  const i = Math.max(0, Math.min(PATH.length - 2, PATH.findLastIndex((key) => key[0] <= t)));
  const [[from, ...a], [to, ...b]] = [PATH[i], PATH[i + 1]];
  return between(a, b, i < 3 || i > 6 ? ease(from, to, t) : clamp((t - from) / (to - from)));
}
// What a drop would do at `t`: the slot, and what is left of the agent's pane.
function aimed(t) {
  const [x, y] = pointing(t), across = (x - AGENT[0]) / AGENT[2], down = y / AGENT[3];
  if (t < GRAB || across > 1) return { slot: [AGENT[0] + AGENT[2] / 2, 0, AGENT[2] / 2, AGENT[3]], there: 0, agent: AGENT };
  if (1 - across < 1 - down) return { slot: [AGENT[0] + AGENT[2] / 2, 0, AGENT[2] / 2, AGENT[3]], there: 1, agent: [AGENT[0], 0, AGENT[2] / 2, AGENT[3]] };
  return { slot: [AGENT[0], AGENT[3] / 2, AGENT[2], AGENT[3] / 2], there: 1, agent: [AGENT[0], 0, AGENT[2], AGENT[3] / 2] };
}
async function tiles(t) {
  depths(t);
  const view = pushed(camera([[0, 1560, 660, 2500], [0.5, 1500, 700, 2700], [1.3, 1420, 912, 3440], [1.9, 1500, 912, 3400], [2.6, 1960, 806, 2980], [3.7, 1980, 806, 2980], [4.8, 1468, 912, 3440], [6, 1468, 912, 3380]], t), pulse(t));
  const popped = POPS.filter(({ at }) => at <= t).length, take = t < DROP ? 1 : 2 + popped;
  stage(ctx, await takes[`tiles-${take}`](0), view, { sheen: (t - 4.6) / 1.3 });
  const first = await takes["tiles-1"](0), before = popped && await takes[`tiles-${take - 1}`](0);
  onTake(view, () => {
    const grabbed = [(GRABBED[0] - TESTS[0]) / TESTS[2], GRABBED[1] / TESTS[3]], small = [255, 440];
    const held = (at) => { const [x, y] = pointing(at), size = between([TESTS[2], TESTS[3]], small, ease(GRAB, GRAB + 0.2, at)); return [x - grabbed[0] * size[0], y - grabbed[1] * size[1], ...size]; };
    if (t >= GRAB && t < DROP) {
      // It slides from one place to the next: the mean of the last moments.
      const last = Array.from({ length: 9 }, (_, i) => aimed(t - i * 0.016)), there = last.reduce((sum, { there }) => sum + there, 0) / 9;
      const mean = (key, of) => [0, 1, 2, 3].map((i) => of.reduce((sum, one) => sum + one[key][i], 0) / of.length);
      const loose = ease(GRAB, GRAB + 0.16, t);
      sheet(PANES, [inset(mean("agent", last), 10 * loose), inset(TESTS, 10 * loose)], 22 * loose, loose);
      ctx.fillStyle = `rgba(12, 12, 16, ${0.6 * loose})`;
      ctx.fillRect(...inset(TESTS));
      if (there) slot(inset(mean("slot", last.filter((one) => one.there))), there);
      card(first, TESTS, held(t), 0.95 * loose);
    }
    const settled = ease(DROP, DROP + 0.3, t);
    if (t >= DROP && settled < 1) {
      sheet(PANES, [inset(ABOVE, 10 * (1 - settled)), inset(BELOW, 10 * (1 - settled))], 22 * (1 - settled), 1 - settled);
      const [x, y, w, h] = held(DROP), grown = mix(1, Math.min(BELOW[2] / w, BELOW[3] / h), settled);
      const [cx, cy] = between([x + w / 2, y + h / 2], [BELOW[0] + BELOW[2] / 2, BELOW[1] + BELOW[3] / 2], settled);
      card(first, TESTS, [cx - w * grown / 2, cy - h * grown / 2, w * grown, h * grown], 0.95 * (1 - ease(DROP + 0.12, DROP + 0.3, t)));
    }
    for (const { at, from, to } of POPS) {
      const gone = ease(at, at + 0.45, t);
      if (t < at || gone >= 1) continue;
      const [x, y] = between([from[0] + from[2] / 2, from[1] + from[3] / 2], [to[0] + to[2] / 2, to[1] + to[3] / 2], gone);
      card(before, from, [x - from[2] / 2, y - from[3] / 2, from[2], from[3]], 0.95 * (1 - ease(at + 0.25, at + 0.45, t)));
    }
  });
  const [landed, next] = [POPS[popped - 1], POPS[popped]];
  if (landed) corners(view, inset(landed.to, 14), ease(landed.at + 0.4, landed.at + 0.6, t) * (1 - ease((next?.at ?? 4.9) - 0.2, next?.at ?? 4.9, t)), 10);
  const down = t >= GRAB && t < DROP ? 1 : Math.max(...POPS.map(({ at }) => ease(at - 0.12, at, t) * (1 - ease(at + 0.04, at + 0.2, t))));
  if (t < 4.8) pointer(view, ...pointing(t), down);
  mist(ctx, t, { bank: 0.13 });
  say("Drag a terminal where you want it.", t, 0.2, 2.2);
  say("Give history and changes a tile of their own.", t, 2.5, 6);
}

// --- The commits stand up --------------------------------------------------------

async function city(t) {
  depths(t);
  const view = pushed(camera([
    [0, 480, 1060, 230, 58, -18, 3], [1.5, 570, 1050, 262, 64, -8, 1], [3, 670, 1046, 290, 62, 9, -2], [4.4, 1430, 800, 2960, 46, 4, -1], [6, 1464, 800, 3100, 40, -6, 1],
  ], t), pulse(t));
  stage(ctx, await takes.dashboard(t + 0.8), view, { sharp: view.width < 900, focus: 0.7, sheen: (t - 3.7) / 1.6 });
  const back = ease(3.5, 4.3, t);
  drawCity(view, (i) => {
    const s = t - 0.5 - i * 0.085;
    if (s <= 0) return 0;
    // Up past upright and back, and down again as the camera leaves.
    return Math.max(0, (1 + 0.16 * Math.exp(-s * 5) * Math.sin(s * 14)) * ease(0, 0.28, s) * (1 - back));
  });
  mist(ctx, t, { bank: 0.17 });
  say("Your commits, as a skyline.", t, 0.3, 3.2);
  say("Everything that changed, on one page.", t, 4, 6);
}

// --- The window in layers --------------------------------------------------------

// A part of the window, when it comes away, how far, and its name.
const PARTS = [
  { crop: [0, 0, 438, 1320], at: 0.5, by: [-170, 0], label: "Agents" },
  { crop: [438, 0, 1794, 1320], at: 1, by: [0, 0], label: "Terminal" },
  { crop: [1794, 0, 2392, 512], at: 1.5, by: [170, -190], label: "Files" },
  { crop: [1794, 512, 2392, 1060], at: 2, by: [170, 0], label: "History" },
  { crop: [1794, 1060, 2392, 1320], at: 2.5, by: [170, 190], label: "Changes" },
];
async function layers(t) {
  depths(t);
  const image = await takes["theme-scry"](0);
  const view = pushed(camera([[0, 1196, 640, 2800], [1.6, 1196, 640, 3800], [3.3, 1196, 640, 3740], [4, 1196, 660, 2600]], t), pulse(t));
  const shut = ease(3.3, 3.5, t);
  const out = PARTS.map(({ at }) => { const s = t - at; return s <= 0 ? 0 : ease(0, 0.4, s) * (1 + 0.18 * Math.exp(-s * 6) * Math.sin(s * 13)) * (1 - shut); });
  if (Math.max(...out) <= 0) stage(ctx, image, view, { sheen: (t - 3.5) / 0.6 });
  else for (const [i, { crop, by, label }] of PARTS.entries()) {
    const own = { ...view, x: view.x - by[0] * out[i], y: view.y - by[1] * out[i], crop };
    stage(ctx, image, own, { glow: [0.2, 0.17, 0.4] });
    const [x, y] = project(own, crop[0], crop[1]);
    ctx.globalAlpha = ease(0.6, 1, out[i]);
    ctx.font = "72px Pixel";
    ctx.textAlign = "left";
    ctx.fillStyle = "#cec2ff";
    ctx.fillText(label, Math.round(x) + 4, Math.round(y) - 20);
    ctx.globalAlpha = 1;
  }
  mist(ctx, t, { bank: 0.12 });
}

// --- The themes ------------------------------------------------------------------

const EACH = 1; // seconds a theme is shown
function list(t, now, gone) {
  ctx.textAlign = "left";
  THEMES.forEach((key, i) => {
    const on = i === now, y = 330 + i * 108;
    const there = ease(0.05 * i, 0.05 * i + 0.25, t) * (1 - gone);
    ctx.globalAlpha = there * (on ? 1 : 0.42);
    ctx.font = "90px Pixel";
    ctx.fillStyle = on ? looks[key].accent : TEXT;
    if (on) ctx.fillRect(84, y - 45, 25, 45);
    ctx.fillText(looks[key].label, on ? 129 : 84, y);
  });
  ctx.globalAlpha = 1;
}
async function themes(t) {
  const now = Math.min(THEMES.length - 1, Math.floor(t / EACH)), s = t - now * EACH, apart = ease(5, 5.5, t);
  const view = pushed({ x: 1196, y: 660, at: [mix(900, 830, t / 5), 40, -3350], width: 1, tilt: mix(38, 30, t / 5), yaw: mix(-27, -15, t / 5), roll: 2 }, 1);
  view.at[2] *= pulse(t, 0.02);
  const show = async (key) => {
    const { dark, mist: colours, slab } = looks[key];
    depths(t, { cover: 0.4, colours, colour: dark });
    const image = await takes[`theme-${key}`](0);
    // Every one the same size on the screen, whatever size its window was.
    const by = image.width / 2392;
    stage(ctx, image, { ...view, x: image.width / 2, y: image.height / 2, at: view.at.map((v) => v * by) }, { ...slab, focus: 0.5 });
    mist(ctx, t, { bank: 0.16, colours });
  };
  if (t < 5) {
    const front = mix(1.3, -0.3, ease(0, 0.32, s));
    if (now && front > -0.3) {
      // The next one comes in from the right behind a wall of its own mist.
      await show(THEMES[now - 1]);
      ctx.save();
      ctx.beginPath();
      ctx.rect(front * W, 0, W * 2, H);
      ctx.clip();
      await show(THEMES[now]);
      ctx.restore();
      mist(ctx, t, { front: [front, 0.2], colours: looks[THEMES[now]].mist });
    } else await show(THEMES[now]);
  } else {
    // All of them, side by side.
    depths(t);
    for (const i of [0, 4, 1, 3, 2]) {
      const key = THEMES[i], side = i - 2, image = await takes[`theme-${key}`](0);
      stage(ctx, image, { x: image.width / 2, y: image.height / 2, tilt: 24, yaw: -side * 13 * apart, roll: 0,
        at: [side * 2050 * apart, 150, -(7600 - Math.abs(side) * 350 - (t - 5) * 900)] }, { ...looks[key].slab, focus: 0.2 });
    }
    mist(ctx, t, { bank: 0.22 });
    mist(ctx, t, { cover: 0.9 * (1 - ease(5, 5.3, t)), colours: looks["red-alert"].mist });
  }
  list(t, now, ease(4.95, 5.15, t));
}

// Going along a row of them.
async function row(t) {
  depths(t, { cover: 0.42 });
  const along = mix(-0.35, 4.2, t / 4), away = 3300 * pulse(t, 0.015);
  for (const [i, key] of [...THEMES, ...THEMES].entries()) {
    if (Math.abs(i - along) > 2) continue;
    const image = await takes[`theme-${key}`](0);
    stage(ctx, image, { x: image.width / 2, y: image.height / 2, at: [(i - along) * 2750, 130, -away] }, looks[key].slab);
  }
  mist(ctx, t * 1.4, { bank: 0.24 });
}

// --- One a half beat -------------------------------------------------------------

const FLASHES = [ // take, its time, and what of it: x, y, width
  ["agent", 6.2, [2070, 330, 680]], ["theme-red-alert", 0, [560, 230, 860]],
  ["dashboard", 2, [1960, 420, 1300]], ["tabs", 2.5, [330, 190, 640]],
  ["theme-cyberpunk", 0, [520, 1130, 1000]], ["tests", 4, [1750, 380, 800]],
  ["theme-fantasy", 0, [340, 420, 900]], ["agent", 9.4, [1196, 660, 2620]],
];
async function flashes(t) {
  const i = Math.min(FLASHES.length - 1, Math.floor(t / 0.25)), s = t - i * 0.25;
  const [take, at, [x, y, width]] = FLASHES[i], look = looks[take.replace("theme-", "")] ?? looks.scry;
  depths(t * 3, { colours: look.mist, colour: look.dark });
  stage(ctx, await takes[take](at + s), { x: x + s * 160 * (i % 2 ? -1 : 1), y, width: width * (1 - s * 0.5) }, look.slab);
  mist(ctx, t * 3, { bank: 0.14, colours: look.mist });
}

// --- Home ------------------------------------------------------------------------

function end(t) {
  page();
  mist(ctx, t, { bank: 0.15 });
  ball(t, BALL_X, BALL_Y, BALL, { rise: 1 });
  name(1);
  centred("scryterm.com", "90px Pixel", TEXT, 828, ease(1.4, 1.8, t));
  centred("Free and open source. In beta for macOS.", "54px Pixel", DIM, 908, ease(2, 2.5, t));
  const open = ease(0, 1.1, t) * ease(0, 0.8, 6 - t);
  mist(ctx, t, { cover: 1, hole: [0.5, 0.44, 0.05 + open * 1.45, 1], rush: [0.5, t * 0.4 * (1 - ease(1, 3, t))] });
}

// --- All of them -----------------------------------------------------------------

export const PIECES = {
  letters: { title: "Code becomes the ball", about: "Characters drift in mist, then settle into the crystal ball, one for each pixel.", bars: 2, mood: "mist", draw: letters,
    cues({ cue, sea }) {
      sea(0, 0.55); sea(2.4, 0.3);
      for (let i = 0; i < 22; i++) cue(0.4 + i * 0.05 + chance(i) * 0.05, "key");
      [0, 2, 4, 1, 3, 5, 2, 4, 6, 3, 5, 7].forEach((step, i) => cue(1.75 + i * 0.125, "write", 0, step));
      cue(3.6, "part", 0.4);
    } },
  title: { title: "The name", about: "The ball, Scry, and the line under it, on a hit.", bars: 2, mood: "reveal", draw: title,
    cues({ sea }) { sea(0, 0.3); } },
  mist: { title: "Mist opens on the ball", about: "Another way to begin: mist parts round the ball, then the name.", bars: 3, mood: "mist", draw: opening,
    cues({ cue, sea }) { sea(0, 0.55); sea(2.6, 0.28); cue(0.2, "part", 0.7); } },
  glass: { title: "Into the crystal ball", about: "Scry seen inside the ball, a different part each beat, then straight through the glass.", bars: 2, mood: "rise", draw: lookIn,
    cues({ cue, sea }) { sea(0, 0.2); sea(3, 0.45); [1, 1.5, 2, 2.5, 3].forEach((at) => cue(at - 0.05, "cast")); } },
  agent: { title: "An agent and its files", about: "Low over the agent, across to the files as they light, up to the whole window.", bars: 5, mood: "drive", draw: agent,
    cues({ cue, sea }) {
      sea(0, 0.05);
      LINES.forEach((at) => cue(at, "key"));
      cue(1.6, "cast");
      WRITES.forEach((at, i) => cue(at, "write", 0, i));
      cue(7.5, "cast");
    } },
  tests: { title: "Your tests, read by the agent", about: "From the pane where you run the tests to the agent reading them.", bars: 2, mood: "drive", draw: tests,
    cues({ cue, sea }) { sea(0, 0.05); cue(1.3, "cast"); cue(READ, "commit", 4); } },
  tabs: { title: "The tab that waits", about: "Down the tabs to the one waiting for you.", bars: 2, mood: "breath", draw: tabs,
    cues({ cue, sea }) { sea(0, 0.2); cue(1.2, "cast"); cue(2, "waiting"); } },
  tiles: { title: "Panes and tiles", about: "A terminal is dragged under another, then History and Changes leave the side panel to be tiles beside them.", bars: 3, mood: "drive", draw: tiles,
    cues({ cue, sea }) { sea(0, 0.05); cue(GRAB, "tab"); cue(0.9, "cast"); cue(DROP, "enter"); POPS.forEach(({ at }) => { cue(at, "key"); cue(at, "cast"); cue(at + 0.25, "tab"); }); } },
  city: { title: "Commits stand up", about: "The history's skyline rises out of the window, building by building, then the dashboard.", bars: 3, mood: "full", draw: city,
    cues({ cue, sea }) {
      sea(0, 0.05);
      [2, 3, 1, 4, 2, 5, 3, 1, 4, 2, 3, 5, 4, 6, 3, 5].forEach((storeys, i) => cue(0.5 + i * 0.125, "brick", i % 3 ? 1 : 0, storeys));
      cue(3.2, "cast");
    } },
  layers: { title: "The window in layers", about: "The window comes apart into its named parts and snaps back together.", bars: 2, mood: "breath", draw: layers,
    cues({ cue, sea }) { sea(0, 0.15); PARTS.forEach(({ at }, i) => { cue(at, "tab"); cue(at, "write", 0, i + 1); }); cue(3.4, "enter"); } },
  themes: { title: "The themes", about: "All five by name, at night, one a beat apart, then side by side.", bars: 3, mood: "full", draw: themes,
    cues({ cue, sea }) { sea(0, 0.05); [1, 2, 3, 4, 5].forEach((at) => cue(at - 0.05, "cast")); } },
  row: { title: "A row of themes", about: "Along a row of Scry windows in the mist, one in each theme.", bars: 2, mood: "full", draw: row,
    cues({ sea }) { sea(0, 0.1); } },
  flashes: { title: "Eight quick looks", about: "A close-up every half beat, to lead into the end.", bars: 1, mood: "stabs", draw: flashes,
    cues({ cue, sea }) { sea(0, 0.05); FLASHES.forEach((_, i) => cue(i * 0.25, "key")); } },
  end: { title: "scryterm.com", about: "Mist opens on the ball, the name and the address, and closes again.", bars: 3, mood: "home", draw: end,
    cues({ sea }) { sea(0, 0.1); sea(1.9, 0.2); sea(5.1, 0); } },
};
