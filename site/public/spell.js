// Clicks on the page itself cast spells. Any one swishes; a pattern of them
// does more:
//
//   three quick          a fireball, out of the crystal ball, that hits the
//                        pointer wherever it has got to, or the last tap
//   nine quick           the third in a row is a meteor
//   three, with a pause  magic missile: five darts from the pointer to the
//     after each         nearest thing that can be clicked, which they mark
//                        and never press
//   press and hold       draws the mist in, then blows it open
//
// All of it is drawn on one canvas over the page, in art pixels of PIXEL CSS
// pixels, which is there only while something is in the air. Under reduced
// motion there is none of it, and the clicks only swish.

import { play, played } from "./sound.js";

const PIXEL = 4;
const QUICK = 330;    // milliseconds: a shorter gap between clicks is quick
const PAUSE = 1300;   // and a gap from there to here is a pause
const CHARGE = 3;     // clicks in either pattern
const HOLD = 420;     // milliseconds held before the mist is drawn in
const DRAW = 0.6;     // seconds it is drawn in for
const SPEED = 1100;   // CSS pixels a second, within a flight's limits
const TRAIL = 170;    // flames a fireball sheds a second, at any frame rate
const MOST = 3;       // fireballs in the air at once
const DARTS = 5;

// From the edge to the heart. Hard steps, as pixel art shades. The other
// spells take theirs from the theme's accent (`magic`).
const FIRE = ["#7a2338", "#d9421f", "#ff8a2b", "#ffd24a", "#fff6d6"];
let magic = FIRE;

// A control's clicks are its own, but for the crystal ball's.
const CONTROLS = "a, button:not(.ball), input, video, canvas, label";
const TARGETS = "a, button, input, video, summary";
// Three quick clicks here select a paragraph, which the reader may be after.
const WORDS = "p, h1, h2, h3, li, code, pre, figcaption";

let canvas = null;
let pen = null;
let aim = { x: 0, y: 0 };
let balls = [];
let motes = [];
let darts = [];
let marks = [];
let gusts = [];
let before = 0;

const seconds = () => performance.now() / 1000;
const between = (low, high) => low + Math.random() * (high - low);
const clamp = (value, low, high) => Math.min(high, Math.max(low, value));

function open() {
  if (canvas) return;
  canvas = document.createElement("canvas");
  canvas.className = "spell";
  canvas.setAttribute("aria-hidden", "true");
  canvas.width = Math.ceil(innerWidth / PIXEL);
  canvas.height = Math.ceil(innerHeight / PIXEL);
  canvas.style.width = `${canvas.width * PIXEL}px`;
  canvas.style.height = `${canvas.height * PIXEL}px`;
  pen = canvas.getContext("2d");
  document.body.append(canvas);
  const accent = getComputedStyle(canvas).color.match(/\d+/g).slice(0, 3).map(Number);
  const towards = (end, by) => `rgb(${accent.map((c) => Math.round(c + (end - c) * by))})`;
  magic = [towards(0, 0.6), towards(0, 0.12), towards(255, 0.4), towards(255, 0.88)];
  before = seconds();
  requestAnimationFrame(frame);
}

const mote = (x, y, vx, vy, size, life, fall = -60, paint = FIRE) => motes.push({ x, y, vx, vy, size, life, fall, paint, age: 0 });

// --- Fireball ------------------------------------------------------------------

// Where one comes from: the crystal ball, unless it is off the screen or is
// itself what was clicked. A meteor falls from over the page.
function source(meteor) {
  if (meteor) return { x: clamp(aim.x + (aim.x < innerWidth / 2 ? 1 : -1) * innerHeight * 0.5, 0, innerWidth), y: -60 };
  const glass = document.querySelector(".ball")?.getBoundingClientRect();
  if (glass && glass.bottom > 80 && glass.top < innerHeight) {
    const x = glass.x + glass.width / 2, y = glass.y + glass.height * 0.4;
    if (Math.hypot(x - aim.x, y - aim.y) > 140) return { x, y };
  }
  return { x: aim.x < innerWidth / 2 ? innerWidth + 24 : -24, y: Math.max(60, aim.y - innerHeight * 0.35) };
}

function fireball(meteor, onHit) {
  if (balls.length >= MOST) return;
  const from = source(meteor);
  const away = Math.hypot(aim.x - from.x, aim.y - from.y);
  const flight = meteor ? 0.75 : clamp(away / SPEED, 0.42, 0.75);
  const lift = meteor ? 0 : Math.min(90, away * 0.18);
  balls.push({ from, x: from.x, y: from.y, flight, lift, scale: meteor ? 2.4 : 1, born: seconds(), shed: 0, onHit });
  play(meteor ? "meteor" : "fireball", flight);
  open();
}

function burst({ scale, onHit }, x, y) {
  const count = Math.round(30 * scale);
  for (let i = 0; i < count; i++) {
    const angle = (i / count) * 2 * Math.PI + between(-0.2, 0.2);
    const speed = between(60, 300) * Math.sqrt(scale);
    mote(x, y, Math.cos(angle) * speed, Math.sin(angle) * speed - 40, between(6, 13) * Math.sqrt(scale), between(0.3, 0.75), 420);
  }
  for (let i = 0; i < 6; i++) mote(x + between(-10, 10) * scale, y + between(-10, 10) * scale, 0, 0, between(16, 26) * scale, between(0.16, 0.3));
  onHit?.(x, y);
}

function fly(ball, now, step, heads) {
  const t = (now - ball.born) / ball.flight;
  const at = Math.min(t, 1);
  // Slow out of the glass, then away, over a low arc that ends on the
  // pointer even if it has moved.
  const gone = at ** 1.6;
  const x = ball.from.x + (aim.x - ball.from.x) * gone;
  const y = ball.from.y + (aim.y - ball.from.y) * gone - ball.lift * Math.sin(at * Math.PI);
  const along = Math.atan2(y - ball.y, x - ball.x);
  const back = { x: ball.x - x, y: ball.y - y };
  ball.x = x;
  ball.y = y;
  if (t >= 1) {
    burst(ball, x, y);
    return false;
  }
  const wide = 5 * ball.scale;
  heads.push({ x, y, size: 16 * ball.scale * Math.min(1, 0.4 + t * 5) + between(-2, 2), heat: 1, paint: FIRE });
  for (ball.shed += step * TRAIL; ball.shed >= 1; ball.shed--) {
    // Anywhere along the way since the last frame, or a fast one leaves beads.
    const since = Math.random();
    mote(x + back.x * since + between(-wide, wide), y + back.y * since + between(-wide, wide), -Math.cos(along) * between(10, 90) + between(-25, 25), -Math.sin(along) * between(10, 90) + between(-25, 25), between(7, 14) * ball.scale, between(0.18, 0.42));
  }
  return true;
}

// --- Magic missile ---------------------------------------------------------------

// The nearest control in sight, by its closest edge, but not the one under
// the pointer nor one something else covers.
function nearest() {
  let best = null, least = Infinity;
  for (const element of document.querySelectorAll(TARGETS)) {
    if (element.disabled || element.checkVisibility?.({ opacityProperty: true, visibilityProperty: true }) === false) continue;
    const spot = strike(element, aim, 0);
    if (spot.x < 0 || spot.y < 0 || spot.x >= innerWidth || spot.y >= innerHeight) continue;
    const box = element.getBoundingClientRect();
    const away = Math.hypot(aim.x - clamp(aim.x, box.left, box.right), aim.y - clamp(aim.y, box.top, box.bottom));
    if (!box.width || away === 0 || away >= least) continue;
    if (!element.contains(document.elementFromPoint(spot.x, spot.y))) continue;
    best = element;
    least = away;
  }
  return best;
}

// Where on it a dart lands: just inside the side facing `from`, each dart a
// little apart. Asked every frame, so a scroll does not make them miss.
function strike(element, from, side) {
  const box = element.getBoundingClientRect();
  const inX = Math.min(12, box.width / 2), inY = Math.min(12, box.height / 2);
  const across = side * Math.min(18, box.width / 3);
  return { x: clamp(from.x + across, box.left + inX, box.right - inX), y: clamp(from.y, box.top + inY, box.bottom - inY) };
}

function missile(onHit) {
  const target = nearest();
  if (!target) return false;
  const from = { ...aim };
  const to = strike(target, from, 0);
  const away = Math.hypot(to.x - from.x, to.y - from.y);
  const along = Math.atan2(to.y - from.y, to.x - from.x);
  const bow = clamp(away * 0.6, 90, 260);
  const flight = clamp(away / SPEED, 0.55, 0.8);
  for (let i = 0; i < DARTS; i++) {
    const side = (i / (DARTS - 1)) * 2 - 1;
    // They leave one after another and land all but together, on the sound's
    // five notes. Out to its own side first, and a little backwards, then in.
    const bend = { x: from.x + Math.cos(along) * away * 0.25 - Math.sin(along) * side * bow, y: from.y + Math.sin(along) * away * 0.25 + Math.cos(along) * side * bow };
    darts.push({ from, bend, target, side, flight: flight - i * 0.043, order: i, born: seconds() + i * 0.055, landed: false, onHit });
  }
  play("missile", flight);
  open();
  return true;
}

function dart(d, now) {
  const t = (now - d.born) / d.flight;
  if (t < 0) return true;
  const to = strike(d.target, d.from, d.side);
  if (t >= 1 && !d.landed) {
    d.landed = true;
    for (let i = 0; i < 7; i++) mote(to.x, to.y, between(-150, 150), between(-150, 150), between(4, 8), between(0.15, 0.4), 200, magic);
    marks = marks.filter((mark) => mark.target !== d.target);
    marks.push({ target: d.target, born: now });
    if (d.order === DARTS - 1) d.onHit?.(to.x, to.y);
  }
  const head = Math.max(0, t) ** 1.4, tail = head - 0.34;
  if (tail >= 1) return false;
  // Edge first and heart last, each colour shorter and thinner than the one
  // before, so the line comes to a bright point.
  const steps = 40;
  magic.forEach((colour, depth) => {
    pen.fillStyle = colour;
    for (let i = 0; i <= steps; i++) {
      const back = i / steps;
      if (back < depth * 0.24) continue;
      const u = tail + (head - tail) * back;
      if (u < 0 || u > 1) continue;
      const x = (1 - u) ** 2 * d.from.x + 2 * u * (1 - u) * d.bend.x + u * u * to.x;
      const y = (1 - u) ** 2 * d.from.y + 2 * u * (1 - u) * d.bend.y + u * u * to.y;
      const size = depth === 0 ? (back > 0.5 ? 4 : 3) : back > 0.6 && depth < 3 ? 2 : 1;
      pen.fillRect(Math.round(x / PIXEL - size / 2), Math.round(y / PIXEL - size / 2), size, size);
    }
  });
  return true;
}

// Four corners round what was hit, closing on it.
function corners({ target, born }, now) {
  const t = (now - born) / 0.45;
  if (t >= 1) return false;
  const box = target.getBoundingClientRect();
  const out = Math.round((1 - Math.min(1, t * 3)) * 3) + 2;
  const left = Math.floor(box.left / PIXEL) - out, right = Math.ceil(box.right / PIXEL) + out - 1;
  const top = Math.floor(box.top / PIXEL) - out, bottom = Math.ceil(box.bottom / PIXEL) + out - 1;
  const arm = Math.min(5, Math.floor((right - left) / 3), Math.floor((bottom - top) / 3));
  pen.fillStyle = magic[t < 0.6 ? 2 : 1];
  for (const [x, y, dx, dy] of [[left, top, 1, 1], [right, top, -1, 1], [left, bottom, 1, -1], [right, bottom, -1, -1]]) {
    for (let i = 0; i < arm; i++) {
      pen.fillRect(x + dx * i, y, 1, 1);
      pen.fillRect(x, y + dy * i, 1, 1);
    }
  }
  return true;
}

// --- Parting the mist ------------------------------------------------------------

function part(onHit) {
  gusts.push({ ...aim, born: seconds(), shed: 0, onHit });
  play("part", DRAW);
  open();
}

function gust(g, now, step) {
  if (now - g.born < DRAW) {
    for (g.shed += step * 90; g.shed >= 1; g.shed--) {
      const angle = between(0, 2 * Math.PI), away = between(70, 150), life = between(0.25, 0.4);
      mote(g.x + Math.cos(angle) * away, g.y + Math.sin(angle) * away, -Math.cos(angle) * away / life, -Math.sin(angle) * away / life, between(4, 8), life, 0, magic);
    }
    return true;
  }
  // Mostly to the two sides, as curtains go.
  for (let i = 0; i < 54; i++) {
    const side = i % 2 ? 1 : -1;
    mote(g.x, g.y + between(-20, 20), side * between(80, 620), between(-110, 110), between(6, 16), between(0.35, 0.9), -30, magic);
  }
  for (const wait of [0, 130, 280]) setTimeout(() => g.onHit?.(g.x, g.y), wait);
  return false;
}

// --- Drawing ---------------------------------------------------------------------

// A disc on the lattice, so its edge is whole art pixels.
function disc(x, y, radius) {
  const cx = x / PIXEL, cy = y / PIXEL, r = radius / PIXEL;
  for (let row = Math.floor(cy - r); row <= cy + r; row++) {
    const half = Math.sqrt(Math.max(0, r * r - (row + 0.5 - cy) ** 2));
    const left = Math.round(cx - half);
    const width = Math.round(cx + half) - left;
    if (width > 0) pen.fillRect(left, row, width, 1);
  }
}

function frame() {
  const now = seconds();
  const step = Math.min(now - before, 0.05);
  before = now;
  pen.clearRect(0, 0, canvas.width, canvas.height);

  const heads = [];
  balls = balls.filter((ball) => fly(ball, now, step, heads));
  gusts = gusts.filter((g) => gust(g, now, step));
  darts = darts.filter((d) => dart(d, now));
  marks = marks.filter((mark) => corners(mark, now));
  motes = motes.filter((m) => {
    m.age += step;
    m.vy += m.fall * step;
    m.x += m.vx * step;
    m.y += m.vy * step;
    return m.age < m.life;
  });

  // One colour at a time over everything of a kind, edge to heart, so flames
  // that touch run together.
  const lit = [...motes.map((m) => ({ x: m.x, y: m.y, size: m.size, heat: 1 - m.age / m.life, paint: m.paint })), ...heads];
  for (const paint of new Set(lit.map((one) => one.paint))) {
    paint.forEach((colour, depth) => {
      pen.fillStyle = colour;
      for (const { x, y, size, heat, paint: own } of lit) {
        if (own !== paint) continue;
        const radius = size * Math.sqrt(heat) - depth * size * 0.2 - (1 - heat) * depth * 4;
        if (radius > 1.5) disc(x, y, radius);
      }
    });
  }

  if (balls.length || motes.length || darts.length || marks.length || gusts.length) {
    requestAnimationFrame(frame);
  } else {
    canvas.remove();
    canvas = pen = null;
  }
}

// --- Casting ---------------------------------------------------------------------

export function startSpells({ still, onHit }) {
  let press = null;
  let quick = 0, slow = 0, thrown = 0;
  let last = -Infinity;

  const drop = () => {
    clearTimeout(press?.hold);
    press = null;
  };
  const strayed = (event) => Math.hypot(event.clientX - press.x, event.clientY - press.y) > 6;

  addEventListener("pointermove", (event) => {
    if (!event.isPrimary) return;
    aim = { x: event.clientX, y: event.clientY };
    if (press && strayed(event)) clearTimeout(press.hold);
  }, { capture: true, passive: true });

  addEventListener("pointerdown", (event) => {
    drop();
    if (!event.isPrimary || event.button !== 0 || event.ctrlKey) return;
    aim = { x: event.clientX, y: event.clientY };
    const mine = press = { ...aim, played: played() };
    if (still || event.target.closest?.(CONTROLS)) return;
    mine.hold = setTimeout(() => {
      mine.held = true;
      quick = slow = thrown = 0;
      part(onHit);
    }, HOLD);
  }, { capture: true });
  addEventListener("pointercancel", drop, { capture: true });

  addEventListener("pointerup", (event) => {
    const from = press;
    // One that turned into a drag, a scroll or a selection is no click.
    const click = from && !from.held && !strayed(event);
    drop();
    if (!click) return;
    const { target } = event;
    aim = { x: event.clientX, y: event.clientY };
    if (target.closest?.("video, input")) return;

    const now = performance.now();
    const gap = now - last;
    last = now;
    if (gap >= QUICK) thrown = 0;
    if (target.closest?.(CONTROLS)) {
      quick = slow = 0;
    } else {
      quick = gap < QUICK ? quick + 1 : 1;
      slow = gap >= QUICK && gap < PAUSE ? slow + 1 : 1;
    }
    if (!still && quick === CHARGE) {
      quick = slow = 0;
      if (!target.closest?.(WORDS)) getSelection()?.removeAllRanges();
      fireball(++thrown % 3 === 0, onHit);
      return;
    }
    if (!still && slow === CHARGE) {
      quick = slow = 0;
      if (missile(onHit)) return;
    }
    // The wait lets the click's own handlers go first, since what they play
    // is its sound; a tap's come a moment after the finger lifts.
    setTimeout(() => played() === from.played && play("cast"), 20);
  }, { capture: true });
}
