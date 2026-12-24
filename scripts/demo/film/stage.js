// The window as a slab in space, for the shots that move: laid back with its
// bottom edge towards the viewer, over a glow, its far side out of focus.
//
// A view is where the camera looks: `x` and `y` in the take's pixels, `width`
// how much of the take crosses the middle of the screen, and `tilt`, `yaw`
// and `roll` in degrees. With no tilt it is the flat picture. `lift` floats it
// that far above where it would be, `crop` keeps only [left, top, right,
// bottom] of the take, and `at` puts the point it looks at anywhere in front
// of the eye, [right, up, towards], for more than one window in a shot. Each
// pixel casts a ray at the slab, so nothing is stepped and nothing has a mesh.

const W = 1920, H = 1080;
const LENS = 1.75; // the screen is this many half-widths away: smaller is wider

const vertex = `#version 300 es
  in vec2 aAt; out vec2 vAt;
  void main() { vAt = aAt; gl_Position = vec4(aAt, 0.0, 1.0); }
`;
const fragment = `#version 300 es
  precision highp float;
  uniform sampler2D uTake;
  uniform vec2 uSize;      // the take, in its pixels
  uniform vec2 uLook;
  uniform float uDistance;
  uniform vec3 uOrigin;    // where the point looked at is, from the eye
  uniform vec4 uCrop;
  uniform float uDim;
  uniform vec3 uRight, uDown, uFacing; // the slab's own axes
  uniform float uSharp;    // 1 keeps a pixel's edges, for pixel art close up
  uniform float uFocus;    // how quickly it blurs away from where it looks
  uniform float uSheen;    // where a band of light lies across it, or below 0
  uniform vec3 uEdge, uGlow;
  in vec2 vAt; out vec4 colour;

  const float ROUND = 22.0, THICK = 34.0, LAYERS = 9.0;

  // Where the ray meets the slab "deep" under its face, in the take's pixels.
  vec3 meet(vec3 ray, float deep) {
    float along = (dot(uFacing, uOrigin) - deep) / dot(uFacing, ray);
    vec3 at = ray * along - uOrigin;
    return vec3(uLook + vec2(dot(at, uRight), dot(at, uDown)), along);
  }
  float outside(vec2 at) {
    vec2 d = abs(at - (uCrop.xy + uCrop.zw) * 0.5) - (uCrop.zw - uCrop.xy) * 0.5 + ROUND;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - ROUND;
  }
  vec3 take(vec2 at, vec2 dx, vec2 dy) {
    if (uSharp > 0.5) {
      // Between two texels only within a screen pixel of where they meet.
      vec2 wide = clamp(abs(dx) + abs(dy), 1e-4, 1.0);
      vec2 texel = at - 0.5;
      at = floor(texel) + 0.5 + clamp((fract(texel) - 0.5) / wide + 0.5, 0.0, 1.0);
    }
    return textureGrad(uTake, at / uSize, dx / uSize, dy / uSize).rgb;
  }

  void main() {
    vec3 ray = vec3(vAt.x, vAt.y * ${(H / W).toFixed(6)}, -${LENS.toFixed(3)});
    vec3 hit = meet(ray, 0.0);
    vec2 at = hit.xy, dx = dFdx(at), dy = dFdy(at);
    float pixel = min(max(length(dx), length(dy)), 40.0);
    bool ahead = hit.z > 0.0;
    colour = vec4(0.0);

    // Light from under it, on whatever it floats over.
    vec3 below = meet(ray, 260.0);
    if (below.z > 0.0) {
      float glow = exp(-max(outside(below.xy), 0.0) / 230.0) * 0.5;
      colour = vec4(uGlow * glow, glow * 0.6);
    }
    // Its sides, layer by layer from the bottom up.
    for (float i = LAYERS; i >= 1.0; i -= 1.0) {
      vec3 side = meet(ray, THICK * i / LAYERS);
      if (side.z <= 0.0) continue;
      float there = 1.0 - smoothstep(0.0, pixel * 1.5, outside(side.xy));
      vec3 shade = mix(uEdge * 0.75, uEdge * 0.3, i / LAYERS);
      colour = mix(colour, vec4(shade, 1.0), there);
    }
    if (!ahead) return;
    float edge = outside(at);
    float face = 1.0 - smoothstep(-pixel * 0.5, pixel, edge);
    if (face <= 0.0) return;

    // Out of focus by how much nearer or further than the look point it is.
    float far = hit.z * ${LENS.toFixed(3)} / uDistance - 1.0;
    float blur = max(abs(far) - 0.16, 0.0) * uFocus * uDistance * 0.018;
    vec3 seen = vec3(0.0);
    if (blur < 0.6) seen = take(at, dx, dy);
    else {
      for (int i = 0; i < 20; i++) {
        float turn = float(i) * 2.39996, reach = sqrt((float(i) + 0.5) / 20.0) * blur;
        seen += take(at + reach * vec2(cos(turn), sin(turn)), dx + vec2(blur * 0.35, 0.0), dy + vec2(0.0, blur * 0.35));
      }
      seen /= 20.0;
    }
    // The far side sinks into the dark; the band of light crosses.
    seen *= 1.0 - 0.6 * smoothstep(0.15, 1.3, far);
    float across = (at.x + at.y * 0.45) / (uSize.x + uSize.y * 0.45);
    seen += uGlow * 0.16 * exp(-pow((across - uSheen) / 0.07, 2.0));
    seen *= uDim;
    // A bright rim where the face ends.
    seen = mix(seen, uEdge * 1.5, smoothstep(-3.5 - pixel, -2.0, edge) * 0.9);
    colour = mix(colour, vec4(seen, 1.0), face);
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
const at = Object.fromEntries(["uSize", "uLook", "uDistance", "uRight", "uDown", "uFacing", "uSharp", "uFocus", "uSheen", "uEdge", "uGlow", "uOrigin", "uCrop", "uDim"]
  .map((name) => [name, gl.getUniformLocation(program, name)]));
gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
const fine = gl.getExtension("EXT_texture_filter_anisotropic");
if (fine) gl.texParameterf(gl.TEXTURE_2D, fine.TEXTURE_MAX_ANISOTROPY_EXT, 16);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
let shown = null;

// The slab's axes: turned about its own upright, laid back, then rolled. The
// viewer is along +z, so the bottom coming nearer is "down" gaining z.
function axes({ tilt = 0, yaw = 0, roll = 0 }) {
  const [t, y, r] = [tilt, yaw, roll].map((degrees) => degrees * Math.PI / 180);
  const turn = ([a, b, c]) => {
    [a, c] = [a * Math.cos(y) + c * Math.sin(y), -a * Math.sin(y) + c * Math.cos(y)];
    [b, c] = [b * Math.cos(t) + c * Math.sin(t), -b * Math.sin(t) + c * Math.cos(t)];
    return [a * Math.cos(r) - b * Math.sin(r), a * Math.sin(r) + b * Math.cos(r), c];
  };
  return { right: turn([1, 0, 0]), down: turn([0, -1, 0]), facing: turn([0, 0, 1]) };
}

function place({ at, width, lift = 0 }, facing) {
  const [x, y, z] = at ?? [0, 0, -width / 2 * LENS];
  return [x + facing[0] * lift, y + facing[1] * lift, z + facing[2] * lift];
}

export function stage(ctx, image, view, { sharp = false, focus = 1, sheen = -1, dim = 1, edge = [0.36, 0.31, 0.56], glow = [0.46, 0.38, 0.84] } = {}) {
  if (shown !== image) {
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
    gl.generateMipmap(gl.TEXTURE_2D);
    shown = image;
  }
  const { right, down, facing } = axes(view);
  const origin = place(view, facing);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  gl.uniform2f(at.uSize, image.width, image.height);
  gl.uniform2f(at.uLook, view.x, view.y);
  gl.uniform1f(at.uDistance, -origin[2]);
  gl.uniform3fv(at.uOrigin, origin);
  gl.uniform4fv(at.uCrop, view.crop ?? [0, 0, image.width, image.height]);
  gl.uniform1f(at.uDim, dim);
  gl.uniform3fv(at.uRight, right);
  gl.uniform3fv(at.uDown, down);
  gl.uniform3fv(at.uFacing, facing);
  gl.uniform1f(at.uSharp, sharp ? 1 : 0);
  gl.uniform1f(at.uFocus, focus);
  gl.uniform1f(at.uSheen, sheen);
  gl.uniform3fv(at.uEdge, edge);
  gl.uniform3fv(at.uGlow, glow);
  gl.viewport(0, 0, W, H);
  gl.drawArrays(gl.TRIANGLES, 0, 3);
  ctx.drawImage(canvas, 0, 0);
}

// Where a point of the take is on the screen, `lift` pixels above its face.
export function project(view, x, y, lift = 0) {
  const { right, down, facing } = axes(view);
  const from = place(view, facing);
  const u = x - view.x, v = y - view.y;
  const p = [0, 1, 2].map((i) => from[i] + right[i] * u + down[i] * v + facing[i] * lift);
  const near = LENS / Math.max(-p[2], 1);
  return [W / 2 + p[0] * near * W / 2, H / 2 - p[1] * near * W / 2];
}
