// What the page does beyond being read: the demo, the feature toys, the
// themes, the sounds, the mist, the spells, the video. The page is complete without it.

import { startDemo } from "./demo.js";
import { startFeatures } from "./features.js";
import { startField } from "./field.js";
import { startOrb } from "./orb.js";
import { startBlood } from "./blood.js";
import { px } from "./px.js";
import { isMuted, play, setMuted } from "./sound.js";
import { startSpells } from "./spell.js";

window.started = true;
const root = document.documentElement;
const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

for (const slot of document.querySelectorAll(".mark[data-px]")) {
  slot.replaceChildren(px(slot.dataset.px, Number(slot.dataset.scale ?? 2)));
}

const field = startField(document.getElementById("field"), { still: reduce });
startSpells({ still: reduce, onHit: (x, y) => field?.ring(x, y) });

// --- Sound ---------------------------------------------------------------------

const sound = document.querySelector(".sound");
function drawSound() {
  sound.replaceChildren(px(isMuted() ? "muted" : "sound", 2));
  sound.setAttribute("aria-label", isMuted() ? "Turn sounds on" : "Turn sounds off");
  sound.title = sound.getAttribute("aria-label");
}
sound.hidden = false;
sound.addEventListener("click", () => {
  setMuted(!isMuted());
  drawSound();
});
drawSound();

// --- Themes ----------------------------------------------------------------------
// The colours of themes that ship with the app, by day and by night.

const THEMES = ["scry", "cozy", "cyberpunk", "fantasy"];
const look = { theme: "scry", page: "night" };
const themeButtons = document.querySelector(".themes");
let demo = null;

function wear(change) {
  Object.assign(look, change);
  root.style.removeProperty("--accent"); // A theme brings its own.
  root.dataset.theme = look.theme;
  root.dataset.page = look.page;
  document.querySelector(".brand img").src = look.page === "day" ? "icon-day.png" : "icon.png";
  for (const button of themeButtons.children) {
    button.setAttribute("aria-pressed", String([look.theme, look.page].includes(button.dataset.value)));
  }
  play("theme", THEMES.indexOf(look.theme) * 2 + (look.page === "day" ? 5 : 0));
  demo?.recolour();
}
for (const [value, key] of [...THEMES.map((name) => [name, "theme"]), ["day", "page"], ["night", "page"]]) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = `chip ${key}`;
  button.textContent = value;
  button.dataset.value = value;
  button.setAttribute("aria-pressed", String([look.theme, look.page].includes(value)));
  button.addEventListener("click", () => wear({ [key]: value }));
  themeButtons.append(button);
}

// --- The demo ----------------------------------------------------------------------

const ball = document.querySelector(".ball");
demo = startDemo(document.getElementById("try"), {
  themes: THEMES,
  vision: [...document.querySelectorAll("#vision > p")].map((words) => words.cloneNode(true)),
  releases: document.querySelector("#download .button").href,
  onTheme: wear,
  onMood: (mood) => (ball.dataset.mood = mood),
});
document.querySelector(".under").hidden = false;

// Vision opens the file in the demo, from the link or an address ending in it.
function openVision(behavior) {
  document.getElementById("try").scrollIntoView({ behavior });
  demo.openVision();
}
for (const link of document.querySelectorAll('a[href="#vision"]')) {
  link.addEventListener("click", (event) => {
    if (event.metaKey || event.ctrlKey || event.shiftKey) return;
    event.preventDefault();
    openVision(reduce ? "auto" : "smooth");
  });
}
if (location.hash === "#vision") openVision("auto");
addEventListener("hashchange", () => location.hash === "#vision" && openVision("auto"));

// The icon is the way to the demo: its mist blows open, the page goes down to
// the terminal, and the next key is the terminal's.
const orb = startOrb(ball, { still: reduce });
startBlood(document.querySelector(".blood"), { still: reduce });
ball.addEventListener("click", (event) => {
  if (event.metaKey || event.ctrlKey || event.shiftKey) return;
  event.preventDefault();
  play("part", 0.12);
  orb?.open();
  setTimeout(() => {
    document.getElementById("try").scrollIntoView({ behavior: reduce ? "auto" : "smooth" });
    const next = document.querySelector("#try .yes");
    if (next.checkVisibility?.() ?? next.offsetParent) next.focus({ preventScroll: true });
    else ball.blur();
  }, reduce ? 0 : 260);
});

// --- The features ----------------------------------------------------------------------

startFeatures({ onSymbols: () => demo.redraw(), recolour: () => demo.recolour() });

// --- Intro video -----------------------------------------------------------------------
// Muted and looping while at least half of it is on screen, and paused
// otherwise, so it costs nothing scrolled past. One the reader paused stays
// paused. Under reduced motion it waits for its play button.

const intro = document.querySelector("video.intro");
if (!reduce) {
  intro.loop = true;
  let ours = false;
  let held = false;
  intro.addEventListener("pause", () => {
    if (!ours && !intro.ended) held = true;
    ours = false;
  });
  intro.addEventListener("play", () => (held = false));
  new IntersectionObserver(
    ([entry]) => {
      if (entry.isIntersecting && !held) {
        intro.play().catch(() => {});
      } else if (!entry.isIntersecting && !intro.paused) {
        ours = true;
        intro.pause();
      }
    },
    { threshold: 0.5 },
  ).observe(intro);
}

// --- Copy ---------------------------------------------------------------------------

for (const button of document.querySelectorAll(".copy-button")) {
  if (!navigator.clipboard) continue;
  button.hidden = false;
  button.addEventListener("click", async () => {
    const text = button.parentElement.querySelector("code").innerText.replace(/^\$ /gm, "");
    try {
      await navigator.clipboard.writeText(text);
      button.textContent = "Copied";
      play("tab");
    } catch {
      button.textContent = "Select and copy";
    }
    setTimeout(() => (button.textContent = "Copy"), 1600);
  });
}
