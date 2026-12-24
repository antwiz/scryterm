// The film's music, for its pieces in whatever order: a synth piece in B minor
// and D major at 120 beats a minute. Each piece has a mood, a mood says who
// plays, and the bars before and after a piece decide its rise, its fill and
// its hit, so a new order still builds and lands.
//
// The synths are made here, from oscillators and noise. The voices are a choir
// of simulated singers: 32 of them sung by Chimera, a physical model of the
// voice (github.com/jamesondh/chimera-vocal-synth, MIT), one stem for each
// chord and way of singing in voices/. No recording is in either.

import { BAR } from "./times.js";

const SIXTEENTH = BAR / 16, RINGS = 6; // seconds the last chord may ring on
const BEFORE = 0.5; // each stem's note starts this far in, after its consonants
const hertz = (note) => 440 * 2 ** ((note - 69) / 12);

// Bass note, then the chord.
const CHORDS = { Bm: [35, 59, 62, 66, 73], G: [31, 55, 59, 62, 69], D: [38, 57, 62, 66, 69], A: [33, 57, 61, 64, 71] };
const LOOP = ["Bm", "G", "D", "A"];
const MOODS = {
  mist: { open: 0.22, chords: ["Bm", "G"], choir: "ooh", bells: true },
  reveal: { open: 0.45, chords: ["D", "A"], choir: "ooh", bells: true, name: "name-D" },
  rise: { open: 0.3, chords: ["G", "A"], choir: "ooh", arp: true, climbs: true },
  drive: { open: 0.7, drums: true, arp: true, choir: "ahh", soft: true },
  full: { open: 1, drums: true, arp: true, choir: "ahh", tune: true },
  breath: { open: 0.4, chords: ["G", "D"], choir: "ooh", arp: true, bells: true, hum: true },
  stabs: { open: 1, chords: ["A"], stabs: true },
  home: { open: 0.6, chords: ["D"], name: "try-scry", bells: true },
};
// The tune, by the chord under it: [sixteenth, note, sixteenths long]. The
// voices' tune stems sing the same.
const TUNE = {
  Bm: [[0, 78, 3], [3, 76, 3], [6, 74, 2], [8, 71, 4], [12, 74, 2], [14, 76, 2]],
  G: [[0, 74, 3], [3, 76, 3], [6, 78, 2], [8, 81, 6], [14, 78, 2]],
  D: [[0, 78, 3], [3, 81, 3], [6, 83, 2], [8, 81, 6], [14, 78, 2]],
  A: [[0, 76, 3], [3, 78, 3], [6, 76, 2], [8, 73, 4], [12, 76, 4]],
};

// What the choir sings home on, "Try Scry", moves as it goes: [seconds, chord,
// how loud the synths are under it]. "Try" is at 0.5 s, off the hit before it,
// and "Scry" at 1.5. Until both are out the choir is nearly alone, or nobody could
// make out the words.
const HOME = [[0, [38, 50, 57, 62, 66, 69, 74, 78], 0.4], [2, [38, 50, 55, 62, 67, 71, 74, 79], 0.6], [3, [38, 50, 57, 62, 66, 69, 74, 78], 0.9]];

const STEMS = [...["ooh", "ahh", "tune"].flatMap((way) => LOOP.map((chord) => `${way}-${chord}`)), "scry-Bm", "scry-D", "name-Bm", "name-D", "try-scry",
  ...["kick", "snare", "hat", "click", "rim"].map((name) => `mouth-${name}`)];
export async function loadVoices(context) {
  return Object.fromEntries(await Promise.all(STEMS.map(async (name) =>
    [name, await context.decodeAudioData(await (await fetch(new URL(`voices/${name}.opus`, import.meta.url))).arrayBuffer())])));
}

// `plan` is [{ mood, bars }] in order. This is every bar of it: its piece's mood,
// its chord, and what it needs to know of the bars on either side.
export function arrange(plan) {
  const bars = plan.flatMap(({ mood, bars: count }, piece) => Array.from({ length: count }, (_, i) => ({ mood, ...MOODS[mood], piece, first: i === 0, last: i === count - 1, i, count })));
  let loop = 0;
  bars.forEach((bar, n) => {
    if (bar.drums) {
      if (!bars[n - 1]?.drums) loop = 0;
      bar.since = loop;
      bar.chord = LOOP[loop++ % 4];
    } else bar.chord = bar.chords[Math.min(bar.i, bar.chords.length - 1)];
    if (bars[n + 1]?.mood === "home" && bar.mood !== "stabs") bar.chord = "A";
    const near = (other) => other && { drums: !!other.drums, stabs: !!other.stabs };
    bar.before = near(bars[n - 1]);
    bar.after = near(bars[n + 1]);
  });
  return bars;
}

// Plays `bars`, the ones of one piece, from `from` seconds into `context`.
// `synths`, `choir` and `mouth` are where each group plays into; `mouth` is a
// beat of Chimera's mouth drums.
export function perform(context, bars, from, voices, { synths, choir, mouth }) {

  const out = synths;
  const hiss = context.createBuffer(1, context.sampleRate * 2, context.sampleRate);
  hiss.getChannelData(0).forEach((_, i, data) => { data[i] = Math.random() * 2 - 1; });

  // A hall for the wide sounds, and an echo three sixteenths long.
  const hall = context.createConvolver(), room = context.createBuffer(2, context.sampleRate * 2.6, context.sampleRate);
  for (const side of [0, 1]) room.getChannelData(side).forEach((_, i, data) => { data[i] = (Math.random() * 2 - 1) * (1 - i / data.length) ** 3.4; });
  hall.buffer = room;
  const wet = context.createGain();
  wet.gain.value = 0.34;
  hall.connect(wet).connect(out);
  const echo = context.createDelay(1), again = context.createGain(), dull = context.createBiquadFilter();
  echo.delayTime.value = SIXTEENTH * 3;
  again.gain.value = 0.4;
  dull.type = "lowpass";
  dull.frequency.value = 3000;
  echo.connect(dull).connect(again).connect(echo);
  dull.connect(out);
  dull.connect(hall);

  // Everything with a pitch leans back from each kick, the choir less.
  const lean = context.createGain(), sung = context.createGain();
  lean.connect(out);
  lean.connect(hall);
  sung.connect(choir);
  lean.gain.setValueAtTime(1, 0);
  sung.gain.setValueAtTime(1, 0);

  const sing = (name, t, gain, to = sung) => {
    const source = context.createBufferSource(), loud = context.createGain(), start = t - BEFORE;
    source.buffer = voices[name];
    loud.gain.value = gain;
    source.connect(loud).connect(to);
    source.start(Math.max(0, start), Math.max(0, -start));
  };
  const strike = (name, t, gain) => {
    const source = context.createBufferSource(), loud = context.createGain();
    source.buffer = voices[`mouth-${name}`];
    loud.gain.value = gain;
    source.connect(loud).connect(mouth);
    source.start(Math.max(0, t - 0.25), Math.max(0, 0.25 - t));
  };

  const line = (param, points) => points.forEach(([t, v], i) => (i ? param.exponentialRampToValueAtTime(Math.max(v, 1e-4), t) : param.setValueAtTime(Math.max(v, 1e-4), t)));
  function voice(type, note, start, long, { gain, attack = 0.004, cut, to = lean, pan = 0, send = 0, bend = 0, wobble = 0, q = 0.7, fall = 0.55, fm = 0 }) {
    const source = context.createOscillator(), filter = context.createBiquadFilter(), loud = context.createGain(), side = context.createStereoPanner();
    source.type = type;
    source.frequency.setValueAtTime(hertz(note), start);
    source.detune.value = bend;
    if (wobble) {
      const slow = context.createOscillator(), depth = context.createGain();
      slow.frequency.value = 5.4;
      depth.gain.setValueAtTime(0, start);
      depth.gain.linearRampToValueAtTime(wobble, start + Math.min(0.35, long));
      slow.connect(depth).connect(source.detune);
      slow.start(start);
      slow.stop(start + long + 0.2);
    }
    if (fm) { // a bell: a second tone, out of tune with it, shakes the first
      const other = context.createOscillator(), depth = context.createGain();
      other.frequency.value = hertz(note) * 3.51;
      line(depth.gain, [[start, hertz(note) * fm], [start + long * 0.6, 1]]);
      other.connect(depth).connect(source.frequency);
      other.start(start);
      other.stop(start + long + 0.2);
    }
    filter.type = "lowpass";
    filter.Q.value = q;
    line(filter.frequency, cut.map(([t, v]) => [start + t, v]));
    line(loud.gain, [[start, 1e-4], [start + attack, gain], [start + Math.max(long, attack + 0.01), gain * fall], [start + long + 0.12, 1e-4]]);
    side.pan.value = pan;
    source.connect(filter).connect(loud).connect(side).connect(to);
    if (send) {
      const some = context.createGain();
      some.gain.value = send;
      side.connect(some).connect(echo);
    }
    source.start(start);
    source.stop(start + long + 0.16);
  }
  function air(start, long, { kind = "highpass", f, gain, q = 0.7, to = out, pan = 0, send = 0 }) {
    const source = context.createBufferSource(), filter = context.createBiquadFilter(), loud = context.createGain(), side = context.createStereoPanner();
    source.buffer = hiss;
    source.loop = true;
    filter.type = kind;
    filter.Q.value = q;
    line(filter.frequency, f.map(([t, v]) => [start + t, v]));
    line(loud.gain, gain.map(([t, v]) => [start + t, v]));
    side.pan.value = pan;
    source.connect(filter).connect(loud).connect(side).connect(to);
    if (send) {
      const some = context.createGain();
      some.gain.value = send;
      side.connect(some).connect(hall);
    }
    source.start(start, Math.random());
    source.stop(start + long);
  }
  const bell = (note, start, gain, pan = 0) => voice("sine", note, start, 1.5, { gain, fm: 1.4, fall: 0.02, cut: [[0, 9000]], pan, send: 0.45, to: out });
  function kick(start, gain = 0.52) {
    const source = context.createOscillator(), loud = context.createGain();
    line(source.frequency, [[start, 170], [start + 0.045, 76], [start + 0.26, 46]]);
    line(loud.gain, [[start, gain], [start + 0.08, gain * 0.7], [start + 0.28, 1e-4]]);
    source.connect(loud).connect(out);
    source.start(start);
    source.stop(start + 0.3);
    air(start, 0.02, { f: [[0, 3000]], gain: [[0, gain * 0.3], [0.012, 1e-4]] });
    for (const [node, low] of [[lean, 0.38], [sung, 0.72]]) {
      node.gain.setValueAtTime(low, start);
      node.gain.linearRampToValueAtTime(1, start + 0.28);
    }
  }
  const clap = (start, gain = 0.3) => {
    for (const late of [0, 0.011, 0.024]) air(start + late, 0.2, { kind: "bandpass", f: [[0, 1700]], q: 0.9, gain: [[0, gain], [late === 0.024 ? 0.16 : 0.012, 1e-4]], send: 0.35 });
  };
  // Noise climbing for `long` seconds, a drum roll under it getting quicker,
  // and nothing at all for the moment before it lands.
  function rise(start, long) {
    const last = long - 0.12;
    air(start, last, { kind: "bandpass", f: [[0, 260], [last, 7200]], q: 1.1, gain: [[0, 0.004], [last * 0.7, 0.08], [last - 0.01, 0.2], [last, 1e-4]], send: 0.3 });
    for (let t = 0; t < last;) {
      const on = t / long;
      air(start + t, 0.09, { kind: "bandpass", f: [[0, 900 + on * 1500]], q: 0.8, gain: [[0, 0.03 + on * on * 0.2], [0.07, 1e-4]], send: 0.2 });
      t += on < 0.5 ? SIXTEENTH * 2 : on < 0.8 ? SIXTEENTH : SIXTEENTH / 2;
    }
    for (const bend of [-9, 9]) {
      const source = context.createOscillator(), loud = context.createGain(), filter = context.createBiquadFilter();
      source.type = "sawtooth";
      source.detune.value = bend;
      line(source.frequency, [[start, hertz(45)], [start + last, hertz(69)]]);
      filter.type = "lowpass";
      line(filter.frequency, [[start, 300], [start + last, 5200]]);
      line(loud.gain, [[start, 1e-4], [start + last * 0.9, 0.05], [start + last, 1e-4]]);
      source.connect(filter).connect(loud).connect(out);
      source.start(start);
      source.stop(start + last);
    }
  }
  function land(start, gain = 1, hiss = true) {
    const source = context.createOscillator(), loud = context.createGain();
    line(source.frequency, [[start, 98], [start + 0.5, 40], [start + 1.6, 30]]);
    line(loud.gain, [[start, 0.5 * gain], [start + 0.5, 0.2 * gain], [start + 1.6, 1e-4]]);
    source.connect(loud).connect(out);
    source.start(start);
    source.stop(start + 1.7);
    if (!hiss) return;
    air(start, 2.6, { f: [[0, 2400], [2.4, 5200]], gain: [[0, 0.2 * gain], [0.3, 0.09 * gain], [2.5, 1e-4]], send: 0.6 });
    air(start, 0.5, { kind: "lowpass", f: [[0, 1800], [0.4, 90]], gain: [[0, 0.4 * gain], [0.45, 1e-4]], send: 0.5 });
  }

  bars.forEach((bar, n) => {
    const start = from + n * BAR, [low, ...notes] = CHORDS[bar.chord], { before, after } = bar;
    const open = Math.min(1, bar.open + (bar.climbs || bar.mood === "mist" ? (bar.i / bar.count) * 0.4 : 0));
    const ends = bar.mood === "home";
    const quiet = !bar.drums && !bar.stabs;

    // The hit a piece comes in on, and what leads up to the next.
    if (bar.first && before) {
      if (bar.drums) land(start, before.drums ? 0.35 : 1);
      else if (ends) land(start, 0.75, false);
      else if (bar.name) land(start, 0.75);
      else if (before.drums) land(start, 0.4);
    }
    if (bar.climbs && bar.first) rise(start, bar.count * BAR);
    else if (quiet && !bar.climbs && bar.last && (after?.drums || after?.stabs)) rise(start + BAR / 2, BAR / 2);
    if (bar.drums && after && !after.drums) for (const s of [12, 13, 14, 15]) clap(start + s * SIXTEENTH, 0.13 + (s - 12) * 0.05);

    // The choir.
    if (bar.name && bar.first) sing(bar.name, start, 0.8);
    else if (bar.choir && !(bar.name && bar.i < 1)) {
      const swell = bar.climbs ? 0.34 + 0.3 * bar.i / Math.max(1, bar.count - 1) : bar.mood === "mist" ? 0.24 + 0.2 * bar.i / bar.count : bar.name ? 0.3 : bar.choir === "ooh" ? 0.4 : bar.soft ? 0.38 : 0.46;
      sing(`${bar.climbs && bar.last ? "ahh" : bar.choir}-${bar.chord}`, start, swell);
    }
    if (bar.drums && bar.first && before && !before.drums) sing("scry-Bm", start, 0.62);
    if (bar.tune) sing(`tune-${bar.chord}`, start, 0.6);
    if (bar.hum) sing(`tune-${bar.chord}`, start, 0.2);

    if (!ends && !bar.stabs) for (const [i, note] of notes.entries()) for (const bend of [-11, 3, 12]) {
      voice("sawtooth", note, start, BAR - 0.1, { gain: quiet ? 0.014 : 0.03, attack: quiet ? 0.6 : 0.03, bend, pan: (i - 1.5) * 0.36 + bend * 0.02,
        cut: [[0, 350 + open * 900], [BAR * 0.6, 500 + open * 2600], [BAR, 420 + open * 1500]] });
    }
    if (quiet && !ends) voice("sine", low + 12, start, BAR, { gain: 0.075, attack: 0.5, cut: [[0, 400]], to: out });
    if (bar.drums) for (let s = 0; s < 16; s += 2) {
      const note = low + (s === 6 || s === 14 ? 12 : 0), t = start + s * SIXTEENTH;
      voice("sawtooth", note + 12, t, 0.17, { gain: 0.12, cut: [[0, 1900 * open + 260], [0.16, 300]], q: 3 });
      voice("sine", note + (note < 34 ? 12 : 0), t, 0.19, { gain: 0.17, cut: [[0, 900]] });
    }
    if (bar.arp) for (let s = 0; s < 16; s++) {
      const climb = [0, 1, 2, 3, 2, 1, 2, 3, 0, 1, 3, 2, 1, 3, 2, 1][s];
      const note = notes[climb % notes.length] + (s % 8 > 4 ? 24 : 12);
      voice("square", note, start + s * SIXTEENTH, 0.07, { gain: (s % 4 ? 0.034 : 0.048) * (quiet ? 0.7 : 1), cut: [[0, 700 + open * 4800], [0.1, 500]], pan: s % 2 ? 0.45 : -0.45, send: 0.3 });
    }
    // Glass: a few bells, never on the same beat twice running.
    if (bar.bells) for (const [i, s] of (n % 2 ? [3, 6, 11, 14] : [2, 7, 10, 13]).entries()) if (!ends || n) bell((ends ? HOME.findLast(([at]) => at <= n * BAR + s * SIXTEENTH)[1].slice(2, 6) : notes)[(i + n) % 4] + 24, start + s * SIXTEENTH, 0.035, i % 2 ? 0.5 : -0.5);
    if (bar.tune) for (const [s, note, long] of TUNE[bar.chord]) {
      const t = start + s * SIXTEENTH, by = long * SIXTEENTH - 0.03;
      voice("square", note, t, by, { gain: 0.042, attack: 0.012, cut: [[0, 4200], [by, 2400]], wobble: 14, send: 0.32, to: out });
      voice("sawtooth", note, t, by, { gain: 0.03, attack: 0.012, bend: 8, cut: [[0, 5200], [by, 2600]], wobble: 14, pan: 0.2, send: 0.2, to: out });
    }
    if (bar.drums) for (let beat = 0; beat < 4; beat++) {
      const t = start + beat * 4 * SIXTEENTH;
      kick(t);
      if (beat % 2 && (bar.since > 1 || bar.tune)) clap(t);
      if (bar.since > 0 || bar.tune) for (let s = 0; s < 4; s++) air(t + s * SIXTEENTH, 0.12, { f: [[0, 8200]], gain: [[0, s === 2 ? 0.1 : 0.035], [s === 2 ? 0.09 : 0.03, 1e-4]], pan: s % 2 ? 0.3 : -0.15 });
      strike(beat % 2 ? "snare" : "kick", t, 0.8);
      strike("hat", t + 2 * SIXTEENTH, 0.5);
      if (beat === 3) strike("click", t + 3 * SIXTEENTH, 0.6);
    }
    // Everyone at once, then nothing, on each beat.
    if (bar.stabs) for (let beat = 0; beat < 4; beat++) {
      const t = start + beat * 4 * SIXTEENTH, chord = beat < 3 ? CHORDS.Bm : CHORDS.A;
      kick(t, 0.6);
      clap(t, 0.2);
      strike("rim", t, 0.9);
      for (const note of chord.slice(1)) for (const bend of [-10, 10]) voice("sawtooth", note + 12, t, 0.2, { gain: 0.04, bend, cut: [[0, 6000], [0.2, 900]], send: 0.3, to: out });
      voice("sawtooth", chord[0] + 12, t, 0.24, { gain: 0.18, cut: [[0, 2400], [0.2, 200]], to: out });
      for (let s = 1; s < 4; s++) air(t + s * SIXTEENTH, 0.06, { f: [[0, 8200]], gain: [[0, 0.03 + beat * 0.02], [0.04, 1e-4]] });
      if (beat % 2 === 0) sing("scry-Bm", t, 0.6);
    }
    // Home, and left to ring.
    if (ends && bar.first) {
      kick(start, 0.6);
      const until = Math.min(RINGS, bar.count * BAR) - 0.6;
      for (const [k, [at, chord, loud]] of HOME.entries()) {
        const long = (HOME[k + 1]?.[0] ?? until) - at;
        for (const [i, note] of chord.entries()) for (const bend of [-8, 8]) {
          voice(i < 2 ? "triangle" : "sawtooth", note, start + at, long, { gain: (i < 2 ? 0.1 : 0.026) * loud, attack: k ? 0.12 : 0.4, bend, pan: (i - 4) * 0.12,
            cut: k ? [[0, 700], [0.4, 1500], [long, 600]] : [[0, 600], [1.9, 700]], to: out, fall: k === 1 ? 0.6 : k ? 0.12 : 0.3 });
        }
      }
      for (const [i, note] of [74, 78, 81, 86].entries()) voice("square", note, start + HOME[2][0] + i * SIXTEENTH, 0.12, { gain: 0.05, cut: [[0, 4000]], send: 0.5, to: out });
    }
  });
}
