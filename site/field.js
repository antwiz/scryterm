// The page's background: a grid of terminal cells, drawn by a shader.
//
// It renders at one pixel per cell and the browser enlarges it with nearest
// sampling, so the shader runs a few thousand times a frame rather than a few
// million, and every cell comes out a hard-edged pixel. Brightness is
// quantized with an ordered dither, which is how pixel art shades.
//
// The pointer leaves a trail that glows and fades, the way Spritty's recency
// glow lights new output; a click throws a ring, the way a command's
// particles burst from the cursor.

import * as THREE from "three";

const CELL = 12;          // CSS pixels per cell
const TRAIL = 24;
const RIPPLES = 6;
const FRAME_MS = 1000 / 30;

const vertexShader = /* glsl */ `
  varying vec2 vUv;
  void main() {
    vUv = uv;
    gl_Position = vec4(position.xy, 0.0, 1.0);
  }
`;

const fragmentShader = /* glsl */ `
  precision highp float;

  uniform float uTime;
  uniform vec2  uGrid;
  uniform vec3  uTrail[${TRAIL}];
  uniform vec3  uRipples[${RIPPLES}];
  uniform vec3  uAccent;
  uniform float uScroll;
  uniform float uCalm;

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
    vec2 p = cell + 0.5;

    // Slow clouds that drift, and scroll with the page at a third its speed.
    vec2 q = vec2(p.x, p.y - uScroll * 0.33) * 0.055;
    float clouds = smoothstep(0.5, 0.86, fbm(q + vec2(uTime * 0.02, uTime * 0.012)));

    // Quieter down the middle, where the words are.
    float side = smoothstep(0.1, 0.5, abs(vUv.x - 0.5));
    float v = clouds * mix(0.3, 0.85, side) * (1.0 - 0.55 * uCalm);

    // The odd cell sparks, like a crumb thrown from a cursor.
    v += step(0.9978, hash(cell + floor(uTime * 1.4))) * 0.75;

    for (int i = 0; i < ${TRAIL}; i++) {
      vec3 t = uTrail[i];
      float age = uTime - t.z;
      if (age < 0.0 || age > 1.4) continue;
      vec2 d = p - t.xy;
      float r = 2.4 + age * 2.2;
      v += exp(-dot(d, d) / (r * r)) * (1.0 - age / 1.4) * 0.6;
    }

    for (int i = 0; i < ${RIPPLES}; i++) {
      vec3 r = uRipples[i];
      float age = uTime - r.z;
      if (age < 0.0 || age > 1.6) continue;
      float ring = 1.0 - smoothstep(0.0, 1.6, abs(length(p - r.xy) - age * 30.0));
      v += ring * (1.0 - age / 1.6);
    }

    float level = clamp(floor(v * 3.0 + bayer4(cell)), 0.0, 3.0);
    float alpha = level == 0.0 ? 0.0 : level == 1.0 ? 0.16 : level == 2.0 ? 0.42 : 0.9;
    vec3 color = level == 3.0 ? mix(uAccent, vec3(1.0), 0.3) : uAccent;
    gl_FragColor = vec4(color * alpha, alpha);
  }
`;

function rgb(hex) {
  const n = parseInt(hex.replace("#", ""), 16);
  return new THREE.Vector3(((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255);
}

export function startField(canvas, { accent, still }) {
  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: false, powerPreference: "low-power" });
  } catch {
    return null;
  }
  renderer.setPixelRatio(1);

  const uniforms = {
    uTime: { value: 0 },
    uGrid: { value: new THREE.Vector2(1, 1) },
    uTrail: { value: Array.from({ length: TRAIL }, () => new THREE.Vector3(0, 0, -99)) },
    uRipples: { value: Array.from({ length: RIPPLES }, () => new THREE.Vector3(0, 0, -99)) },
    uAccent: { value: rgb(accent) },
    uScroll: { value: 0 },
    uCalm: { value: 0 },
  };
  const scene = new THREE.Scene();
  scene.add(new THREE.Mesh(
    new THREE.PlaneGeometry(2, 2),
    new THREE.ShaderMaterial({ uniforms, vertexShader, fragmentShader, transparent: true, depthTest: false }),
  ));
  const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1);

  const target = uniforms.uAccent.value.clone();
  const clock = new THREE.Clock();
  let trailHead = 0, rippleHead = 0, last = -Infinity, lastCell = null;

  function resize() {
    const w = Math.ceil(innerWidth / CELL), h = Math.ceil(innerHeight / CELL);
    renderer.setSize(w, h, false);
    uniforms.uGrid.value.set(w, h);
    if (still) render();
  }

  function toCell(x, y) {
    const g = uniforms.uGrid.value;
    return [(x / innerWidth) * g.x, (1 - y / innerHeight) * g.y];
  }

  function render() {
    uniforms.uTime.value = clock.getElapsedTime();
    uniforms.uScroll.value = scrollY / CELL;
    uniforms.uAccent.value.lerp(target, 0.08);
    renderer.render(scene, camera);
  }

  function frame(now) {
    requestAnimationFrame(frame);
    if (now - last < FRAME_MS) return;
    last = now;
    render();
  }

  addEventListener("resize", resize);
  resize();

  if (still) {
    // Reduced motion: one quiet frame, no trail and no drift.
    render();
  } else {
    addEventListener("pointermove", (e) => {
      const [x, y] = toCell(e.clientX, e.clientY);
      if (lastCell && Math.hypot(x - lastCell[0], y - lastCell[1]) < 0.7) return;
      lastCell = [x, y];
      uniforms.uTrail.value[trailHead].set(x, y, clock.getElapsedTime());
      trailHead = (trailHead + 1) % TRAIL;
    }, { passive: true });
    addEventListener("pointerdown", (e) => {
      const [x, y] = toCell(e.clientX, e.clientY);
      uniforms.uRipples.value[rippleHead].set(x, y, clock.getElapsedTime());
      rippleHead = (rippleHead + 1) % RIPPLES;
    }, { passive: true });
    requestAnimationFrame(frame);
  }

  canvas.classList.add("on");

  return {
    setAccent(hex) {
      target.copy(rgb(hex));
      if (still) { uniforms.uAccent.value.copy(target); render(); }
    },
    setCalm(value) { uniforms.uCalm.value = value; },
  };
}
