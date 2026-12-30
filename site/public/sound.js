// The page's sounds, made here with Web Audio: no files to fetch.
//
// A sound answers something the reader did, or what that set going. Nothing
// plays before their first click or key, nothing loops but the sea while its
// window is open, and a hidden tab is silent. The choice to mute is kept.

const KEY = "scry-muted";
let muted = false;
try {
  muted = localStorage.getItem(KEY) === "1";
} catch {}

let context = null;
let master = null;
let hiss = null;
let touched = false;
for (const event of ["pointerdown", "keydown"]) {
  addEventListener(event, () => (touched = true), { capture: true, once: true });
}

function audio() {
  if (muted || !touched || document.hidden) return null;
  if (!context) {
    const Context = window.AudioContext ?? window.webkitAudioContext;
    if (!Context) return null;
    context = new Context();
    master = context.createGain();
    master.gain.value = 0.55;
    // Several agents can write at once; this keeps a pile of notes level.
    const limit = context.createDynamicsCompressor();
    limit.threshold.value = -16;
    limit.ratio.value = 8;
    master.connect(limit).connect(context.destination);
    hiss = context.createBuffer(1, context.sampleRate, context.sampleRate);
    const data = hiss.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
  }
  if (context.state === "suspended") context.resume();
  return context;
}

function tone(frequency, { to = frequency, type = "triangle", at = 0, length = 0.14, gain = 0.12, cut = 5000 } = {}) {
  const now = context.currentTime + 0.005 + at;
  const source = context.createOscillator();
  const filter = context.createBiquadFilter();
  const level = context.createGain();
  source.type = type;
  source.frequency.setValueAtTime(frequency, now);
  source.frequency.exponentialRampToValueAtTime(to, now + length);
  filter.type = "lowpass";
  filter.frequency.value = cut;
  level.gain.setValueAtTime(0.0001, now);
  level.gain.exponentialRampToValueAtTime(gain, now + 0.006);
  level.gain.exponentialRampToValueAtTime(0.0001, now + length);
  source.connect(filter).connect(level).connect(master);
  source.start(now);
  source.stop(now + length + 0.02);
}

function click(frequency, { to = frequency, at = 0, rise = 0, length = 0.02, gain = 0.2, q = 1.2 } = {}) {
  const now = context.currentTime + 0.005 + at;
  const source = context.createBufferSource();
  const filter = context.createBiquadFilter();
  const level = context.createGain();
  source.buffer = hiss;
  filter.type = "bandpass";
  filter.frequency.setValueAtTime(frequency, now);
  filter.frequency.exponentialRampToValueAtTime(to, now + length);
  filter.Q.value = q;
  level.gain.setValueAtTime(rise ? 0.0001 : gain, now);
  if (rise) level.gain.exponentialRampToValueAtTime(gain, now + rise);
  level.gain.exponentialRampToValueAtTime(0.0001, now + length);
  source.connect(filter).connect(level).connect(master);
  source.start(now, Math.random() * 0.8, length + 0.02);
}

// A spell is built from longer, shaped sounds. `f`, `g`, `cut` and `pan` are
// [seconds, value] points for its pitch, loudness, filter and side; `room` is
// how much of it echoes and `rough` overdrives it. It goes past the limiter
// above, which would lift its quiet start to the level of its blast.
let hall = null;
function spell(level, build) {
  const start = context.currentTime + 0.005;
  if (!hall) {
    hall = context.createConvolver();
    const echo = context.createBuffer(1, context.sampleRate * 1.1, context.sampleRate);
    const data = echo.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = (Math.random() * 2 - 1) * (1 - i / data.length) ** 3.2;
    hall.buffer = echo;
    const wet = context.createGain();
    wet.gain.value = 0.5;
    hall.connect(wet).connect(context.destination);
  }
  const out = context.createGain();
  out.gain.value = level;
  out.connect(context.destination);
  let drive = null;
  const shape = (param, points, at) => {
    param.setValueAtTime(Math.max(points[0][1], 1e-4), at);
    for (const [t, value] of points.slice(1)) param.exponentialRampToValueAtTime(Math.max(value, 1e-4), at + t);
  };
  const finish = (node, { g, at = 0, room = 0, rough, pan }) => {
    if (pan && context.createStereoPanner) {
      const side = context.createStereoPanner();
      side.pan.setValueAtTime(pan[0][1], start + at);
      for (const [t, value] of pan.slice(1)) side.pan.linearRampToValueAtTime(value, start + at + t);
      node = node.connect(side);
    }
    const gain = context.createGain();
    shape(gain.gain, g, start + at);
    node.connect(gain);
    if (rough && !drive) {
      drive = context.createWaveShaper();
      drive.curve = Float32Array.from({ length: 257 }, (_, i) => Math.tanh((i / 128 - 1) * 5));
      drive.connect(out);
    }
    gain.connect(rough ? drive : out);
    if (room) {
      const send = context.createGain();
      send.gain.value = room * level;
      gain.connect(send).connect(hall);
    }
    return start + at + g.at(-1)[0] + 0.02;
  };
  const kit = {
    voice(options) {
      const { type = "sine", f, fm, cut, at = 0 } = options;
      const source = context.createOscillator();
      source.type = type;
      shape(source.frequency, f, start + at);
      let node = source, wobble = null;
      if (fm) {
        wobble = context.createOscillator();
        const depth = context.createGain();
        wobble.frequency.value = fm[0];
        shape(depth.gain, fm[1], start + at);
        wobble.connect(depth).connect(source.frequency);
        wobble.start(start + at);
      }
      if (cut) {
        const filter = context.createBiquadFilter();
        filter.type = "lowpass";
        shape(filter.frequency, cut, start + at);
        node = source.connect(filter);
      }
      const end = finish(node, options);
      source.start(start + at);
      source.stop(end);
      wobble?.stop(end);
    },
    air(options) {
      const { f, q = 1, kind = "bandpass", at = 0 } = options;
      const source = context.createBufferSource();
      source.buffer = hiss;
      source.loop = true;
      const filter = context.createBiquadFilter();
      filter.type = kind;
      filter.Q.value = q;
      shape(filter.frequency, f, start + at);
      const end = finish(source.connect(filter), options);
      source.start(start + at, Math.random());
      source.stop(end);
    },
    crackle(count, from, to, gain) {
      for (let i = 0; i < count; i++) kit.air({ at: from + Math.random() ** 1.6 * (to - from), f: [[0, 1200 + Math.random() * 3800]], q: 3, g: [[0, gain * (0.4 + Math.random() * 0.6)], [0.006 + Math.random() * 0.012, 0]] });
    },
  };
  build(kit);
}

// Each agent writes in its own octave of one scale, so two at once agree.
const SCALE = [0, 2, 4, 7, 9, 12];
const note = (root, step) => root * 2 ** ((SCALE[step % SCALE.length] + 12 * Math.floor(step / SCALE.length)) / 12);

const SOUNDS = {
  key: () => click(2300 + Math.random() * 1500, { gain: 0.09, length: 0.014 }),
  enter: () => {
    click(1100, { gain: 0.3, length: 0.03 });
    tone(170, { to: 65, type: "sine", length: 0.08, gain: 0.3 });
  },
  tab: () => {
    click(3200, { gain: 0.12, length: 0.012 });
    tone(620, { to: 720, type: "sine", length: 0.05, gain: 0.07 });
  },
  write: (agent = 0, step = 0) => {
    tone(note(agent ? 293.66 : 440, step), { length: 0.24, gain: 0.11, cut: 2600 });
    click(4200, { gain: 0.04 });
  },
  // The history played as music: an agent's commits sing, the rest keep time.
  brick: (agent, storey) => {
    if (agent) tone(note(220, storey - 1), { length: 0.42, gain: 0.13, cut: 3200 });
    else tone(note(110, storey - 1), { length: 0.26, gain: 0.1, type: "square", cut: 900 });
  },
  working: () => [0, 2, 1, 3].forEach((step, i) => tone(note(440, step), { at: i * 0.07, length: 0.08, gain: 0.06 })),
  waiting: () => {
    tone(587.33, { length: 0.16, gain: 0.13, type: "square", cut: 1700 });
    tone(783.99, { at: 0.13, length: 0.34, gain: 0.13, type: "square", cut: 1700 });
  },
  done: () => [0, 2, 3, 5].forEach((step, i) => tone(note(523.25, step), { at: i * 0.075, length: 0.3, gain: 0.1 })),
  failed: () => {
    tone(233, { to: 220, length: 0.18, gain: 0.14, type: "square", cut: 1100 });
    tone(175, { to: 155, at: 0.15, length: 0.36, gain: 0.14, type: "square", cut: 900 });
  },
  commit: (floors = 6) => {
    for (let i = 0; i < floors; i++) {
      tone(note(220, i), { at: i * 0.07, length: 0.1, gain: 0.1, type: "square", cut: 1500 });
      click(700, { at: i * 0.07, gain: 0.14, length: 0.025 });
    }
    tone(110, { to: 52, at: floors * 0.07, type: "sine", length: 0.3, gain: 0.34 });
  },
  // The spells (`spell.js`), each played by `spell` at its own level. A click
  // on the page swings a cloak, a little different every time.
  cast: () => spell(0.88, ({ air }) => {
    const by = 0.94 + Math.random() * 0.12;
    air({ kind: "lowpass", f: [[0, 180 * by], [0.14, 900 * by], [0.42, 150]], q: 0.8, g: [[0, 0.02], [0.06, 0.2], [0.14, 0.7], [0.27, 0.2], [0.44, 0]], pan: [[0, -0.6], [0.4, 0.6]], room: 0.15 });
    air({ at: 0.08, f: [[0, 700 * by], [0.2, 420 * by]], q: 1.8, g: [[0, 0.02], [0.05, 0.25], [0.24, 0]], pan: [[0, -0.2], [0.2, 0.7]] });
  }),
  // A dragon's growl for as long as it flies, then a rough blast.
  fireball: (flight = 0.6) => spell(0.16, ({ voice, air, crackle }) => {
    voice({ type: "sawtooth", f: [[0, 62], [flight * 0.42, 104], [flight, 78]], fm: [27, [[0, 20], [flight, 46]]], g: [[0, 0.03], [flight / 2, 0.32], [flight, 0.28], [flight + 0.06, 0]], cut: [[0, 260], [flight * 0.6, 1500], [flight, 700]], rough: true });
    air({ f: [[0, 300], [flight * 0.66, 950], [flight, 600]], q: 1.2, g: [[0, 0.02], [flight * 0.6, 0.3], [flight + 0.04, 0]], rough: true });
    voice({ at: flight, f: [[0, 130], [0.6, 30]], g: [[0, 0.8], [0.7, 0]], rough: true });
    air({ at: flight, kind: "lowpass", f: [[0, 2600], [0.6, 110]], g: [[0, 0.6], [0.75, 0]], room: 0.4 });
    crackle(10, flight + 0.1, flight + 0.7, 0.2);
  }),
  // A whistle from a long way up, then a long rumble.
  meteor: (flight = 0.75) => spell(0.22, ({ voice, air }) => {
    voice({ f: [[0, 1700], [flight, 190]], g: [[0, 0.01], [flight * 0.8, 0.12], [flight, 0]], room: 0.4 });
    air({ f: [[0, 2600], [flight, 380]], q: 1.4, g: [[0, 0.01], [flight, 0.45], [flight + 0.03, 0]] });
    voice({ at: flight, f: [[0, 95], [0.3, 40], [1.4, 27]], fm: [11, [[0, 14], [1.3, 4]]], g: [[0, 1], [0.35, 0.5], [1.5, 0]] });
    air({ at: flight, kind: "lowpass", f: [[0, 1500], [0.25, 260], [1.4, 80]], q: 0.5, g: [[0, 0.9], [0.4, 0.35], [1.5, 0]], room: 0.5 });
  }),
  // A glassy swell while the darts fly, that shatters as they land: a note for
  // each.
  missile: (flight = 0.6) => spell(0.5, ({ voice, air }) => {
    [293.66, 440, 587.33, 880, 1318.5].forEach((f, i) => {
      voice({ f: [[0, f / 2], [flight, f]], g: [[0, 0.002], [flight, 0.12], [flight + 0.02, 0]], room: 0.5 });
      voice({ at: flight + i * 0.012, f: [[0, f * 2.01]], g: [[0, 0.13 - i * 0.015], [0.9 - i * 0.1, 0]], room: 0.9 });
    });
    voice({ at: flight, f: [[0, 150], [0.4, 46]], g: [[0, 0.6], [0.5, 0]] });
    air({ at: flight, kind: "highpass", f: [[0, 3500]], g: [[0, 0.4], [0.14, 0]], room: 0.8 });
  }),
  // The mist drawn in, then blown open to both sides.
  part: (draw = 0.6) => spell(0.5, ({ voice, air }) => {
    air({ f: [[0, 240], [draw * 0.7, 800], [draw, 1500]], q: 1, g: [[0, 0.01], [draw * 0.5, 0.14], [draw * 0.85, 0.5], [draw + 0.06, 0]], pan: [[0, 0.7], [draw, 0]], room: 0.15 });
    for (const side of [-1, 1]) {
      air({ at: draw - 0.03, f: [[0, 1300], [0.12, 800 + side * 90], [0.95, 220]], q: 0.6, g: [[0, 0.02], [0.05, 0.9], [0.2, 0.4], [0.5, 0.12], [0.8, 0.03], [1, 0]], pan: [[0, 0], [0.5, side]], room: 0.35 });
      air({ at: draw, kind: "highpass", f: [[0, 3000], [0.7, 6000]], g: [[0, 0.02], [0.05, 0.12], [0.4, 0.03], [0.8, 0]], pan: [[0, 0], [0.6, side]], room: 0.5 });
    }
    voice({ at: draw, f: [[0, 90], [0.3, 44]], g: [[0, 0.02], [0.03, 0.5], [0.4, 0]] });
  }),
  open: () => tone(330, { to: 660, length: 0.16, gain: 0.09, type: "sine" }),
  close: () => tone(520, { to: 260, length: 0.13, gain: 0.08, type: "sine" }),
  theme: (root = 0) => [0, 4, 7].forEach((step, i) => tone(261.63 * 2 ** ((step + root) / 12), { at: i * 0.03, length: 0.5, gain: 0.07 })),
};

let plays = 0;
export function play(name, ...options) {
  plays++;
  if (audio()) SOUNDS[name](...options);
}

// How many sounds have been asked for, heard or not: a click asks whether
// anything has answered it.
export const played = () => plays;

// The sea: filtered noise that swells as the water moves. `level` is 0 to 1.
let sea = null;
export function setSea(level) {
  if (!audio()) return;
  if (!sea) {
    const source = context.createBufferSource();
    source.buffer = hiss;
    source.loop = true;
    const filter = context.createBiquadFilter();
    filter.type = "lowpass";
    const gain = context.createGain();
    gain.gain.value = 0;
    source.connect(filter).connect(gain).connect(master);
    source.start();
    sea = { source, filter, gain };
  }
  sea.gain.gain.setTargetAtTime(level * 0.35, context.currentTime, 0.12);
  sea.filter.frequency.setTargetAtTime(220 + level * 900, context.currentTime, 0.12);
}
export function stopSea() {
  if (!sea) return;
  sea.gain.gain.setTargetAtTime(0, context.currentTime, 0.05);
  sea.source.stop(context.currentTime + 0.3);
  sea = null;
}

document.addEventListener("visibilitychange", () => {
  if (document.hidden) context?.suspend();
  else if (sea && !muted) context?.resume();
});

export const isMuted = () => muted;
export function setMuted(value) {
  muted = value;
  try {
    localStorage.setItem(KEY, value ? "1" : "0");
  } catch {}
  if (muted) {
    stopSea();
    context?.suspend();
  } else {
    play("tab");
  }
}
