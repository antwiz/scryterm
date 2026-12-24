// The studio's page. The picture is one clip for each piece, played in turn; the
// sound is recorded for the whole order (score.js) and is the clock.

import { PIECES } from "./pieces.js";
import { BAR } from "./times.js";
import { LEVELS, connect, mix, record } from "./score.js";

const $ = (id) => document.getElementById(id);
const make = (tag, props = {}, ...inside) => { const node = Object.assign(document.createElement(tag), props); node.append(...inside); return node; };
const long = (key) => PIECES[key].bars * BAR;
const clock = (t) => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, "0")}`;

let cuts = await (await fetch("cuts.json", { cache: "no-store" })).json();
let order = [], levels = { ...LEVELS };
let recorded = null, making = 0; // the order's sound, and which try at it is newest
let playing = null, at = 0;      // { source, set, began }, and where it is when stopped
const audio = new AudioContext({ sampleRate: 48000 });

const said = (words) => { $("said").textContent = words; };
const total = () => order.reduce((sum, key) => sum + long(key), 0);
const place = (t) => {
  let from = 0;
  for (const [i, key] of order.entries()) {
    if (t < from + long(key) || i === order.length - 1) return { i, key, t: Math.min(t - from, long(key) - 0.01) };
    from += long(key);
  }
};

// --- The picture -----------------------------------------------------------------

const clips = Object.fromEntries(Object.keys(PIECES).map((key) => {
  const clip = make("video", { src: `/pieces/${key}.mp4`, muted: true, playsInline: true, preload: "auto" });
  $("film").append(clip);
  return [key, clip];
}));
let shown = -1;
function show(t) {
  const now = place(t);
  if (!now) return;
  const clip = clips[now.key];
  if (shown !== now.i) {
    for (const other of Object.values(clips)) { other.classList.toggle("on", other === clip); if (other !== clip) other.pause(); }
    clip.currentTime = now.t;
    [...$("order").children].forEach((card, i) => card.classList.toggle("now", i === now.i));
    shown = now.i;
    // The next one is wound back before it is wanted.
    const next = clips[order[now.i + 1]];
    if (next && next !== clip) next.currentTime = 0;
  }
  if (playing) {
    if (clip.paused) clip.play().catch(() => {});
    if (Math.abs(clip.currentTime - now.t) > 0.12) clip.currentTime = now.t;
  } else {
    clip.pause();
    clip.currentTime = now.t;
  }
  $("where").value = t;
  $("time").textContent = `${clock(t)} of ${clock(total())}`;
}

// --- The sound -------------------------------------------------------------------

async function ready() {
  if (recorded) return recorded;
  const mine = ++making;
  said("Making the music for this order…");
  const sound = await record(order);
  if (mine !== making) return null;
  said("");
  return (recorded = sound);
}
function stop() {
  if (!playing) return;
  at = Math.min(audio.currentTime - playing.began, total());
  playing.source.onended = null;
  playing.source.stop();
  playing.out.disconnect();
  playing = null;
  $("play").textContent = "Play";
  show(at);
}
async function play(from = at) {
  stop();
  $("play").disabled = true;
  try {
    await audio.resume();
    const sound = await ready();
    if (!sound) return;
    if (from >= total() - 0.05) from = 0;
    playing = connect(audio, sound, levels);
    playing.out.connect(audio.destination);
    playing.source.start(0, from);
    playing.began = audio.currentTime - from;
    playing.source.onended = () => { stop(); at = 0; shown = -1; show(0); };
    $("play").textContent = "Pause";
    shown = -1;
    requestAnimationFrame(function tick() {
      if (!playing) return;
      show(audio.currentTime - playing.began);
      requestAnimationFrame(tick);
    });
  } catch (error) {
    said(`The music failed: ${error.message}`);
  } finally {
    $("play").disabled = false;
  }
}

// --- The order -------------------------------------------------------------------

function changed(next, going = !!playing) {
  stop();
  order = next;
  recorded = null;
  at = 0;
  shown = -1;
  $("where").max = total();
  draw();
  show(0);
  if (order.length) (going ? play(0) : ready()).catch?.((error) => said(`The music failed: ${error.message}`));
}
const moved = (from, to) => { const next = [...order]; const [key] = next.splice(from, 1); next.splice(to, 0, key); return next; };
const card = (key, ...row) => make("li", {},
  make("img", { src: `/pieces/${key}.jpg`, alt: "", draggable: false }),
  make("div", { className: "text" }, make("b", { textContent: PIECES[key].title }), make("small", { textContent: `${long(key)} seconds` })),
  make("div", { className: "row" }, ...row));
let dragged = null;
function draw() {
  $("order").replaceChildren(...order.map((key, i) => {
    const button = (label, title, onclick, disabled = false) => make("button", { textContent: label, title, ariaLabel: `${title}: ${PIECES[key].title}`, onclick, disabled });
    const from = order.slice(0, i).reduce((sum, other) => sum + long(other), 0);
    const li = card(key,
      button("▶", "Play from here", () => play(from)),
      button("←", "Move earlier", () => changed(moved(i, i - 1)), i === 0),
      button("→", "Move later", () => changed(moved(i, i + 1)), i === order.length - 1),
      button("×", "Take out", () => changed(order.filter((_, j) => j !== i)), order.length === 1));
    li.draggable = true;
    li.ondragstart = (event) => { dragged = i; event.dataTransfer.effectAllowed = "move"; event.dataTransfer.setData("text/plain", key); };
    li.ondragend = () => { dragged = null; for (const other of $("order").children) other.classList.remove("over"); };
    li.ondragover = (event) => { if (dragged !== null) { event.preventDefault(); li.classList.add("over"); } };
    li.ondragleave = () => li.classList.remove("over");
    li.ondrop = (event) => { event.preventDefault(); if (dragged !== null && dragged !== i) changed(moved(dragged, i > dragged ? i - 1 : i)); };
    return li;
  }));
}
$("shelf").replaceChildren(...Object.entries(PIECES).map(([key, { title, about }]) => {
  const li = card(key, make("button", { textContent: "Add", ariaLabel: `Add ${title}`, onclick: () => changed([...order, key]) }));
  li.title = about;
  li.querySelector("small").textContent = `${long(key)} seconds. ${about}`;
  return li;
}));

// --- Levels, cuts and saving -----------------------------------------------------

const NAMES = {
  synths: ["Synths and drums", "Made in code for the film"],
  choir: ["Choir", "32 singers, by Chimera"],
  effects: ["Effects", "The website's own sounds, and wind"],
  mouth: ["Mouth drums", "Chimera's beatbox, off to begin with"],
};
function drawLevels() {
  $("levels").replaceChildren(...Object.entries(NAMES).map(([key, [name, about]]) => {
    const value = make("output", { textContent: `${Math.round(levels[key] * 100)}%` });
    const input = make("input", { type: "range", min: 0, max: 2, step: 0.05, value: levels[key] });
    input.oninput = () => { levels[key] = Number(input.value); value.textContent = `${Math.round(levels[key] * 100)}%`; playing?.set[key](levels[key]); };
    return make("label", {}, make("span", {}, name, value), input, make("small", { textContent: about }));
  }));
}
function drawCuts(name) {
  $("cuts").replaceChildren(...Object.keys(cuts).map((key) => make("option", { value: key, textContent: key })));
  $("cuts").value = name;
}
function open(name) {
  levels = { ...LEVELS, ...cuts[name].levels };
  $("name").value = name === "full" || name === "short" ? "my-cut" : name;
  drawLevels();
  changed(cuts[name].order, false);
}
$("cuts").onchange = () => open($("cuts").value);
$("play").onclick = () => (playing ? stop() : play());
$("where").oninput = () => { const t = Number($("where").value), going = !!playing; stop(); at = t; shown = -1; show(t); if (going) play(t); };
$("save").onclick = async () => {
  const name = $("name").value.trim().toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
  if (!name) { said("Give the cut a name first."); return; }
  $("save").disabled = true;
  try {
    const sound = await ready();
    if (!sound) return;
    said("Saving…");
    const answer = await fetch("/save", { method: "POST", body: JSON.stringify({ name, order, levels, sound: await mix(sound, levels) }) });
    const { file, error } = await answer.json();
    if (error) throw new Error(error);
    cuts = { ...cuts, [name]: { order, levels: { ...levels } } };
    drawCuts(name);
    $("name").value = name;
    said(`Saved as ${file}`);
  } catch (error) {
    said(`It wasn't saved: ${error.message}`);
  } finally {
    $("save").disabled = false;
  }
};

const first = Object.keys(cuts)[0];
drawCuts(first);
open(first);
window.studio = { get order() { return order; }, get recorded() { return recorded; }, get playing() { return !!playing; }, get at() { return playing ? audio.currentTime - playing.began : at; } };
