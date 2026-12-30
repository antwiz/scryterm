// The page's background: a grid of terminal cells, drawn by a shader.
//
// A cell is CELL CSS pixels, enlarged by the browser with nearest sampling, so
// every cell comes out a hard-edged pixel. At two CSS pixels per cell the
// shader runs about half a million times a frame on a large window, at most 30
// frames a second; the count goes as one over CELL squared.
// Brightness is quantized with an ordered dither, which is how pixel art
// shades.
//
// The pointer leaves a trail that glows and fades, the way Scry's recency
// glow lights new output; a click throws a ring, the way a command's
// particles burst from the cursor.
//
// The mist settles, as the app goes quiet at rest: it drifts slower and
// slower and sinks to the bottom of the window, and once it has settled no
// frame is drawn at all. Frames come back only for something new -- the
// pointer stirring it, a click, a scroll, a resize -- and stop again once
// that has faded. Settling is time measured on its own clock, so a stir does
// not wake the drift: it lights the mist round the pointer and lets it lie.

const CELL = 2;           // CSS pixels per cell: the size of a pixel
const SHAPE = 12;         // CSS pixels the clouds, trail and rings are scaled to
const WORDS = 1120;       // CSS pixels the page's column is wide, as --gutter has it
const TRAIL = 24;
const RIPPLES = 6;
const FRAME_MS = 1000 / 30;
const SETTLE_S = 12;      // seconds for the drift to slow to a third
const STILL = 0.03;       // the drift's speed at which it counts as settled
const STIR_S = 3;         // how long a stir or a click keeps frames coming

const vertexShader = /* glsl */ `
  attribute vec2 aAt;
  varying vec2 vUv;
  void main() {
    vUv = aAt * 0.5 + 0.5;
    gl_Position = vec4(aAt, 0.0, 1.0);
  }
`;

const fragmentShader = /* glsl */ `
  precision highp float;

  uniform float uTime;   // seconds, for the trail and rings
  uniform float uDrift;  // seconds as the mist feels them, slowing to a stop
  uniform float uSettle; // 0 while the mist drifts, 1 once it lies at the bottom
  uniform vec2  uGrid;
  uniform vec3  uTrail[${TRAIL}];
  uniform vec3  uMotion[${TRAIL}];
  uniform vec3  uRipples[${RIPPLES}];
  uniform vec3  uAccent;
  uniform vec3  uGlint;  // what the thickest mist turns towards: the text colour
  uniform float uWords;  // half the width of the column of words, of the window's
  uniform float uScroll;
  uniform float uCalm;
  uniform float uShape;

  varying vec2 vUv;

  float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
  }

  float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x),
               mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
  }

  float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.03; a *= 0.5; }
    return v;
  }

  // A 4x4 Bayer matrix without a lookup table.
  float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
  float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

  void main() {
    vec2 cell = floor(vUv * uGrid);
    // Shapes are measured in units of SHAPE CSS pixels, so a finer grid
    // draws the same clouds and trail with smaller pixels.
    vec2 p = (cell + 0.5) * uShape;

    // Mist over the whole page, as in a crystal ball at rest: a thin haze
    // everywhere and thicker wisps folding slowly into one another. One
    // noise bends the other, which is what makes it fold rather than slide.
    // It scrolls with the page at a third its speed, and sinks as it settles.
    vec2 q = vec2(p.x, p.y - uScroll * uShape * 0.33 + uSettle * 40.0) * 0.05;
    vec2 flow = vec2(uDrift * 0.02, uDrift * 0.012);
    float fold = fbm(q * 1.4 - flow * 1.5);
    float drift = fbm(q + flow + 1.3 * vec2(fold, 1.0 - fold));
    float haze = smoothstep(0.25, 0.65, drift);
    float wisp = smoothstep(0.5, 0.8, drift);

    // Quieter behind the column of words, and full in the margins. A window
    // with no margins keeps a little more behind the words, or a phone
    // would show none.
    float side = smoothstep(uWords * 0.8, uWords + 0.12, abs(vUv.x - 0.5));
    float quiet = mix(0.5, 0.7, smoothstep(0.42, 0.5, uWords));
    // Settled, it lies in a bank along the bottom of the window, thickest at
    // the edge.
    float low = smoothstep(0.45, 0.0, vUv.y) * 1.3;
    float sink = mix(1.0, low, uSettle);
    float v = (haze * 0.34 + wisp * 0.5) * mix(quiet, 1.0, side) * (1.0 - 0.4 * uCalm) * sink;
    float pale = wisp * side * 0.4 * sink;

    // The odd cell sparks, like a crumb thrown from a cursor, until it settles.
    v += step(0.9978, hash(cell + floor(uDrift * 1.4))) * 0.75 * (1.0 - uSettle);

    // The pointer stirs mist, as in a crystal ball: where it has been, the
    // page clouds over with wisps that curl round its path and slowly
    // settle. Each trail point adds presence and a swirl about itself; the
    // swirl bends the noise the wisps are cut from, so they turn as they
    // fade. A quick pointer stirs more than a slow one.
    float presence = 0.0;
    vec2 swirl = vec2(0.0);
    for (int i = 0; i < ${TRAIL}; i++) {
      vec3 t = uTrail[i];
      vec3 m = uMotion[i];
      float age = uTime - t.z;
      if (age < 0.0 || age > 2.8) continue;
      float coast = (1.0 - exp(-age * 2.0)) / 2.0;
      vec2 c = t.xy * uShape + m.xy * coast + vec2(0.0, age * 0.7);
      vec2 d = p - c;
      float r = 2.6 + age * 2.4;
      float fade = 1.0 - age / 2.8;
      float w = exp(-dot(d, d) / (r * r)) * fade * fade * (0.35 + 0.65 * m.z);
      presence += w;
      // Alternate points turn opposite ways, so the mist folds over itself.
      float turn = mod(float(i), 2.0) * 2.0 - 1.0;
      swirl += vec2(-d.y, d.x) * w * turn * (0.6 + age * 0.8);
    }
    if (presence > 0.01) {
      vec2 q = p * 0.16 + swirl * 0.2 + vec2(uTime * 0.05, uTime * 0.08);
      float mist = fbm(q + 1.6 * fbm(q * 1.7 - uTime * 0.12));
      float wisps = smoothstep(0.38, 0.78, mist);
      float veil = min(presence, 1.0);
      v += veil * (0.16 + wisps * 0.58);
      // The densest wisps catch the light, paler than the rest; now and
      // then a glint deep in the mist.
      float lit = veil * smoothstep(0.6, 0.85, mist);
      pale = max(pale, lit);
      v += step(0.993, hash(cell + floor(uTime * 8.0))) * lit * 0.8;
    }

    // A click's ring, faint and wavering.
    for (int i = 0; i < ${RIPPLES}; i++) {
      vec3 r = uRipples[i];
      float age = uTime - r.z;
      if (age < 0.0 || age > 1.6) continue;
      float wobble = (noise(p * 0.35 + uTime * 2.0) - 0.5) * 3.0;
      float ring = 1.0 - smoothstep(0.0, 1.6, abs(length(p - r.xy * uShape) - age * 30.0 + wobble));
      v += ring * (1.0 - age / 1.6) * 0.45;
    }

    float level = clamp(floor(v * 3.0 + bayer4(cell)), 0.0, 3.0);
    float alpha = level == 0.0 ? 0.0 : level == 1.0 ? 0.16 : level == 2.0 ? 0.42 : 0.9;
    vec3 color = mix(uAccent, uGlint, (level == 3.0 ? 0.3 : 0.0) + pale * 0.35);
    gl_FragColor = vec4(color * alpha, alpha);
  }
`;

// A computed colour, "rgb(166, 144, 255)", as the shader takes it.
const rgb = (color) => color.match(/[\d.]+/g).slice(0, 3).map((part) => part / 255);

function compile(gl) {
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertexShader], [gl.FRAGMENT_SHADER, fragmentShader]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
  }
  gl.linkProgram(program);
  return gl.getProgramParameter(program, gl.LINK_STATUS) ? program : null;
}

// Draws into `canvas`, whose CSS `color` is the mist's and `outline-color` its
// glints'. Without WebGL it draws nothing and the page is plain.
export function startField(canvas, { still }) {
  const gl = canvas.getContext("webgl", { antialias: false, depth: false, powerPreference: "low-power" });
  const program = gl && compile(gl);
  if (!program) return null;
  gl.useProgram(program);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(gl.getAttribLocation(program, "aAt"));
  gl.vertexAttribPointer(gl.getAttribLocation(program, "aAt"), 2, gl.FLOAT, false, 0, 0);
  const at = (name) => gl.getUniformLocation(program, name);
  const where = Object.fromEntries(
    ["uTime", "uDrift", "uSettle", "uGrid", "uTrail", "uMotion", "uRipples", "uAccent", "uGlint", "uWords", "uScroll", "uCalm"]
      .map((name) => [name, at(name)]));
  gl.uniform1f(at("uShape"), CELL / SHAPE);

  // Each trail point and ring is a place and the time it was made, long ago
  // until there is one.
  const trail = new Float32Array(TRAIL * 3).fill(-99);
  const motion = new Float32Array(TRAIL * 3);
  const ripples = new Float32Array(RIPPLES * 3).fill(-99);
  const started = performance.now();
  const seconds = () => (performance.now() - started) / 1000;
  let columns = 1, rows = 1, drift = 0;
  let trailHead = 0, rippleHead = 0, lastCell = null;
  let before = 0, stirred = -Infinity, scheduled = false, running = false, timer = 0, slow = false;

  // The drift's speed at `t` seconds: falling away from 1 towards 0.
  const speed = (t) => (still ? 0 : Math.exp(-t / SETTLE_S));

  function render() {
    const t = seconds();
    // The mist's own clock runs at the drift's speed, so it slows to a halt
    // rather than freezing mid-fold.
    drift += (t - before) * speed(t);
    before = t;
    gl.uniform1f(where.uTime, t);
    gl.uniform1f(where.uDrift, drift);
    gl.uniform1f(where.uSettle, still ? 0 : 1 - speed(t));
    gl.uniform1f(where.uScroll, scrollY / CELL);
    gl.uniform1f(where.uCalm, Math.min(1, scrollY / innerHeight));
    gl.uniform3fv(where.uTrail, trail);
    gl.uniform3fv(where.uMotion, motion);
    gl.uniform3fv(where.uRipples, ripples);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  // Frames while the mist drifts or something stirred it, fewer as the
  // drift slows; none once both are over. Between frames the loop sleeps on
  // a timer rather than waking at the display's rate to skip most of them.
  function frame() {
    const t = seconds();
    const stirring = t - stirred < STIR_S;
    const s = speed(t);
    render();
    if (!stirring && s < STILL) {
      running = false;
      return;
    }
    const interval = stirring || s > 0.5 ? FRAME_MS : s > 0.15 ? FRAME_MS * 2 : FRAME_MS * 4;
    slow = interval > FRAME_MS;
    timer = setTimeout(() => {
      timer = 0;
      requestAnimationFrame(frame);
    }, interval);
  }

  // Stirred during a slow frame's wait, the loop draws at once rather than
  // finish it; at full rate it keeps its pace.
  function wake() {
    if (running) {
      if (timer && slow) {
        clearTimeout(timer);
        timer = 0;
        requestAnimationFrame(frame);
      }
      return;
    }
    running = true;
    requestAnimationFrame(frame);
  }

  // One frame for a change that moves nothing by itself: a scroll, a resize.
  function redraw() {
    if (running || scheduled) return;
    scheduled = true;
    requestAnimationFrame(() => {
      scheduled = false;
      render();
    });
  }

  function resize() {
    columns = canvas.width = Math.ceil(innerWidth / CELL);
    rows = canvas.height = Math.ceil(innerHeight / CELL);
    gl.viewport(0, 0, columns, rows);
    gl.uniform2f(where.uGrid, columns, rows);
    gl.uniform1f(where.uWords, Math.min(0.5, WORDS / 2 / innerWidth));
    redraw();
  }

  function recolour() {
    const style = getComputedStyle(canvas);
    gl.uniform3fv(where.uAccent, rgb(style.color));
    gl.uniform3fv(where.uGlint, rgb(style.outlineColor));
    redraw();
  }

  const toCell = (x, y) => [(x / innerWidth) * columns, (1 - y / innerHeight) * rows];

  function ring(clientX, clientY) {
    if (still) return;
    const [x, y] = toCell(clientX, clientY);
    stirred = seconds();
    ripples.set([x, y, stirred], rippleHead * 3);
    rippleHead = (rippleHead + 1) % RIPPLES;
    wake();
  }

  addEventListener("resize", resize);
  addEventListener("scroll", redraw, { passive: true });
  // The page's theme, its day or night, and an accent of the reader's own are
  // all set on the root.
  new MutationObserver(recolour).observe(document.documentElement, {
    attributeFilter: ["data-theme", "data-page", "style"],
  });
  // A context the system takes back leaves the page plain.
  canvas.addEventListener("webglcontextlost", () => canvas.classList.remove("on"));
  recolour();
  resize();

  if (still) {
    // Reduced motion: the mist over the whole page, one frame of it, and no
    // trail.
    render();
  } else {
    addEventListener("pointermove", (e) => {
      const [x, y] = toCell(e.clientX, e.clientY);
      // Spaced in shape units, so the trail is as long at any pixel size.
      const scale = CELL / SHAPE;
      const now = seconds();
      const moved = lastCell ? Math.hypot(x - lastCell[0], y - lastCell[1]) * scale : 0;
      if (lastCell && moved < 0.7) return;
      // Speed in shape units a second; a pause between moves starts afresh.
      const dt = lastCell ? Math.max(now - lastCell[2], 1 / 120) : 1;
      const speed = dt > 0.25 ? 0 : moved / dt;
      const angle = lastCell ? Math.atan2(y - lastCell[1], x - lastCell[0]) + (Math.random() - 0.5) * 1.2 : 0;
      const throwSpeed = Math.min(speed, 60) * 0.12;
      trail.set([x, y, now], trailHead * 3);
      motion.set([Math.cos(angle) * throwSpeed, Math.sin(angle) * throwSpeed, Math.min(1, speed / 40)], trailHead * 3);
      trailHead = (trailHead + 1) % TRAIL;
      lastCell = [x, y, now];
      stirred = now;
      wake();
    }, { passive: true });
    addEventListener("pointerdown", (e) => ring(e.clientX, e.clientY), { passive: true });
    wake();
  }

  canvas.classList.add("on");
  return { ring };
}
