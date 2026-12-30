// The Windows version, not written yet: its words stand in a blood-red mist,
// and drip. The words are the page's own text; this draws only what is round
// and under them, in the icon's dither, and thins it over them so they can be
// read. The mist parts round the pointer. It moves for a few seconds after it
// comes on screen or is stirred, and under reduced motion is drawn once.

import { clamp, cloud, step, threshold } from "./orb.js";

const CELL = 4; // CSS pixels to an art pixel, the page's --px
const FPS = 16;
const AWAKE = 9;
// Where along the word a drip falls from, how far in art pixels, and when.
const DRIPS = [[0.07, 5, 0.4], [0.31, 8, 1.8], [0.36, 3, 0.9], [0.62, 6, 3.1], [0.93, 9, 2.2]];

export function startBlood(box, { still }) {
  const word = box.querySelector("b");
  const canvas = document.createElement("canvas");
  canvas.setAttribute("aria-hidden", "true");
  const pen = canvas.getContext("2d");
  if (!pen) return;
  box.prepend(canvas);

  let image = null, tones = [], holes = [], from = null;
  let drift = 0, run = 0, stirred = -Infinity, before = 0, timer = 0, seen = false;
  let pointer = null, much = 0;

  function measure() {
    const all = canvas.getBoundingClientRect();
    if (!all.width) return;
    canvas.width = Math.round(all.width / CELL);
    canvas.height = Math.round(all.height / CELL);
    image = pen.createImageData(canvas.width, canvas.height);
    const inside = (node) => {
      const r = node.getBoundingClientRect();
      return { x: (r.x - all.x) / CELL, y: (r.y - all.y) / CELL, w: r.width / CELL, h: r.height / CELL };
    };
    holes = [...box.querySelectorAll("b, span")].map(inside);
    from = inside(word);
    paint();
  }

  // Darkest to lightest, from the three colours the style sheet gives.
  function recolour() {
    const style = getComputedStyle(canvas);
    tones = [style.borderTopColor, style.color, style.outlineColor].map((c) => c.match(/[\d.]+/g).slice(0, 3).map(Number));
    if (image) paint();
  }

  function paint() {
    const { width, height, data } = image;
    data.fill(0);
    const put = (x, y, tone) => {
      if (x < 0 || y < 0 || x >= width || y >= height) return;
      data.set(tone, (y * width + x) * 4);
      data[(y * width + x) * 4 + 3] = 255;
    };
    for (let y = 0; y < height; y++) {
      for (let x = 0; x < width; x++) {
        // Thick in the middle and gone before the edge, or the box would show.
        const u = (2 * (x + 0.5)) / width - 1, v = (2 * (y + 0.5)) / height - 1;
        const reach = 1 - step(0.35, 1, Math.hypot(u, v * 0.96));
        if (!reach) continue;
        const a = cloud(x / 26 - drift, y / 13, 41);
        let d = reach * step(0.3, 0.72, cloud(x / 30 + 1.8 * a + drift * 0.5, y / 9 + 1.4 * a, 47));
        for (const { x: l, y: t, w, h } of holes) {
          const off = Math.hypot(Math.max(l - x, 0, x - l - w), Math.max(t - y, 0, y - t - h));
          d *= 0.16 + 0.84 * step(0, 7, off);
        }
        if (much) d *= 1 - 0.95 * much * (1 - step(3, 13, Math.hypot(x - pointer.x, y - pointer.y)));
        const level = d * 3.2;
        const tone = Math.floor(level) + (level % 1 > threshold(x, y) ? 1 : 0);
        if (tone) put(x, y, tones[Math.min(tone, 3) - 1]);
      }
    }
    // The drips hang from the word's feet, each with a drop at its end.
    const foot = Math.round(from.y + from.h * 0.79);
    for (const [along, far, after] of DRIPS) {
      const x = Math.round(from.x + from.w * along);
      const long = Math.round(far * step(0, 5, still ? 9 : run - after));
      for (let y = 0; y < long; y++) put(x, foot + y, tones[1]);
      if (long > 3) put(x, foot + long, tones[2]);
    }
    pen.putImageData(image, 0, 0);
  }

  function frame() {
    timer = 0;
    const now = performance.now() / 1000;
    const pace = Math.min(now - before, 0.15);
    before = now;
    const left = clamp((stirred + AWAKE - now) / 3);
    drift += pace * 0.12 * left;
    run += pace;
    const open = pointer?.over ? 1 : 0;
    much += (open - much) * (1 - Math.exp(-pace * (open ? 9 : 2.5)));
    if (much < 0.01) much = 0;
    paint();
    if (left > 0 || (much && !open)) timer = setTimeout(() => requestAnimationFrame(frame), 1000 / FPS - 8);
  }
  function wake() {
    stirred = performance.now() / 1000;
    if (still || timer || !seen || !image || document.hidden) return;
    before = stirred;
    timer = setTimeout(() => requestAnimationFrame(frame), 0);
  }

  recolour();
  new ResizeObserver(measure).observe(canvas);
  document.fonts?.ready.then(measure);
  new MutationObserver(recolour).observe(document.documentElement, { attributeFilter: ["data-theme", "data-page"] });
  if (still) return;
  new IntersectionObserver(([entry]) => {
    seen = entry.isIntersecting;
    if (seen) wake();
    else stirred = -Infinity;
  }, { threshold: 0.3 }).observe(box);
  box.addEventListener("pointermove", (event) => {
    const all = canvas.getBoundingClientRect();
    pointer = { x: (event.clientX - all.x) / CELL, y: (event.clientY - all.y) / CELL, over: event.pointerType !== "touch" };
    wake();
  }, { passive: true });
  box.addEventListener("pointerleave", () => {
    if (pointer) pointer.over = false;
    wake();
  });
}
