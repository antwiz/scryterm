// The sound of the film's pieces in an order: their music and choir (music.js),
// and the website's own sounds (sound.js) at each piece's cues, over a low wind
// that is the mist.
//
// sound.js plays each sound at its context's `currentTime`, so the context it
// is given here is an offline one whose time is set to each cue's.

import { arrange, perform, loadVoices } from "./music.js";
import { BAR } from "./times.js";
import { PIECES } from "./pieces.js";

const RATE = 48000;
// The parts it is recorded in, and how loud each is against the rest. `mouth`, a
// beat of mouth drums, is left out unless it is asked for.
const PARTS = { synths: 0.8, choir: 0.95, effects: 1.15, mouth: 0.6 };
export const LEVELS = { synths: 1, choir: 1, effects: 1, mouth: 0 };
let times = 0;

// A piece is recorded by itself, from LEAD before it, for the consonants a choir
// sings before the beat, to TAIL after, while its echoes die. What it sounds
// like depends on the pieces either side, so it is kept under both.
const LEAD = 0.5, TAIL = 3.5, HUSH = 0.45;
const kept = new Map();
let voices = null;
async function recordPiece(key, bars) {
  const names = Object.keys(PARTS), seconds = LEAD + PIECES[key].bars * BAR + TAIL;
  voices ??= loadVoices(new OfflineAudioContext(2, 1, RATE));
  const sung = await voices;
  // A fresh copy each time, or it would go on playing into the last context.
  const { play, setSea } = await import(`/site/sound.js?take=${times++}`);
  const context = new OfflineAudioContext(names.length * 2, seconds * RATE, RATE);
  const all = context.createChannelMerger(names.length * 2);
  context.destination.channelInterpretation = "discrete";
  all.connect(context.destination);
  const part = Object.fromEntries(names.map((name, i) => {
    const into = context.createGain(), sides = context.createChannelSplitter(2);
    into.channelCount = 2;
    into.channelCountMode = "explicit";
    into.connect(sides);
    for (const side of [0, 1]) sides.connect(all, side, i * 2 + side);
    return [name, into];
  }));

  // What sound.js sees of the browser, put back when it is done.
  let clock = 0;
  const real = { random: Math.random, AudioContext: window.AudioContext };
  Object.defineProperty(context, "currentTime", { get: () => clock, configurable: true });
  Object.defineProperty(context, "state", { get: () => "running", configurable: true });
  Object.defineProperty(context, "destination", { get: () => part.effects, configurable: true });
  Object.defineProperty(document, "hidden", { get: () => false, configurable: true });
  window.AudioContext = function () { return context; };
  // It rests its context in a hidden tab; a recording has nothing to rest.
  context.suspend = context.resume = async () => {};
  // The same take of every sound each time the film is made.
  let seed = 7;
  Math.random = () => {
    seed = (Math.imul(seed ^ (seed >>> 15), 2246822519) + 0x9e3779b9) >>> 0;
    return seed / 2 ** 32;
  };
  try {
    dispatchEvent(new Event("pointerdown"));
    const sea = (t, level) => { clock = LEAD + t; setSea(level); };
    PIECES[key].cues({ cue: (t, ...sound) => { clock = LEAD + t; play(...sound); }, sea });
    sea(PIECES[key].bars * BAR - 0.05, 0);
    perform(context, bars, LEAD, sung, part);
  } finally {
    Math.random = real.random;
    window.AudioContext = real.AudioContext;
    delete document.hidden;
  }
  return context.startRendering();
}

// A cut's sound with every part of it apart, two channels each in PARTS' order,
// for connect() to join.
export async function record(order) {
  const bars = arrange(order.map((key) => PIECES[key]));
  const starts = [];
  let length = 0;
  for (const key of order) { starts.push(length); length += PIECES[key].bars * BAR; }
  const takes = await Promise.all(order.map((key, i) => {
    const own = bars.filter((bar) => bar.piece === i).map((bar) => ({ ...bar, piece: 0 })), name = key + JSON.stringify(own);
    if (!kept.has(name)) kept.set(name, recordPiece(key, own));
    return kept.get(name);
  }));
  const whole = new AudioBuffer({ numberOfChannels: takes[0].numberOfChannels, length: length * RATE, sampleRate: RATE });
  for (let c = 0; c < whole.numberOfChannels; c++) {
    const into = whole.getChannelData(c);
    takes.forEach((take, i) => {
      const data = take.getChannelData(c), at = Math.round((starts[i] - LEAD) * RATE);
      // The choir sings the name at home: what came before is quiet by then.
      const over = (LEAD + PIECES[order[i]].bars * BAR) * RATE, hush = PIECES[order[i + 1]]?.mood === "home" ? HUSH * RATE : Infinity;
      for (let k = Math.max(0, -at); k < data.length && at + k < into.length; k++) into[at + k] += data[k] * Math.min(1, Math.max(0, 1 - (k - over) / hush)) ** 2;
    });
  }
  return whole;
}

// The parts joined at `levels`, playing in `context`: what mix() renders and the
// studio listens to. Everything goes through one soft hand on the level.
export function connect(context, recorded, levels = {}) {
  const source = context.createBufferSource(), sides = context.createChannelSplitter(recorded.numberOfChannels);
  source.buffer = recorded;
  sides.channelInterpretation = "discrete";
  source.connect(sides);
  const hand = context.createDynamicsCompressor();
  hand.threshold.value = -13;
  hand.ratio.value = 2.2;
  hand.attack.value = 0.008;
  hand.release.value = 0.18;
  const set = {};
  Object.entries(PARTS).forEach(([name, own], i) => {
    const pair = context.createChannelMerger(2), gain = context.createGain();
    for (const side of [0, 1]) sides.connect(pair, i * 2 + side, side);
    pair.connect(gain).connect(hand);
    set[name] = (level) => { gain.gain.value = own * level; };
    set[name](levels[name] ?? LEVELS[name]);
  });
  return { source, out: hand, set };
}
export async function mix(recorded, levels) {
  const context = new OfflineAudioContext(2, recorded.length, RATE);
  const { source, out } = connect(context, recorded, levels);
  out.connect(context.destination);
  source.start();
  return wav(await context.startRendering());
}

// 16-bit PCM, as base64, brought to an even loudness. What goes past the top is
// rounded off rather than cut.
const LOUD = 0.17; // the average level the louder half is brought to
function wav(sound) {
  const channels = [0, 1].map((c) => sound.getChannelData(c));
  const spans = [];
  for (let at = 0; at + RATE / 4 < sound.length; at += RATE / 4) {
    let power = 0;
    for (const data of channels) for (let i = at; i < at + RATE / 4; i++) power += data[i] ** 2;
    spans.push(power / (RATE / 2));
  }
  spans.sort((a, b) => b - a);
  const half = spans.slice(0, spans.length / 2);
  const level = LOUD / Math.sqrt(half.reduce((sum, power) => sum + power, 0) / half.length);
  const round = (v) => (Math.abs(v) < 0.6 ? v : Math.sign(v) * (0.6 + 0.32 * Math.tanh((Math.abs(v) - 0.6) / 0.32)));
  const bytes = new ArrayBuffer(44 + sound.length * 4), view = new DataView(bytes);
  const word = (at, text) => [...text].forEach((c, i) => view.setUint8(at + i, c.charCodeAt(0)));
  word(0, "RIFF"); view.setUint32(4, 36 + sound.length * 4, true); word(8, "WAVEfmt ");
  view.setUint32(16, 16, true); view.setUint16(20, 1, true); view.setUint16(22, 2, true);
  view.setUint32(24, RATE, true); view.setUint32(28, RATE * 4, true); view.setUint16(32, 4, true); view.setUint16(34, 16, true);
  word(36, "data"); view.setUint32(40, sound.length * 4, true);
  for (let i = 0, at = 44; i < sound.length; i++) for (const data of channels) {
    view.setInt16(at, round(data[i] * level) * 32767, true);
    at += 2;
  }
  const all = new Uint8Array(bytes);
  let text = "";
  for (let i = 0; i < all.length; i += 32768) text += String.fromCharCode(...all.subarray(i, i + 32768));
  return btoa(text);
}
