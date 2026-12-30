// The website's mist, thick enough to fill a screen. The noise and the
// ordered dither are field.js's and the tones are the icon's (orb.js), but
// each frame is a function of its time alone, so a film can be drawn in any
// order and comes out the same twice.

const CELL = 6; // film pixels to an art pixel
export const COLUMNS = 1920 / CELL, ROWS = 1080 / CELL;

const vertex = `
  attribute vec2 aAt;
  varying vec2 vUv;
  void main() { vUv = aAt * 0.5 + 0.5; gl_Position = vec4(aAt, 0.0, 1.0); }
`;
const fragment = `
  precision highp float;
  uniform float uTime;
  uniform float uCover;  // 0 no mist, 1 nothing but mist
  uniform float uBank;   // how far up the screen a bank along the bottom reaches
  uniform vec4  uHole;   // where it parts: x, y (from the top left), radius, how far
  uniform vec2  uFront;  // a wall of it crossing: its middle across the screen, half its width
  uniform vec2  uRush;   // how fast it streams out of the hole, and for how long it has
  uniform vec3  uTones[5];
  varying vec2 vUv;

  float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
  }
  float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p), u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x),
               mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
  }
  float fbm(vec2 p) {
    float v = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { v += a * noise(p); p *= 2.03; a *= 0.5; }
    return v;
  }
  float bayer2(vec2 a) { a = floor(a); return fract(dot(a, vec2(0.5, a.y * 0.75))); }
  float bayer4(vec2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

  void main() {
    vec2 grid = vec2(${COLUMNS}.0, ${ROWS}.0);
    vec2 cell = floor(vec2(vUv.x, 1.0 - vUv.y) * grid);
    vec2 p = (cell + 0.5) / grid.y;                       // in screen heights
    vec2 hole = vec2(uHole.x * grid.x / grid.y, uHole.y);
    vec2 out_ = p - hole;
    float away = length(out_);
    // Streaming outwards, the mist is sampled from nearer the hole.
    vec2 q = hole + out_ / (1.0 + uRush.x * uRush.y);
    q = q * vec2(2.1, 3.4) + vec2(uTime * 0.06, uTime * 0.02);
    float fold = fbm(q * 1.4 - uTime * 0.05);
    float smoke = fbm(q + 1.5 * vec2(fold, 1.0 - fold));
    float wisp = smoothstep(0.3, 0.72, smoke);

    float there = uCover * (0.9 + 0.5 * wisp) + (uCover - 0.5) * 0.5 * step(0.001, uCover);
    float low = smoothstep(1.0 - uBank, 1.0 - uBank * 0.25, p.y);
    there = max(there, low * (0.25 + 1.1 * wisp) * step(0.001, uBank));
    if (uFront.y > 0.0) {
      float ragged = (fbm(p * vec2(1.6, 3.0) + vec2(0.0, uTime * 0.2)) - 0.5) * 0.34;
      float d = abs(vUv.x - uFront.x + ragged) / uFront.y;
      there = max(there, smoothstep(1.0, 0.55, d) * 1.5);
    }
    float edge = uHole.z * (0.78 + 0.5 * smoke);
    there *= 1.0 - uHole.w * smoothstep(edge, edge * 0.55, away);

    if (there <= bayer4(cell) + 0.02) { gl_FragColor = vec4(0.0); return; }
    // The rim of the hole and the thickest wisps catch the light.
    float lit = 0.12 + 0.72 * wisp + 0.22 * uHole.w * smoothstep(0.2, 0.0, abs(away - edge));
    float tone = clamp(lit, 0.0, 0.999) * 4.0;
    float level = floor(tone) + step(bayer4(cell + vec2(1, 2)), fract(tone));
    vec3 colour = level < 0.5 ? uTones[0] : level < 1.5 ? uTones[1] : level < 2.5 ? uTones[2]
      : level < 3.5 ? uTones[3] : uTones[4];
    gl_FragColor = vec4(colour, 1.0);
  }
`;

export const tones = (...colours) => colours.flatMap((c) => [1, 3, 5].map((i) => parseInt(c.slice(i, i + 2), 16) / 255));
export const NIGHT_MIST = tones("#1c1929", "#2b2446", "#4a3a96", "#7560d6", "#a690ff");

const canvas = new OffscreenCanvas(COLUMNS, ROWS);
const gl = canvas.getContext("webgl", { antialias: false, depth: false, preserveDrawingBuffer: true });
const program = gl.createProgram();
for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
  const shader = gl.createShader(type);
  gl.shaderSource(shader, source);
  gl.compileShader(shader);
  if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
  gl.attachShader(program, shader);
}
gl.linkProgram(program);
gl.useProgram(program);
gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
gl.enableVertexAttribArray(gl.getAttribLocation(program, "aAt"));
gl.vertexAttribPointer(gl.getAttribLocation(program, "aAt"), 2, gl.FLOAT, false, 0, 0);
const at = Object.fromEntries(["uTime", "uCover", "uBank", "uHole", "uFront", "uRush", "uTones"]
  .map((name) => [name, gl.getUniformLocation(program, name)]));

export function mist(ctx, time, { cover = 0, bank = 0, hole = [0.5, 0.5, 0, 0], front = [0, 0], rush = [0, 0], colours = NIGHT_MIST }) {
  gl.uniform1f(at.uTime, time);
  gl.uniform1f(at.uCover, cover);
  gl.uniform1f(at.uBank, bank);
  gl.uniform4fv(at.uHole, hole);
  gl.uniform2fv(at.uFront, front);
  gl.uniform2fv(at.uRush, rush);
  gl.uniform3fv(at.uTones, colours);
  gl.clear(gl.COLOR_BUFFER_BIT);
  gl.drawArrays(gl.TRIANGLES, 0, 3);
  ctx.imageSmoothingEnabled = false;
  ctx.drawImage(canvas, 0, 0, 1920, 1080);
  ctx.imageSmoothingEnabled = true;
}
