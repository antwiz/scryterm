// The feature list's toys: a small working piece of Scry for each. They do
// what the app does, on made-up files, and nothing leaves the page. Each is
// built into its `.toy`, which is empty, and so not shown, without this.

import { draw as marks, px, SETS, STATES, symbols } from "./px.js";
import { play } from "./sound.js";
import { fileTree, lightTile, panelHead, storeys, tower } from "./tree.js";

const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const coarse = matchMedia("(hover: none) and (pointer: coarse)").matches;
const [Click, click] = coarse ? ["Tap", "tap"] : ["Click", "click"];
const el = (tag, cls, ...children) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children);
  return node;
};
const button = (cls, does, ...children) => {
  const node = el("button", cls, ...children);
  node.type = "button";
  node.addEventListener("click", does);
  return node;
};
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, still ? Math.min(ms, 150) : ms));
const line = (...parts) =>
  el("div", "line new", ...parts.map((part) => (Array.isArray(part) ? el("span", part[0], part[1]) : part)));

// --- Files light up --------------------------------------------------------------------

function files(toy) {
  const AGENTS = ["claude", "codex"];
  const PATHS = ["README.md", "docs/rate-limits.md", "src/auth.ts", "src/limiter.ts", "src/server.ts", "tests/limiter.test.ts"];
  let agent = 0;
  let steps = 0;
  let running = false;
  let changed = new Map(); // path -> { lines, by: Set }
  const SIZE = 90; // Lines in each file, for how much of it a change covers.

  const tree = fileTree({ name: (i) => AGENTS[i], onFade: () => draw(), rests: true });
  const map = el("div", "map");
  const count = el("div");
  const note = el("p", "said");
  note.setAttribute("role", "status");
  const pick = el("div", "", ...AGENTS.map((name, i) =>
    button("chip", () => { agent = i; play("tab"); draw(); }, el("i", `agent agent-${i}`), ` ${name}`)));
  const together = button("chip act", both, "Let them both work");
  const commit = button("chip act", () => { changed = new Map(); tree.clear(); play("commit", 3); draw(); }, "Commit");

  function write(path, who) {
    const file = changed.get(path) ?? { lines: 0, by: new Set() };
    const clash = file.by.size === 1 && !file.by.has(who);
    file.lines += 6 + Math.floor(Math.random() * 30);
    file.by.add(who);
    changed.set(path, file);
    if (clash) play("waiting");
    else play("write", who, steps++ % 8);
    tree.wrote(path, who, Math.min(1, file.lines / SIZE));
    draw();
  }
  async function both() {
    if (running) return;
    running = true;
    const order = [[0, 3], [1, 1], [0, 4], [1, 5], [0, 3], [1, 0], [1, 4]];
    draw();
    for (const [who, i] of order) {
      write(PATHS[i], who);
      await wait(620);
    }
    running = false;
    draw();
  }

  function draw() {
    [...pick.children].forEach((chip, i) => chip.setAttribute("aria-pressed", String(i === agent)));
    together.disabled = running;
    commit.disabled = running || !changed.size;
    const rows = [];
    let folder = "";
    for (const path of PATHS) {
      const parent = path.includes("/") ? path.split("/")[0] : "";
      if (parent && parent !== folder) rows.push({ folder: parent, held: [...changed.keys()].filter((other) => other.startsWith(`${parent}/`)).length });
      folder = parent;
      const file = changed.get(path);
      rows.push({ path, change: file && { kind: "edit", lines: file.lines, by: [...file.by].sort() }, does: () => write(path, agent) });
    }
    tree.draw(rows);

    const total = [...changed.values()].reduce((sum, file) => sum + file.lines, 0);
    count.replaceChildren(panelHead("ferry", changed.size, total, tree.latest()));
    const left = el("div", "cells");
    const right = el("div", "cells");
    let [a, b] = [0, 0];
    for (const [path, file] of [...changed].sort((x, y) => y[1].lines - x[1].lines)) {
      const tile = lightTile(el("div", "cell", el("b", "", path.split("/").pop()), el("span", "", `+${file.lines}`)), tree.age(path));
      tile.style.flexGrow = file.lines;
      if (a <= b) { left.append(tile); a += file.lines; } else { right.append(tile); b += file.lines; }
    }
    left.style.flexGrow = Math.max(a, 1);
    right.style.flexGrow = Math.max(b, 1);
    map.replaceChildren(...(a ? [left] : [el("p", "none", "Changes are mapped here by size.")]), ...(b ? [right] : []));

    const shared = [...changed].filter(([, file]) => file.by.size > 1).map(([path]) => path.split("/").pop());
    note.replaceChildren(...(shared.length ? [px("waiting"), ` Both agents changed ${shared.join(" and ")}. Amber until you commit.`] : [`${Click} a file to have the agent write to it.`]));
  }
  toy.append(
    el("div", "toy-bar", pick, el("div", "acts", together, commit)),
    el("div", "scry watch", el("div", "tree", count, tree.node), map),
    note,
  );
  draw();
}

// --- Two agents, one project -------------------------------------------------------------
// The same two jobs, in one folder and then with a worktree for one of them.
// As in the app: a file two agents changed is amber on both their bars until
// it is committed, the Worktrees section is there only when there is more than
// one, and it is the agent that runs git. Scry shows worktrees and makes none.

function together(toy) {
  const NAMES = ["claude", "codex"];
  const PATHS = ["src/limiter.ts", "src/logger.ts", "src/server.ts"];
  let run = 0;
  let mode = "same";
  let next = null; // What the button does, or nothing while the agents work.
  let trees; // checkout -> path -> { lines, by }
  let where; // The checkout each agent is in.
  let shown; // The checkout the panel shows.

  const modes = el("div", "", ...[["same", "Same folder"], ["tree", "With a worktree"]].map(([value, words]) => {
    const chip = button("chip", () => begin(value), words);
    chip.dataset.mode = value;
    return chip;
  }));
  const act = button("chip act step", () => next?.does());
  const note = el("p", "said");
  note.setAttribute("role", "status");
  const panel = el("div", "tree");
  const files = fileTree({ name: (i) => NAMES[i], onFade: () => draw() });
  const panes = NAMES.map((name, i) => {
    const bar = el("div", "crumbs");
    const screen = el("div", "screen");
    screen.tabIndex = 0;
    screen.setAttribute("aria-label", name);
    return { bar, screen, node: el("div", `pane agent-${i}`, bar, screen) };
  });

  const contested = (tree) => [...(trees[tree] ?? [])].filter(([, file]) => file.by.size > 1).map(([path]) => path);
  const base = (path) => path.split("/").pop();
  function say(who, ...parts) {
    const { screen } = panes[who];
    screen.append(line(...parts));
    screen.scrollTop = screen.scrollHeight;
  }
  const did = (who, ...parts) => say(who, [`dot agent-${who}`, "●"], " ", ...parts);

  function draw() {
    // Drawing again replaces the marks and rows, so the keyboard's place is kept.
    const held = [...toy.querySelectorAll("button")].indexOf(document.activeElement);
    paint();
    if (held >= 0 && !toy.contains(document.activeElement)) toy.querySelectorAll("button")[held]?.focus({ preventScroll: true });
  }
  function paint() {
    for (const chip of modes.children) chip.setAttribute("aria-pressed", String(chip.dataset.mode === mode));
    act.disabled = !next;
    act.textContent = next?.words ?? "Working…";
    panes.forEach(({ bar }, i) => {
      const tree = where[i];
      const other = 1 - i;
      const clash = contested(tree);
      const right = [];
      if (clash.length) {
        const mark = button("clash", () => { shown = tree; play("tab"); draw(); },
          px("waiting"), ` ${clash.length} `, el("i", `agent agent-${other}`));
        mark.setAttribute("aria-label", `${NAMES[other]} also changed ${base(clash[0])}`);
        mark.title = mark.getAttribute("aria-label");
        right.push(mark);
      } else if (where[other] === tree) {
        const square = el("i", `agent agent-${other}`);
        square.title = `${NAMES[other]} is in this folder too`;
        right.push(square);
      }
      right.push(tree === "ferry" ? el("span", "branch", "main") : el("span", "worktree", px("sheets", 2), ` ${tree}`));
      bar.replaceChildren(el("i", `agent agent-${i}`), el("b", "", NAMES[i]), el("span", "", `~ › ${tree}`), el("div", "right", ...right));
    });

    const names = Object.keys(trees);
    const list = names.length < 2 ? [] : [el("h4", "", el("i", "fold"), "Worktrees"), ...names.map((name) => {
      const row = button(`file${name === shown ? " current" : ""}`, () => { shown = name; play("tab"); draw(); },
        px(name === "ferry" ? "hollow" : "sheets", 2), el("span", "", name), ...(name === "ferry" ? [el("span", "dim", "main")] : []),
        el("div", "right", ...where.flatMap((tree, i) => (tree === name ? [el("i", `agent agent-${i}`)] : []))));
      row.setAttribute("aria-pressed", String(name === shown));
      return row;
    })];
    const rows = PATHS.filter((path) => path !== "src/logger.ts" || trees[shown].has(path) || trees[shown].merged)
      .filter((path) => path !== "src/limiter.ts" || trees[shown].has(path) || trees[shown].merged)
      .map((path) => {
        const file = trees[shown].get(path);
        return { path, key: `${shown}/${path}`, change: file && { kind: path === "src/server.ts" ? "edit" : "new", lines: file.lines, by: [...file.by].sort() } };
      });
    panel.replaceChildren(...list, el("h4", "", el("i", "fold"), "Files"), files.node);
    files.draw([{ folder: "src", held: trees[shown].size }, ...rows]);
  }

  // One agent writes a file in the checkout it is in.
  function write(who, path, lines) {
    const tree = trees[where[who]];
    const file = tree.get(path) ?? { lines: 0, by: new Set() };
    const clash = file.by.size === 1 && !file.by.has(who);
    file.lines += lines;
    file.by.add(who);
    tree.set(path, file);
    if (where[0] !== where[1]) shown = where[who];
    files.wrote(`${where[who]}/${path}`, who, path === "src/server.ts" ? 0.3 : 1);
    did(who, "Edited ", ["strong", path]);
    if (clash) play("waiting");
    else play("write", who, 2 + PATHS.indexOf(path) * 2);
    draw();
  }
  const tell = (...words) => note.replaceChildren(...words);

  async function begin(value) {
    const mine = ++run;
    const pause = async (ms) => {
      await wait(ms);
      return mine === run;
    };
    mode = value;
    next = null;
    files.clear();
    trees = { ferry: new Map() };
    where = ["ferry", "ferry"];
    shown = "ferry";
    panes.forEach(({ screen }) => screen.replaceChildren());
    say(0, ["p", "›"], " Add rate limiting");
    say(1, ["p", "›"], value === "same" ? " Log every request" : " Log every request. Use a worktree");
    tell(value === "same" ? "Both agents start in ferry, on main." : "The agent makes the worktree with git. Scry follows it there.");
    play("enter");
    draw();
    if (!(await pause(900))) return;

    if (value === "tree") {
      did(1, "Ran ", ["strong", "git worktree add ../logs -b logs"]);
      trees.logs = new Map();
      where[1] = "logs";
      shown = "logs";
      play("open");
      draw();
      if (!(await pause(1300))) return;
    }
    for (const [who, path, lines] of [[0, "src/limiter.ts", 31], [1, "src/logger.ts", 18], [0, "src/server.ts", 7], [1, "src/server.ts", 9]]) {
      write(who, path, lines);
      if (!(await pause(850))) return;
    }

    if (value === "same") {
      tell(px("waiting"), " Both changed server.ts, so both are marked amber until it's committed.");
      if (!(await pause(1100))) return;
      did(1, "Ran ", ["strong", "npm test"]);
      say(1, ["bad", "  ✗ limiter.ts: 'take' is not defined"]);
      play("failed");
      if (!(await pause(1000))) return;
      say(1, "That's claude's file, and it's half finished.");
      files.done(1);
      next = { words: "Give codex a worktree", does: () => begin("tree") };
      return draw();
    }
    for (const who of [1, 0]) {
      did(who, "Ran ", ["strong", "npm test"]);
      say(who, ["good", "  ✓"], " 31 passed");
      files.done(who);
      draw();
      play("done");
      if (!(await pause(800))) return;
    }
    tell(`Each has its own server.ts, so nothing is amber. ${Click} a worktree to see its files.`);
    next = { words: "Merge them", does: () => merge(mine) };
    draw();
  }

  async function merge(mine) {
    const pause = async (ms) => {
      await wait(ms);
      return mine === run;
    };
    next = null;
    play("enter");
    draw();
    did(1, "Committed ", ["strong", "Log every request"]);
    trees.logs = new Map();
    trees.logs.merged = true;
    play("commit", 3);
    draw();
    if (!(await pause(900))) return;
    did(0, "Committed ", ["strong", "Add rate limiting"]);
    trees.ferry = new Map();
    trees.ferry.merged = true;
    shown = "ferry";
    files.clear();
    play("commit", 4);
    draw();
    if (!(await pause(900))) return;
    did(0, "Ran ", ["strong", "git merge logs"]);
    say(0, "  Both changes are on main.");
    play("commit", 6);
    if (!(await pause(1000))) return;
    did(1, "Ran ", ["strong", "git worktree remove ../logs"]);
    delete trees.logs;
    where[1] = "ferry";
    play("close");
    tell("Git joined the two versions of server.ts. If they had changed the same lines, it would have asked.");
    next = { words: "Start again", does: () => begin("same") };
    draw();
  }

  toy.append(
    el("div", "toy-bar", modes, el("div", "acts", act)),
    el("div", "scry crew", ...panes.map(({ node }) => node), panel),
    note,
  );
  trees = { ferry: new Map() };
  where = ["ferry", "ferry"];
  shown = "ferry";
  next = { words: "Start both agents", does: () => begin("same") };
  say(0, ["p", "›"], " Add rate limiting");
  say(1, ["p", "›"], " Log every request");
  tell("Two agents, open in the same folder.");
  draw();
}

// --- Status symbols -----------------------------------------------------------------------

function status(toy, changed) {
  const TABS = { working: "Add rate limiting", waiting: "Migrate the users table", done: "Tidy the README", failed: "Fix the login test" };
  const WORDS = { working: "Working", waiting: "Needs you", done: "Finished", failed: "Failed" };
  const names = Object.keys(SETS);
  const list = el("div", "scry tabs-only");
  const sets = el("div", "", ...names.map((name) =>
    button("chip", () => {
      for (const state of Object.keys(STATES)) symbols[state] = name;
      play("done");
      draw();
      changed();
    }, name)));
  function draw(focus) {
    [...sets.children].forEach((chip) => chip.setAttribute("aria-pressed", String(Object.values(symbols).every((set) => set === chip.textContent))));
    list.replaceChildren(...Object.entries(TABS).map(([state, name], i) =>
      button("tab", () => {
        symbols[state] = names[(names.indexOf(symbols[state]) + 1) % names.length];
        play(state);
        draw(i);
        changed();
      }, el("i", "mark", px(state, 4)), el("b", "", name), el("span", "dim", WORDS[state]))));
    if (focus !== undefined) list.children[focus].focus({ preventScroll: true });
  }
  toy.append(el("div", "toy-bar", sets), list, el("p", "said", `Pick a set, or ${click} a tab to change only its symbol.`));
  draw();
}

// --- Companion pane --------------------------------------------------------------------------

function companion(toy) {
  const yours = el("div", "screen");
  const theirs = el("div", "screen");
  const mark = el("i", "companion-mark");
  const RUNS = {
    "Run the tests": ["npm test", [["good", "✓"], " 31 passed"], [["good", "✓"], " 31 passed"], "All 31 pass.", "done"],
    "Break a test": ["npm test", [["bad", "✗"], " limiter: expected 429, got 200"], [["bad", "✗"], " limiter: expected 429, got 200"], "The limiter lets one too many through. I'll fix it.", "failed"],
    "Use a password": ["login --password hunter2", ["Signed in"], ["login --password ", ["redacted", "[redacted]"]], "You signed in. I can't see the password.", "tab"],
    "Print your secrets": ["env", ["API_KEY=sk-3f9a…"], [["redacted", "env: withheld"]], "You ran env. Its output is kept from me.", "waiting"],
  };
  let busy = false;
  const acts = el("div", "", ...Object.entries(RUNS).map(([name, [command, output, read, reply, sound]]) =>
    button("chip act", async () => {
      if (busy) return;
      busy = true;
      for (const act of acts.children) act.disabled = true;
      yours.replaceChildren(line(["p", "$"], ` ${command}`));
      theirs.replaceChildren();
      play("enter");
      await wait(500);
      yours.append(line(...output));
      play(sound);
      await wait(900);
      theirs.append(line(["dot agent-0", "●"], " Read your companion pane"));
      mark.classList.add("read");
      play("write", 0, 2);
      await wait(600);
      theirs.append(line(["dim", "  "], ...read));
      await wait(800);
      theirs.append(line(reply));
      mark.classList.remove("read");
      busy = false;
      for (const act of acts.children) act.disabled = false;
    }, name)));
  yours.append(line(["p", "$"], " ", ["cursor", ""]));
  theirs.append(line(["dim", "Waiting for you to run something."]));
  toy.append(
    el("div", "toy-bar", acts),
    el("div", "scry pair",
      el("div", "pane agent-0", el("div", "crumbs", mark, el("b", "", "Yours")), yours),
      el("div", "pane", el("div", "crumbs", el("i", "agent agent-0"), el("b", "", "claude")), theirs)),
  );
}

// --- Themes --------------------------------------------------------------------------------------

function theme(toy, recolour) {
  const root = document.documentElement;
  const value = el("b", "", "290");
  const hue = el("input");
  Object.assign(hue, { type: "range", min: 0, max: 359, value: 290 });
  hue.setAttribute("aria-label", "The theme's accent hue");
  let last = 0;
  const reset = button("chip act", () => {
    root.style.removeProperty("--accent");
    hue.value = 290;
    value.textContent = "290";
    play("close");
    recolour();
  }, "Undo");
  hue.addEventListener("input", () => {
    value.textContent = hue.value;
    root.style.setProperty("--accent", `light-dark(oklch(0.47 0.15 ${hue.value}), oklch(0.78 0.13 ${hue.value}))`);
    recolour();
    const step = Math.floor(hue.value / 24);
    if (step !== last) play("write", 1, step);
    last = step;
  });
  toy.append(
    el("div", "scry css", el("div", "editor-bar", el("b", "", "mine.css"), el("span", "dim", "saved as you go")),
      el("pre", "", ":root {\n  --accent: oklch(0.78 0.13 ", value, ");\n}\n", el("span", "p", ".cursor"), " { background: var(--accent); }")),
    hue,
    el("div", "toy-bar", el("p", "said", "Drag to change the colour. The whole page follows."), reset),
  );
}

// --- History ----------------------------------------------------------------------------------------

function history(toy) {
  // [subject, files, lines, an agent co-wrote it]
  const LOG = [
    ["Start the project", 6, 210, 0], ["Add a health check", 2, 24, 0], ["Read the port from the environment", 1, 6, 0], ["Store webhooks in Postgres", 7, 340, 1],
    ["Fix a typo", 1, 2, 0], ["Retry a failed delivery", 4, 96, 1], ["Log each delivery", 3, 40, 1], ["Sign every webhook", 5, 180, 1], ["Tidy the README", 1, 18, 0],
    ["Add an admin page for keys", 9, 620, 1], ["Fix the key's date", 1, 4, 0], ["Test the admin page", 4, 260, 1], ["Upgrade Node", 2, 12, 0], ["Batch webhook deliveries", 6, 310, 1],
    ["Drop the old queue", 5, 150, 0], ["Release 0.3.0", 2, 9, 0], ["Cache the key lookup", 3, 72, 1], ["Handle a closed socket", 2, 30, 0],
  ];
  const NEW = [["Add per-key rate limiting", 5, 149, 1], ["Name the limits", 1, 8, 0], ["Return Retry-After", 3, 44, 1], ["Rewrite the docs", 4, 380, 1], ["Fix a flaky test", 1, 3, 0]];
  const TOP = 14;
  const BEAT = 190;
  let made = 0;
  let at = LOG.length - 1;
  let playing = null;
  const city = el("div", "skyline big");
  city.tabIndex = 0;
  city.setAttribute("role", "slider");
  city.setAttribute("aria-label", "Commits, oldest first. Left and right choose one, up and down change its note.");
  city.setAttribute("aria-valuemin", "1");
  city.setAttribute("aria-valuemax", String(TOP));
  const said = el("p", "said commit");
  const sing = () => play("brick", LOG[at][3], storeys(LOG[at][2]));

  function select(i) {
    at = Math.max(0, Math.min(LOG.length - 1, i));
    [...city.children].forEach((building, n) => building.classList.toggle("on", n === at));
    const [subject, files, lines, agent] = LOG[at];
    said.replaceChildren(agent ? marks.agentCommit() : marks.commit(), el("b", "", subject), el("span", "dim", `${files} ${files === 1 ? "file" : "files"}`), el("span", "good", `+${lines}`));
    city.setAttribute("aria-valuenow", String(storeys(lines)));
    city.setAttribute("aria-valuetext", `${subject}, ${lines} lines, ${agent ? "with an agent" : "by hand"}, note ${storeys(lines)} of ${TOP}`);
  }
  // A building is as tall as its change, so a new height is a new change.
  function raise(storey) {
    storey = Math.max(1, Math.min(TOP, storey));
    if (storeys(LOG[at][2]) === storey) return false;
    LOG[at][2] = Math.max(1, Math.round(2 ** ((storey - 1) / 1.3) - 1));
    city.children[at].style.setProperty("--storeys", storeys(LOG[at][2]));
    select(at);
    return true;
  }
  function draw(rises) {
    city.replaceChildren(...LOG.map(([, , lines, agent], i) => tower(lines, `${agent ? "" : "hand"}${rises && i === LOG.length - 1 ? " rises" : ""}`)));
  }

  // Along the street a commit plays; held down, the pointer sets its height.
  const under = (event) => {
    const i = [...city.children].findIndex((building) => event.clientX <= building.getBoundingClientRect().right + 3);
    return i < 0 ? LOG.length - 1 : i;
  };
  let held = false;
  function touch(event) {
    const i = under(event);
    const moved = i !== at;
    if (playing && !held) return;
    if (moved) select(i);
    let changed = false;
    if (held) {
      const box = city.getBoundingClientRect();
      const unit = parseFloat(getComputedStyle(city).getPropertyValue("--unit"));
      changed = raise(Math.round((box.bottom - unit - event.clientY) / unit));
    }
    if (!playing && (moved || changed)) sing();
  }
  city.addEventListener("pointerdown", (event) => {
    held = true;
    city.setPointerCapture(event.pointerId);
    touch(event);
  });
  city.addEventListener("pointermove", touch);
  for (const end of ["pointerup", "pointercancel"]) city.addEventListener(end, () => (held = false));
  city.addEventListener("keydown", (event) => {
    const step = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, 1], ArrowDown: [0, -1] }[event.key];
    if (!step) return;
    event.preventDefault();
    if (step[0]) select(at + step[0]);
    else raise(storeys(LOG[at][2]) + step[1]);
    sing();
  });

  // Played round and round, a commit a beat, until stopped or out of sight.
  function stop() {
    clearInterval(playing);
    playing = null;
    song.textContent = "Play it";
  }
  const song = button("chip act tune", () => {
    if (playing) return stop();
    song.textContent = "Stop";
    let beat = 0;
    const next = () => {
      if (!held) select(beat % LOG.length);
      play("brick", LOG[beat % LOG.length][3], storeys(LOG[beat % LOG.length][2]));
      beat += 1;
    };
    playing = setInterval(next, BEAT);
    next();
  }, "Play it");
  new IntersectionObserver(([entry]) => !entry.isIntersecting && playing && stop()).observe(city);
  document.addEventListener("visibilitychange", () => document.hidden && playing && stop());

  const commit = button("chip act", () => {
    LOG.push([...NEW[made++ % NEW.length]]);
    if (LOG.length > 24) LOG.shift();
    draw(true);
    select(LOG.length - 1);
    if (!playing) play("commit", Math.min(8, storeys(LOG[at][2])));
  }, "Make a commit");
  draw();
  select(at);
  toy.append(city, said, el("div", "toy-bar", el("p", "said", "Drag the rooftops to change the tune."), el("div", "acts", song, commit)));
}

// --- Editor --------------------------------------------------------------------------------------------

function editor(toy) {
  const OPEN = {
    "src/limiter.ts": ["export class Limiter {", "+  constructor(private rate = 60) {}", "+  allow(key: string) {", "+    return this.bucket(key).take();", "+  }", "}"],
    "src/server.ts": ['import { auth } from "./auth";', '+import { limiter } from "./limiter";', "", "server.use(auth);", "+server.use((req, res, next) =>", "+  limiter.allow(req.key) ? next() : res.status(429).end());"],
    "docs/rate-limits.md": null,
  };
  const view = el("div", "open");
  const links = {};
  function open(path) {
    for (const [name, link] of Object.entries(links)) link.setAttribute("aria-pressed", String(name === path));
    const lines = OPEN[path];
    const body = lines
      ? el("pre", "", ...lines.map((text, i) => {
          const added = text.startsWith("+");
          return el("div", added ? "added" : "", el("span", "number", String(i + 1)), (added ? text.slice(1) : text) || " ");
        }))
      : el("div", "formatted", el("h4", "", "Rate limits"), el("p", "", "Each key may make ", el("b", "", "60 requests a minute"), ". Past that, the API answers 429."),
          el("ul", "", el("li", "", "Limits are per key, not per address."), el("li", "", "A new minute starts a new count.")));
    view.replaceChildren(el("div", "editor-bar", el("b", "", path), el("span", "dim", lines ? "changed lines tinted" : "Markdown, formatted")), body);
  }
  const said = el("div", "screen", line(["strong", "I've added the limiter:"]), ...Object.keys(OPEN).map((path) => {
    links[path] = button("path", () => {
      play("open");
      open(path);
    }, path);
    return el("div", "line", el("span", "dot agent-0", "● "), links[path]);
  }));
  toy.append(el("div", "scry pair", el("div", "pane", el("div", "crumbs", el("i", "agent agent-0"), el("b", "", "claude")), said), view), el("p", "said", `${Click} a path. In the app it's ⌘-click.`));
  open("src/limiter.ts");
}

// --- Benchmarks -------------------------------------------------------------------------------------------

// The figures are the page's, in index.html. This replays that second, at the
// speeds measured, so a bar is always the text printed so far.
function bench(box) {
  const rows = [...box.querySelectorAll("li")].map((row) => ({ row, speed: Number(row.style.getPropertyValue("--speed")), value: row.querySelector("output") }));
  let ticks = 0;
  const at = (t) => {
    for (const { row, speed, value } of rows) {
      row.style.setProperty("--t", t);
      value.textContent = String(Math.round(speed * t));
    }
  };
  const go = button("chip act", () => {
    if (still) return play("done");
    go.disabled = true;
    play("enter");
    ticks = 0;
    const from = performance.now();
    const step = (now) => {
      const t = Math.min(1, Math.max(0, (now - from) / 1000));
      at(t);
      if (t * 10 > ticks) play("write", 1, ticks++);
      if (t < 1) return requestAnimationFrame(step);
      go.disabled = false;
      play("done");
    };
    requestAnimationFrame(step);
  }, "Print for one second");
  if (!still) box.querySelector(".acts").append(go);
}

export function startFeatures({ onSymbols, recolour }) {
  const toy = (name) => document.querySelector(`.toy[data-toy="${name}"]`);
  files(toy("files"));
  together(toy("together"));
  status(toy("status"), onSymbols);
  companion(toy("companion"));
  theme(toy("theme"), recolour);
  history(toy("history"));
  editor(toy("editor"));
  bench(document.querySelector(".bench"));
}
