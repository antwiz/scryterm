// The side panel's file tree, for the demo and the feature list's toys. A row
// lights while an agent writes its file, drawn as the app draws it
// (Sources/TTYApp/RowLight.swift and DirectoryView.swift): a fill as wide as
// the change, a pixel wave at its edge that throws sparks, a line down from
// the folder and the agent's mark at the row's end.

import { draw as art } from "./px.js";

const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const FADE = 12; // Seconds a written row stays lit.
const PIXEL = 2; // One art pixel.
const REACH = 5; // How many of them the wave runs to at its crest.
const TAIL = 0.24; // The fill's strength where it meets the wave.
const MARKS = { claude: "✳\uFE0E", codex: ">_", pi: "π", opencode: "◇" };

const el = (tag, cls, ...children) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children);
  return node;
};

// A colour as [r, g, b]: the canvas works out what the stylesheet says.
const dot = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
const known = new Map();
function rgb(colour) {
  if (!known.has(colour)) {
    dot.clearRect(0, 0, 1, 1);
    dot.fillStyle = colour;
    dot.fillRect(0, 0, 1, 1);
    known.set(colour, [...dot.getImageData(0, 0, 1, 1).data.slice(0, 3)]);
  }
  return known.get(colour);
}
const tone = ([r, g, b], alpha) => `rgb(${r} ${g} ${b} / ${alpha})`;

// How strong a row's fill may be at its left, where the name is: the app's,
// or as much of it as leaves the name at 4.5:1 on this theme's page.
const FILL = 0.62;
const bright = (colour) => {
  const [r, g, b] = colour.map((v) => (v / 255 <= 0.03928 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4));
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
};
const mix = (a, b, part) => a.map((v, i) => v * part + b[i] * (1 - part));
const strengths = new Map();
function strongest(colour, text, paper) {
  const key = String([colour, text, paper]);
  if (!strengths.has(key)) {
    const name = bright(mix(colour, text, 0.25)); // `--hot` in the stylesheet.
    let most = FILL;
    for (; most > 0.2; most -= 0.02) {
      const under = bright(mix(colour, paper, most));
      if ((Math.max(name, under) + 0.05) / (Math.min(name, under) + 0.05) >= 4.5) break;
    }
    strengths.set(key, most);
  }
  return strengths.get(key);
}

// The same numbers for the same seed, so a frame depends on the time alone.
function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), a | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const hash = (text) => [...text].reduce((h, c) => Math.imul(h ^ c.codePointAt(0), 16777619), 2166136261) >>> 0;

// How many blocks the wave runs to on one art row: two sines at two speeds.
function blocks(row, time) {
  const swell = Math.sin(row * 0.85 - time * 5.2) * 0.65 + Math.sin(row * 0.37 + time * 2.3) * 0.35;
  return Math.max(1, Math.round(((swell + 1) / 2) * REACH) + 1);
}

// Draws one row's light. Returns where its solid part ends.
function light(ctx, box, key, colours, { fill, sweep, strength, time }) {
  const [colour, foam, text, paper] = colours;
  const extent = Math.max((REACH + 3) * PIXEL, box.width * Math.sqrt(fill));
  const base = Math.round(box.x + extent - REACH * PIXEL);
  const body = ctx.createLinearGradient(box.x, 0, base, 0);
  const most = strongest(colour, text, paper);
  body.addColorStop(0, tone(colour, most * strength));
  body.addColorStop(0.45, tone(colour, Math.max(TAIL, most * 0.65) * strength));
  body.addColorStop(1, tone(colour, TAIL * strength));
  ctx.save();
  ctx.beginPath();
  ctx.roundRect(box.x, box.y, base - box.x, box.height, [4, 0, 0, 4]);
  ctx.clip();
  ctx.fillStyle = body;
  ctx.fillRect(box.x, box.y, base - box.x, box.height);
  if (sweep !== null) {
    // A sheen crosses once for each edit.
    const centre = box.x + (base - box.x + 60) * sweep - 30;
    const shine = ctx.createLinearGradient(centre - 30, 0, centre + 30, 0);
    shine.addColorStop(0, tone(colour, 0));
    shine.addColorStop(0.5, tone(colour, 0.35 * (1 - sweep * sweep)));
    shine.addColorStop(1, tone(colour, 0));
    ctx.fillStyle = shine;
    ctx.fillRect(centre - 30, box.y, 60, box.height);
  }
  ctx.restore();

  const seed = hash(key);
  const rows = Math.floor(box.height / PIXEL);
  const frame = Math.floor(time * 8);
  for (let row = 0; row < rows; row++) {
    const y = box.y + row * PIXEL;
    const reach = blocks(row, time);
    for (let column = 0; column < reach; column++) {
      const crest = column === reach - 1;
      ctx.fillStyle = tone(crest ? foam : colour, (crest ? 0.7 : TAIL) * strength);
      ctx.fillRect(base + column * PIXEL, y, PIXEL, PIXEL);
    }
    if (random(seed ^ Math.imul(row + 1, 0x9e3779b9) ^ Math.imul(frame, 0x85ebca6b))() < 0.3) {
      ctx.fillStyle = tone(foam, 0.5 * strength);
      ctx.fillRect(base + (reach + 1) * PIXEL, y, PIXEL, PIXEL);
    }
  }
  if (still) return base;
  const LIFE = 0.9;
  const EVERY = 0.07;
  const newest = Math.floor(time / EVERY);
  for (let born = newest - Math.ceil(LIFE / EVERY); born <= newest; born++) {
    const birth = born * EVERY;
    const age = time - birth;
    if (age < 0 || age >= LIFE) continue;
    const next = random(seed ^ Math.imul(born, 0x1ce4e5b9));
    const row = Math.floor(next() * rows);
    const speed = 12 + next() * 16;
    const rise = (next() - 0.65) * 14;
    const size = next() < 0.7 ? PIXEL : PIXEL / 2;
    const x = Math.round(base + blocks(row, birth) * PIXEL + speed * age);
    const y = Math.round(box.y + row * PIXEL + rise * age);
    if (y < box.y - 3 || y + size > box.y + box.height + 3) continue;
    ctx.fillStyle = tone(foam, (1 - age / LIFE) ** 2 * strength);
    ctx.fillRect(x, y, size, size);
  }
  return base;
}

// `name(agent)` is what runs as that agent, for its mark. `onFade` is called
// when a light goes out. With `rests`, an agent's turn ends with its light.
export function fileTree({ name, onFade = () => {}, rests = false }) {
  const list = el("div", "rows");
  const paths = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  paths.setAttribute("aria-hidden", "true");
  paths.classList.add("trails");
  const node = el("div", "tree-view", list, paths);
  const lights = new Map(); // key -> { at, from, share, agent }
  const agents = new Map(); // agent -> { key, chip, y }
  let rows = [];
  let frame = 0;
  let last = 0;
  let seen = false;

  const now = () => performance.now() / 1000;
  const age = (key) => (lights.has(key) ? now() - lights.get(key).at : null);

  function wrote(key, agent, share = 1) {
    const before = lights.get(key);
    lights.set(key, { at: now(), from: before?.share ?? 0, share, agent });
    const mark = agents.get(agent) ?? { chip: null, y: null };
    agents.set(agent, { ...mark, key });
  }
  function done(agent) {
    agents.get(agent)?.chip?.remove();
    agents.delete(agent);
  }
  function clear() {
    lights.clear();
    for (const agent of [...agents.keys()]) done(agent);
  }
  // The newest write still lit, by an agent in the middle of its turn.
  function latest() {
    const [found] = [...lights].filter(([key, { agent }]) => agents.has(agent) && age(key) < FADE).sort((a, b) => b[1].at - a[1].at);
    return found ? { key: found[0], agent: found[1].agent } : null;
  }

  function draw(entries) {
    const focus = [...list.children].indexOf(document.activeElement);
    rows = entries.map((entry) => {
      const { folder, held, change, does } = entry;
      const key = entry.key ?? entry.path;
      const row = el(does ? "button" : "div", `row${folder ? " folder" : entry.path.includes("/") ? " in" : ""}`);
      if (does) {
        row.type = "button";
        row.addEventListener("click", does);
      }
      const marks = [...agents].filter(([, mark]) => mark.key === key).map(([agent]) => agent);
      const lit = lights.get(key);
      if (lit) row.classList.add(`agent-${lit.agent}`);
      const label = el("span", "name", folder ?? entry.path.split("/").pop());
      row.append(el("i", folder ? "fold" : change ? `status ${change.kind}` : "status"), label);
      const right = el("span", "at-right");
      if (folder && held) right.append(el("span", "dim", String(held)));
      if (change) {
        if (change.by.length > 1) right.append(art.waiting(), ...change.by.map((agent) => el("i", `agent agent-${agent}`)));
        right.append(el("span", "good", `+${change.lines}`));
      }
      if (marks.length) right.style.marginRight = `${marks.length * 25}px`;
      row.append(right);
      let canvas = null;
      if (lit && change) {
        label.classList.add("glows");
        canvas = el("canvas");
        row.append(canvas);
      }
      return { ...entry, key, row, label, right, canvas, marks };
    });
    list.replaceChildren(...rows.map(({ row }) => row));
    if (focus >= 0) list.children[focus]?.focus({ preventScroll: true });
    place();
    start();
  }

  // The agents' lines and marks sit over the rows, where those are now.
  function place() {
    const lines = [];
    let lane = 0;
    for (const [agent, mark] of agents) {
      const at = rows.findIndex(({ key }) => key === mark.key);
      if (at < 0 || !list.offsetHeight) {
        mark.chip?.remove();
        mark.chip = null;
        mark.y = null;
        continue;
      }
      const { row, marks, path } = rows[at];
      const middle = row.offsetTop + row.offsetHeight / 2;
      const above = rows.slice(0, at).reverse().find(({ folder }) => folder);
      if (path.includes("/") && above) {
        const x = 4 + (lane++ % 3) * 3;
        const line = document.createElementNS("http://www.w3.org/2000/svg", "path");
        line.setAttribute("d", `M${x} ${above.row.offsetTop + above.row.offsetHeight / 2 + 6}V${middle}H13`);
        line.classList.add(`agent-${agent}`);
        lines.push(line);
        above.label.classList.add("on-path", `agent-${agent}`);
      }
      const y = middle - 8;
      if (!mark.chip) {
        mark.chip = el("i", `chip-mark agent-${agent}`, MARKS[name(agent)] ?? String(name(agent) ?? "•")[0].toUpperCase());
        if (mark.chip.textContent.length > 1 && !mark.chip.textContent.endsWith("\uFE0E")) mark.chip.classList.add("small");
        mark.chip.setAttribute("aria-hidden", "true");
        node.append(mark.chip);
      }
      mark.chip.style.right = `${marks.indexOf(agent) * 25}px`;
      mark.chip.style.top = `${y}px`;
      if (!still && mark.y !== null && mark.y !== y) {
        mark.chip.animate([{ transform: `translateY(${mark.y - y}px)` }, { transform: "none" }], { duration: 350, easing: "cubic-bezier(0.22, 1, 0.36, 1)" });
      }
      mark.y = y;
    }
    paths.replaceChildren(...lines);
  }

  function paint({ key, row, label, right, canvas }) {
    const lit = lights.get(key);
    if (!lit || !canvas) return;
    const since = now() - lit.at;
    const strength = Math.min(1, Math.max(0, 1 - since / FADE) * 1.6);
    const grown = still ? 1 : 1 - (1 - Math.min(1, since)) ** 3;
    const over = 4;
    const [width, height, scale] = [row.clientWidth, row.clientHeight + over * 2, devicePixelRatio || 1];
    if (!row.clientWidth) return;
    if (canvas.width !== Math.round(width * scale) || canvas.height !== Math.round(height * scale)) {
      canvas.width = Math.round(width * scale);
      canvas.height = Math.round(height * scale);
      canvas.style.width = `${width}px`;
      canvas.style.height = `${height}px`;
    }
    const ctx = canvas.getContext("2d");
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    ctx.clearRect(0, 0, width, height);
    const style = getComputedStyle(canvas);
    const x = parseFloat(getComputedStyle(row).paddingLeft) - 3;
    const base = light(ctx, { x, y: over + 1, width: right.offsetLeft - 9 - x, height: row.clientHeight - 2 }, key, [rgb(style.color), rgb(style.outlineColor), rgb(getComputedStyle(row).color), rgb(style.textDecorationColor)], {
      fill: lit.from + (lit.share - lit.from) * grown,
      sweep: !still && since < 1 ? since : null,
      strength,
      time: still ? lit.at : now(),
    });
    label.style.setProperty("--reach", `${Math.max(0, base - label.offsetLeft)}px`);
    label.style.setProperty("--lit", `${Math.round(strength * 100)}%`);
  }

  // Frames run only while something is lit and on screen, at the app's pace.
  function start() {
    if (!frame && seen && lights.size) frame = requestAnimationFrame(tick);
    for (const row of rows) paint(row);
  }
  function tick(at) {
    frame = 0;
    if (at - last > (still ? 500 : 1000 / 25)) {
      last = at;
      for (const row of rows) paint(row);
      const out = [...lights.keys()].filter((key) => age(key) >= FADE);
      if (out.length) {
        for (const key of out) {
          const { agent } = lights.get(key);
          lights.delete(key);
          if (rests && agents.get(agent)?.key === key) done(agent);
        }
        onFade();
      }
    }
    if (seen && lights.size && !frame) frame = requestAnimationFrame(tick);
  }
  new IntersectionObserver(([entry]) => {
    seen = entry.isIntersecting;
    start();
  }).observe(node);
  new ResizeObserver(() => {
    place();
    start();
  }).observe(node);

  // The row written last, kept in view inside what scrolls.
  function follow(scroller) {
    const row = rows.find(({ key }) => key === latest()?.key)?.row;
    if (!row) return;
    const [box, at] = [scroller.getBoundingClientRect(), row.getBoundingClientRect()];
    if (at.top < box.top) scroller.scrollTop += at.top - box.top - 28;
    else if (at.bottom > box.bottom) scroller.scrollTop += at.bottom - box.bottom + 8;
  }

  return { node, draw, follow, wrote, done, clear, latest, age, working: () => [...agents.keys()].sort() };
}

// What a section says of the whole change: its name, the lines added against
// those removed, and the file being written now.
export function panelHead(project, files, lines, latest) {
  const head = el("div", "panel-head", el("div", "", el("b", "", project), el("span", "branch", "main")));
  if (files) {
    head.append(el("div", "counts", el("i", "churn"), el("span", "dim", `${files} ${files === 1 ? "file" : "files"}`), el("span", "good", `+${lines}`), el("span", "bad", "−0")));
    const parts = latest?.key.split("/") ?? [];
    const file = parts.pop();
    head.append(el("div", "where", ...(file ? [`${parts.map((part) => `${part} › `).join("")}`, el("b", `agent-${latest.agent}`, file)] : [])));
  } else {
    head.append(el("div", "counts", el("span", "dim", "No changes")));
  }
  return head;
}

// A file's tile in the map: lit, with a ring, for as long as its row is.
export function lightTile(tile, age) {
  if (age === null || age >= FADE) return tile;
  tile.classList.add("lit");
  tile.style.animationDelay = `${-age}s`;
  return tile;
}

// --- History, on the app's pixel lattice (HistoryView.swift) ----------------------------

// Tall by doublings, so a small fix still stands beside a rewrite.
export const storeys = (lines) => (lines ? Math.min(14, 1 + Math.round(Math.log2(lines + 1) * 1.3)) : 1);
export function tower(lines, kind) {
  const column = el("i", `tower ${kind}`);
  column.style.setProperty("--storeys", storeys(lines));
  return column;
}
// Up to five bricks for a change's size.
const bricks = (lines) => el("span", "bricks", ...[1, 10, 50, 200, 1000].filter((size) => lines >= size).map(() => el("i")));
export function commitRow({ subject, lines, byAgent, head, uncommitted = 0 }) {
  if (uncommitted) {
    return el("div", "commit-row loose", el("span", "lane", art.uncommitted()), el("b", "", "Uncommitted"), el("span", "dim", `${uncommitted} ${uncommitted === 1 ? "file" : "files"}`), bricks(lines));
  }
  return el("div", "commit-row", el("span", "lane", byAgent ? art.agentCommit() : art.commit()), ...(head ? [el("span", "flag", "main")] : []), el("span", "subject", subject), bricks(lines));
}
