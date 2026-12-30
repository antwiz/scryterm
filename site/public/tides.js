// What the demo's agents build: drag the moon, and the sea follows it.
//
// The sea is a row of springs, one per pixel column, each pulled towards the
// moon and dragged along by its neighbours. It is drawn small and enlarged,
// so every pixel is a hard-edged one. Frames stop once the water is still
// and come back when the moon moves.

import { setSea, stopSea } from "./sound.js";

const CELL = 4; // CSS pixels per art pixel
const BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map((n) => (n + 0.5) / 16);
const BOAT = ["....l....", "....ll...", "....lll..", "....llll.", "....l....", "hhhhhhhhh", ".hhhhhhh."];

export function startTides(canvas, { still = false } = {}) {
  const pen = canvas.getContext("2d");
  let W = 0;
  let H = 0;
  let height = [];
  let speed = [];
  let stars = [];
  let moon = null;
  let boat = 0;
  let frame = 0;
  let held = false;
  let moved = 0;
  let quiet = 0;

  // The theme's colours, as the browser resolves them.
  let colour = {};
  function readColours() {
    const probe = document.createElement("i");
    canvas.parentElement.append(probe);
    for (const [name, value] of Object.entries({
      sky: "var(--sunk)", star: "var(--dim)", moon: "var(--text)", crater: "var(--dim)",
      sea: "color-mix(in srgb, var(--accent) 62%, var(--sunk))", deep: "color-mix(in srgb, var(--accent) 30%, var(--sunk))",
      foam: "var(--text)", sail: "var(--text)", hull: "var(--warn)",
    })) {
      probe.style.color = value;
      colour[name] = getComputedStyle(probe).color;
    }
    probe.remove();
  }

  function resize() {
    const box = canvas.getBoundingClientRect();
    const w = Math.max(40, Math.round(box.width / CELL));
    const h = Math.max(30, Math.round(box.height / CELL));
    if (w === W && h === H) return;
    const at = moon ? { x: moon.x / W, y: moon.y / H } : { x: 0.28, y: 0.26 };
    canvas.width = W = w;
    canvas.height = H = h;
    height = new Float32Array(W);
    speed = new Float32Array(W);
    moon = { x: at.x * W, y: at.y * H };
    boat = W * 0.66;
    stars = Array.from({ length: Math.round((W * H) / 260) }, (_, i) => [
      Math.floor((Math.sin(i * 91.7) * 0.5 + 0.5) * W),
      Math.floor((Math.sin(i * 47.3 + 2) * 0.5 + 0.5) * H * 0.62),
    ]);
    for (let x = 0; x < W; x++) height[x] = pull(x);
    draw();
  }

  // How far the water at x wants to rise: more under the moon, and more the
  // lower the moon hangs.
  const pull = (x) => {
    const near = Math.exp(-(((x - moon.x) / (W * 0.17)) ** 2));
    return near * H * (0.1 + 0.2 * Math.min(1, moon.y / (H * 0.55))) - H * 0.05;
  };

  function step() {
    let energy = 0;
    for (let i = 0; i < 2; i++) {
      for (let x = 0; x < W; x++) {
        const left = height[x ? x - 1 : 1];
        const right = height[x < W - 1 ? x + 1 : W - 2];
        speed[x] = (speed[x] + (pull(x) - height[x]) * 0.012 + (left + right - 2 * height[x]) * 0.24) * 0.975;
      }
      for (let x = 0; x < W; x++) height[x] += speed[x];
    }
    for (let x = 0; x < W; x++) energy += Math.abs(speed[x]);
    const drift = (moon.x - boat) * 0.012;
    boat = Math.max(7, Math.min(W - 7, boat + drift));
    return energy / W + Math.abs(drift) * 0.3;
  }

  function stamp(rows, left, top, key) {
    rows.forEach((row, y) => [...row].forEach((c, x) => {
      if (!key[c]) return;
      pen.fillStyle = key[c];
      pen.fillRect(left + x, top + y, 1, 1);
    }));
  }

  function draw() {
    pen.fillStyle = colour.sky;
    pen.fillRect(0, 0, W, H);
    pen.fillStyle = colour.star;
    for (const [x, y] of stars) pen.fillRect(x, y, 1, 1);

    const r = Math.max(6, Math.round(H * 0.09));
    const mx = Math.round(moon.x);
    const my = Math.round(moon.y);
    for (let y = -r; y <= r; y++) {
      for (let x = -r; x <= r; x++) {
        if (x * x + y * y > r * r + 1) continue;
        const shade = (x + y) / (r * 2.2);
        const pit = (x + r * 0.35) ** 2 + (y + r * 0.1) ** 2 < r * 0.5 || (x - r * 0.3) ** 2 + (y - r * 0.45) ** 2 < r * 0.35;
        pen.fillStyle = pit || shade > BAYER[((y + r) & 3) * 4 + ((x + r) & 3)] ? colour.crater : colour.moon;
        pen.fillRect(mx + x, my + y, 1, 1);
      }
    }

    const level = H * 0.72;
    for (let x = 0; x < W; x++) {
      const top = Math.round(level - height[x]);
      pen.fillStyle = colour.sea;
      pen.fillRect(x, top, 1, H - top);
      pen.fillStyle = colour.deep;
      for (let y = top + 2; y < H; y++) {
        if ((y - top) / (H * 0.42) > BAYER[(y & 3) * 4 + (x & 3)]) pen.fillRect(x, y, 1, 1);
      }
      pen.fillStyle = colour.foam;
      pen.fillRect(x, top, 1, 1);
      // Moonlight on the water, in broken lines under the moon.
      const off = Math.abs(x - moon.x);
      for (let y = top + 3; y < H; y += 3) {
        if (off < r * (0.9 - (y - top) / (H * 0.7)) && ((x * 7 + y * 5) % 11) > 3) pen.fillRect(x, y, 1, 1);
      }
    }
    const x = Math.round(boat);
    stamp(BOAT, x - 4, Math.round(level - height[x]) - 5, { l: colour.sail, h: colour.hull });
  }

  function tick() {
    frame = 0;
    const energy = step();
    draw();
    const loud = Math.min(1, energy * 2.2 + moved * 0.05);
    moved *= 0.8;
    setSea(loud);
    quiet = energy < 0.012 && !held ? quiet + 1 : 0;
    if (quiet < 20) wake();
  }
  function wake() {
    if (!frame) frame = requestAnimationFrame(tick);
  }

  function place(x, y) {
    const before = { ...moon };
    moon.x = Math.max(0, Math.min(W - 1, x));
    moon.y = Math.max(H * 0.1, Math.min(H * 0.55, y));
    moved += Math.hypot(moon.x - before.x, moon.y - before.y);
    canvas.setAttribute("aria-valuenow", String(Math.round((moon.x / (W - 1)) * 100)));
    quiet = 0;
    if (still) {
      // Reduced motion: the water is where it will come to rest.
      for (let i = 0; i < W; i++) height[i] = pull(i);
      boat = Math.max(7, Math.min(W - 7, moon.x));
      draw();
    } else {
      wake();
    }
  }
  const at = (event) => {
    const box = canvas.getBoundingClientRect();
    return [((event.clientX - box.left) / box.width) * W, ((event.clientY - box.top) / box.height) * H];
  };
  const down = (event) => {
    held = true;
    canvas.setPointerCapture(event.pointerId);
    place(...at(event));
  };
  const move = (event) => held && place(...at(event));
  const up = () => (held = false);
  const key = (event) => {
    const by = { ArrowLeft: [-6, 0], ArrowRight: [6, 0], ArrowUp: [0, -4], ArrowDown: [0, 4] }[event.key];
    if (!by) return;
    event.preventDefault();
    place(moon.x + by[0], moon.y + by[1]);
  };
  canvas.addEventListener("pointerdown", down);
  canvas.addEventListener("pointermove", move);
  canvas.addEventListener("pointerup", up);
  canvas.addEventListener("pointercancel", up);
  canvas.addEventListener("keydown", key);

  readColours();
  const watcher = new ResizeObserver(resize);
  watcher.observe(canvas);
  resize();
  if (!still) {
    // It opens with the tide still coming in.
    for (let x = 0; x < W; x++) height[x] = 0;
    wake();
  }

  return {
    recolour() {
      readColours();
      draw();
    },
    stop() {
      cancelAnimationFrame(frame);
      watcher.disconnect();
      stopSea();
    },
  };
}
