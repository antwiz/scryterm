// A window seen in the crystal ball: bent by the glass, with the icon's dithered
// violet closing in from the rim and mist turning at the bottom of it.

const W = 1920, H = 1080;
const vertex = `#version 300 es
  in vec2 aAt; void main() { gl_Position = vec4(aAt, 0.0, 1.0); }
`;
const fragment = `#version 300 es
  precision highp float;
  uniform sampler2D uTake;
  uniform vec2 uSize, uCentre, uLook;
  uniform float uRadius, uWide, uBend, uMist, uTime, uDot, uThere;
  out vec4 colour;

  const vec3 TONES[5] = vec3[5](vec3(0.247, 0.184, 0.541), vec3(0.459, 0.376, 0.839), vec3(0.651, 0.565, 1.0), vec3(0.808, 0.761, 1.0), vec3(0.957, 0.941, 1.0));
  const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
  float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
  float noise(vec2 p) {
    vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
  }
  float cloud(vec2 p) { return 0.55 * noise(p) + 0.3 * noise(p * 2.1 + 7.0) + 0.15 * noise(p * 4.3 + 3.0); }
  vec3 tone(float v, float limit) {
    float p = clamp(v, 0.0, 1.0) * 4.0; int i = int(min(floor(p), 3.0));
    return p - float(i) > limit ? TONES[i + 1] : TONES[i];
  }

  void main() {
    vec2 at = vec2(gl_FragCoord.x, ${H}.0 - gl_FragCoord.y);
    ivec2 block = ivec2(floor(at / uDot));
    float limit = (BAYER[(block.y % 4) * 4 + block.x % 4] + 0.5) / 16.0;
    vec2 d = (at - uCentre) / uRadius;
    vec2 c = ((vec2(block) + 0.5) * uDot - uCentre) / uRadius;
    float r = length(c);
    if (r > 1.0) { colour = vec4(0.0); return; }

    // The glass bends what is behind it more the nearer the rim.
    float bend = 1.0 + uBend * 1.25 * pow(length(d), 3.0);
    vec2 on = uLook + d * uWide * 0.5 * bend;
    vec3 seen = texture(uTake, on / uSize).rgb;
    if (on.x < 0.0 || on.y < 0.0 || on.x > uSize.x || on.y > uSize.y) seen = vec3(0.086, 0.082, 0.114);

    vec3 facing = vec3(c, sqrt(max(1.0 - r * r, 0.0)));
    float lit = dot(facing, normalize(vec3(-0.52, -0.6, 0.6)));
    float rim = smoothstep(0.72, 1.02, r) * uBend;
    if (rim > limit) seen = tone(0.12 + 0.62 * max(lit, 0.0), limit);
    else seen *= 0.86 + 0.3 * max(lit, 0.0);
    // Mist: at the foot of it always, and all through it as what it shows turns.
    float low = smoothstep(-0.1, 1.0, c.y) * 0.75 * uBend + uMist * 1.15;
    vec2 p = c * 1.7 + vec2(uTime * 0.35, 0.0);
    float strands = smoothstep(0.32, 0.72, cloud(p + 2.0 * cloud(p * 1.3 + uTime * 0.2)));
    float thick = low * (0.35 + strands);
    if (thick > limit * 0.9 + 0.12) seen = tone(0.1 + strands * 0.75, limit);
    // The window's own shine.
    float shine = 1.0 - smoothstep(0.05, 0.2, length((c - vec2(-0.5, -0.56)) * vec2(1.0, 1.5)));
    if (shine * uBend > limit + 0.05) seen = vec3(1.0);
    colour = vec4(seen, 1.0) * uThere;
  }
`;
const canvas = new OffscreenCanvas(W, H);
const gl = canvas.getContext("webgl2", { antialias: false, premultipliedAlpha: true, preserveDrawingBuffer: true });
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
const set = (name, ...v) => gl[`uniform${v.length}f`](gl.getUniformLocation(program, name), ...v);
gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);

// `look` is [x, y, width]: the middle of what is seen of the take, and how much
// of it crosses the ball. `bend` is 1 for glass, 0 once through it.
export function glass(ctx, image, { centre, radius, look, bend = 1, mist = 0, there = 1, time = 0 }) {
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
  gl.generateMipmap(gl.TEXTURE_2D);
  set("uSize", image.width, image.height);
  set("uCentre", ...centre);
  set("uLook", look[0], look[1]);
  set("uWide", look[2]);
  set("uRadius", radius);
  set("uBend", bend);
  set("uMist", mist);
  set("uTime", time);
  set("uDot", 8);
  set("uThere", there);
  gl.viewport(0, 0, W, H);
  gl.drawArrays(gl.TRIANGLES, 0, 3);
  ctx.drawImage(canvas, 0, 0);
}
