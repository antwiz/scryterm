// The demo: a Scry window, drawn in HTML, and a script to walk through in it.
// Nothing here runs an agent or a command. Each step types its words into the
// window and waits for Enter, the button above it, or a click on the thing
// the step is about.

import { AGENTS, harness, isAgent } from "./agents.js";
import { px } from "./px.js";
import { play } from "./sound.js";
import { startTides } from "./tides.js";
import { commitRow, fileTree, lightTile, panelHead, tower } from "./tree.js";

const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
const touch = matchMedia("(hover: none) and (pointer: coarse)").matches;

// What the two agents write. `code` is what the editor shows.
const FILES = {
  "index.html": { lines: 24, code: '<!doctype html>\n<title>Tides</title>\n<canvas id="sky"></canvas>\n<script type="module" src="src/sea.js"></script>' },
  "src/moon.js": { lines: 58, code: "// The moon goes where you drag it.\nexport function follow(moon, pointer) {\n  moon.x = clamp(pointer.x, 0, width);\n  moon.y = clamp(pointer.y, 0, horizon);\n}" },
  "src/sea.js": { lines: 71, code: "// Each column of water is a spring,\n// pulled up by the moon above it.\nexport function rise(x, moon) {\n  const near = Math.exp(-(((x - moon.x) / reach) ** 2));\n  return near * pull(moon.y);\n}" },
  "tests/moon.test.js": { lines: 33, code: 'test("the moon stays in the sky", () => {\n  follow(moon, { x: 10, y: 9999 });\n  expect(moon.y).toBe(horizon);\n});' },
  "tests/sea.test.js": { lines: 46, code: 'test("the sea is highest under the moon", () => {\n  const tide = range(width).map((x) => rise(x, moon));\n  expect(highest(tide)).toBe(moon.x);\n});' },
};
const ENTER = touch ? "Run it" : "Press Enter";

const el = (tag, cls, ...children) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children);
  return node;
};
const span = (cls, text) => el("span", cls, text);

// Puts each word of an element in a span of its own, to be shown in turn.
function splitWords(node) {
  const pieces = [];
  const walk = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
  const texts = [];
  while (walk.nextNode()) if (walk.currentNode.data.trim()) texts.push(walk.currentNode);
  for (const text of texts) {
    const parts = text.data.split(/(?<=\s)/).map((word) => span("word", word));
    pieces.push(...parts);
    text.replaceWith(...parts);
  }
  return pieces;
}

export function startDemo(root, { onMood = () => {}, onTheme = () => {}, themes = [], releases, vision = [] }) {
  const guide = root.querySelector(".guide");
  const hintMark = guide.querySelector(".hint-mark");
  const hintText = guide.querySelector(".hint-text");
  const choices = guide.querySelector(".choices");
  const yes = guide.querySelector(".yes");
  const no = guide.querySelector(".no");
  const stage = root.querySelector(".demo");

  let run = 0; // Goes up on a restart, so what the last run left waiting stops.
  let tabs, front, agent, changes, commits, step, busy, typing, tides, editor, server;
  let tabList, crumbs, sweep, screens, panel, windowBox, tree;

  // --- Waiting ---------------------------------------------------------------

  class Stopped extends Error {}
  const wait = (ms) => {
    const mine = run;
    return new Promise((resolve, reject) =>
      setTimeout(() => (mine === run ? resolve() : reject(new Stopped())), still ? Math.min(ms, 250) : ms),
    );
  };
  // Work that goes on while the reader does the next step.
  const behind = (work) => work().catch((error) => {
    if (!(error instanceof Stopped)) throw error;
  });

  // --- Tabs --------------------------------------------------------------------

  function addTab(name, { agentIndex = null } = {}) {
    const tab = { name, mark: "idle", agentIndex, screen: el("div", "screen"), project: null };
    tab.screen.setAttribute("role", "log");
    tab.screen.hidden = true;
    tab.screen.tabIndex = 0;
    screens.append(tab.screen);
    tabs.push(tab);
    return tab;
  }
  function show(tab, { quiet = false } = {}) {
    if (front === tab) return;
    if (!quiet) play("tab");
    const moved = front?.project !== tab.project;
    front = tab;
    if (tab.mark === "done") tab.mark = "idle";
    // A hidden line starts its glow again when shown, so what is old loses it.
    for (const row of tab.screen.querySelectorAll(".new")) row.classList.remove("new");
    for (const other of tabs) other.screen.hidden = other !== tab;
    drawTabs();
    // The panel and an open file are the project's, so they go with it.
    if (moved) {
      closeEditor(false);
      drawPanel();
    }
    if (!tab.reading) tab.screen.scrollTop = tab.screen.scrollHeight;
  }
  function mark(tab, state) {
    // Done is for what finished unseen, as in the app.
    tab.mark = state === "done" && tab === front ? "idle" : state;
    tab.screen.querySelector(".busy")?.remove();
    if (state === "working") line(tab, ["dim", harness(tab.agent).busy]).classList.add("busy");
    if (state === "idle" || state === "done") {
      // Its mark leaves the tree with its turn; what it wrote fades by itself.
      tree.done(tab.agentIndex);
      if (tab.project) drawPanel();
    }
    drawTabs();
  }
  function drawTabs() {
    // Keep a keyboard user's place. After a click the page has the focus, so
    // Enter goes on with the demo rather than clicking the tab again.
    const focused = [...tabList.children].findIndex((button) => button.matches(":focus-visible"));
    tabList.replaceChildren(
      ...tabs.map((tab) => {
        const button = el("button", `tab${tab === front ? " active" : ""}${tab.mark === "waiting" ? " calls" : ""}`);
        button.type = "button";
        button.setAttribute("aria-label", `${tab.name}${tab.mark === "idle" ? "" : `, ${tab.mark}`}`);
        if (tab === front) button.setAttribute("aria-current", "true");
        const slot = el("i", "mark", px(tab.mark));
        button.append(slot);
        if (tab.agentIndex !== null) button.append(el("i", `agent agent-${tab.agentIndex}`));
        button.append(el("b", "", tab.name));
        button.addEventListener("click", () => {
          show(tab);
          if (step?.tab === tab && step.onTab) advance();
        });
        return button;
      }),
    );
    tabList.children[focused]?.focus({ preventScroll: true });
    crumbs.replaceChildren(span("", "~"), ...(front.project ? [el("i", "", "›"), el("b", "", front.project), span("branch", "main")] : []));
    sweep.className = `sweep ${front.mark === "working" ? "on" : front.mark === "waiting" ? "asks" : ""}`;
    const states = tabs.map((tab) => tab.mark);
    onMood(states.includes("waiting") ? "waiting" : states.includes("working") ? "working" : "idle");
  }

  // --- Terminal lines --------------------------------------------------------

  function line(tab, ...parts) {
    const row = el("div", "line new", ...parts.map((part) => (Array.isArray(part) ? span(part[0], part[1]) : part)));
    // Above the agent's "working" line and the prompt, whichever is there.
    const below = tab.screen.querySelector(".busy, .prompt");
    if (below) below.before(row);
    else tab.screen.append(row);
    tab.screen.scrollTop = tab.screen.scrollHeight;
    return row;
  }
  // An agent has a prompt of its own; the shell's is `$`.
  const promptRow = (tab, ...children) => {
    const sign = tab.agent ? harness(tab.agent).sign : "$";
    return [`line prompt${tab.agent ? ` ask ask-${tab.agent}` : ""}`, ...(sign ? [span("p", sign), " "] : []), ...children];
  };
  // An agent starts in a tab: its own welcome, and the tab takes its colour.
  function launch(tab, name) {
    tab.agent = name;
    const welcome = harness(name).welcome("~/tides");
    welcome.classList.add("line");
    const below = tab.screen.querySelector(".prompt");
    if (below) below.before(welcome);
    else tab.screen.append(welcome);
    tab.screen.scrollTop = tab.screen.scrollHeight;
    drawTabs();
  }
  function ran(tab, command) {
    line(tab, ...harness(tab.agent).ran([`dot agent-${tab.agentIndex}`, "●"], command));
  }

  function openPrompt(tab) {
    tab.screen.querySelector(".prompt")?.remove();
    const typed = span("typed", "");
    const row = el("div", ...promptRow(tab, typed, span("cursor", "")));
    tab.screen.append(row);
    if (!tab.reading) tab.screen.scrollTop = tab.screen.scrollHeight;
    return typed;
  }
  function closePrompt(tab) {
    const row = tab.screen.querySelector(".prompt");
    row?.querySelector(".cursor")?.remove();
    row?.classList.remove("prompt");
  }
  async function type(tab, text, { step = true } = {}) {
    const typed = openPrompt(tab);
    const mine = { text, typed, done: false };
    if (step) typing = mine;
    if (still) typed.textContent = text;
    while (!mine.done && typed.textContent.length < text.length) {
      await wait(16 + Math.random() * 34);
      if (mine.done) break;
      typed.textContent = text.slice(0, typed.textContent.length + 1);
      if (text[typed.textContent.length - 1] !== " ") play("key");
      tab.screen.scrollTop = tab.screen.scrollHeight;
    }
    mine.done = true;
  }
  function finishTyping() {
    if (!typing) return;
    typing.done = true;
    typing.typed.textContent = typing.text;
    typing = null;
  }

  // A few sparks from the cursor, as the app throws for a command that worked.
  function sparks(tab) {
    if (still || tab !== front) return;
    const rows = tab.screen.querySelectorAll(".line");
    const last = rows[rows.length - 1];
    if (!last) return;
    const box = windowBox.getBoundingClientRect();
    const from = last.getBoundingClientRect();
    for (let i = 0; i < 12; i++) {
      const spark = el("i", "spark");
      spark.style.left = `${from.left - box.left + 20 + i * 13}px`;
      spark.style.top = `${Math.min(from.top - box.top + 8, box.height - 24)}px`;
      spark.style.setProperty("--dx", `${(Math.random() - 0.5) * 70}px`);
      spark.style.setProperty("--dy", `${-24 - Math.random() * 70}px`);
      spark.style.animationDelay = `${Math.random() * 0.12}s`;
      spark.addEventListener("animationend", () => spark.remove());
      windowBox.append(spark);
    }
  }

  // --- The side panel -----------------------------------------------------------

  function write(tab, path, index) {
    const file = FILES[path];
    changes.set(path, { ...file, agentIndex: tab.agentIndex });
    line(tab, ...harness(tab.agent).wrote([`dot agent-${tab.agentIndex}`, "●"], path, file.lines));
    play("write", tab.agentIndex, index);
    tree.wrote(path, tab.agentIndex);
    drawPanel();
    tree.follow(panel);
  }

  function drawPanel(news) {
    windowBox.classList.toggle("has-panel", Boolean(front.project));
    if (front.project === "scry") return drawVisionPanel();
    const total = [...changes.values()].reduce((sum, file) => sum + file.lines, 0);

    // Files, under their folders, lit in the colour of the agent writing them.
    const paths = [...new Set([...commits.flatMap(({ files }) => files), ...changes.keys()])].sort((a, b) => a.includes("/") - b.includes("/") || a.localeCompare(b));
    const rows = [];
    let folder = "";
    for (const path of paths) {
      const parent = path.includes("/") ? path.split("/")[0] : "";
      if (parent && parent !== folder) rows.push({ folder: parent, held: [...changes.keys()].filter((other) => other.startsWith(`${parent}/`)).length });
      folder = parent;
      const change = changes.get(path);
      rows.push({ path, change: change && { kind: "new", lines: change.lines, by: [change.agentIndex] }, does: () => openEditor(path) });
    }

    const skyline = el("div", "skyline");
    commits.forEach((commit, i) => skyline.append(tower(commit.lines, i === commits.length - 1 && news === "commit" ? "rises" : "")));
    if (changes.size) skyline.append(tower(total, "loose"));
    const history = el("div", "", skyline,
      ...(changes.size ? [commitRow({ uncommitted: changes.size, lines: total })] : []),
      ...commits.map((commit, i) => commitRow({ ...commit, byAgent: true, head: i === commits.length - 1 })).reverse());

    const map = el("div", "map");
    const byFolder = Map.groupBy
      ? Map.groupBy([...changes], ([path]) => path.split("/").reverse()[1] ?? "tides")
      : [...changes].reduce((groups, entry) => {
          const name = entry[0].split("/").reverse()[1] ?? "tides";
          return groups.set(name, [...(groups.get(name) ?? []), entry]);
        }, new Map());
    for (const [name, entries] of byFolder) {
      const block = el("div", "block", span("dim", name));
      block.style.flexGrow = entries.reduce((sum, [, file]) => sum + file.lines, 0);
      const cells = el("div", "cells");
      for (const [path, file] of entries) {
        const cell = lightTile(el("button", "cell new", el("b", "", path.split("/").pop()), span("", `+${file.lines}`)), tree.age(path));
        cell.type = "button";
        cell.style.flexGrow = file.lines;
        cell.setAttribute("aria-label", `${path}, ${file.lines} lines added`);
        cell.addEventListener("click", () => openEditor(path));
        cells.append(cell);
      }
      block.append(cells);
      map.append(block);
    }

    const section = (title, body, ...extra) => el("section", "", el("h4", "", el("i", "fold"), title, ...extra), body);
    panel.replaceChildren(
      panelHead("tides", changes.size, total, tree.latest()),
      ...(server ? [section("Running", serverRow())] : []),
      section("Files", paths.length ? tree.node : el("p", "none", "Empty folder"), el("span", "right", ...tree.working().map((agent) => el("i", `agent agent-${agent}`)))),
      section("History", commits.length || changes.size ? history : el("p", "none", "No commits yet"),
        span("pill", "main"), span("right", changes.size ? `${changes.size} uncommitted` : "")),
      ...(changes.size ? [section("Changes", map, el("i", "churn right"))] : []),
    );
    if (paths.length) tree.draw(rows);
    if (news) panel.scrollTop = 0; // What is new is at the top.
  }
  function drawVisionPanel() {
    const row = el("button", "row", el("i", "status"), span("name", "vision.md"));
    row.type = "button";
    row.addEventListener("click", () => openEditor("vision.md"));
    panel.replaceChildren(
      panelHead("scry", 0, 0, null),
      el("section", "", el("h4", "", el("i", "fold"), "Files"), row),
    );
  }
  function serverRow() {
    const row = el("button", "file server", span("good", "●"), span("", " localhost:5173"), span("dim", "open"));
    row.type = "button";
    row.addEventListener("click", () => (step?.id === "open" ? advance() : openBrowser()));
    return row;
  }

  // --- The editor ----------------------------------------------------------------

  function closeEditor(sound = true) {
    if (!editor) return;
    if (sound) play("close");
    editor.remove();
    editor = null;
  }
  function closer(label, close) {
    const button = el("button", "close", "×");
    button.type = "button";
    button.setAttribute("aria-label", label);
    button.addEventListener("click", close);
    return button;
  }
  function openEditor(path) {
    closeEditor(false);
    play("open");
    const added = changes.has(path);
    // Markdown opens formatted, as it does in the app.
    const code = path === "vision.md" ? el("div", "formatted", ...vision.map((words) => words.cloneNode(true))) : el("pre", "", ...FILES[path].code.split("\n").map((text, i) =>
      el("div", added ? "added" : "", span("number", String(i + 1)), text || " ")));
    editor = el("div", "editor", el("div", "editor-bar", el("b", "", path), closer(`Close ${path}`, () => closeEditor())), code);
    screens.append(editor);
  }

  // --- What they built -------------------------------------------------------------

  function openBrowser() {
    if (tides) return;
    closeEditor(false);
    play("open");
    const canvas = el("canvas");
    canvas.tabIndex = 0;
    canvas.setAttribute("role", "slider");
    canvas.setAttribute("aria-label", "The moon. Move it with the arrow keys and the sea follows.");
    canvas.setAttribute("aria-valuemin", "0");
    canvas.setAttribute("aria-valuemax", "100");
    canvas.setAttribute("aria-valuenow", "28");
    const browser = el("div", "browser",
      el("div", "browser-bar", span("dim", "‹ ›"), span("address", "localhost:5173"), closer("Close the page", () => (step?.id === "commit-ready" ? advance() : closeBrowser()))),
      canvas);
    windowBox.append(browser);
    const toy = startTides(canvas, { still });
    tides = { browser, toy };
  }
  function closeBrowser(sound = true) {
    if (!tides) return;
    if (sound) play("close");
    tides.toy.stop();
    tides.browser.remove();
    tides = null;
  }

  // --- The steps -------------------------------------------------------------------

  let shell, second;

  const STEPS = [
    {
      hint: "Start a project.",
      button: ENTER,
      ready: () => type(shell, "mkdir tides && cd tides && git init"),
      async go() {
        await wait(220);
        shell.project = "tides";
        shell.name = "tides";
        line(shell, ["dim", "Initialized empty Git repository in ~/tides/.git/"]);
        drawTabs();
        drawPanel();
        play("tab");
        await wait(350);
      },
    },
    {
      hint: "Start a coding agent. Pick any one.",
      button: ENTER,
      ready() {
        const pick = (name, button) => {
          agent = name;
          for (const other of choices.children) other.setAttribute("aria-pressed", String(other === button));
        };
        choices.replaceChildren(...AGENTS.map((name) => {
          const button = el("button", "chip", name);
          button.type = "button";
          button.addEventListener("click", () => {
            pick(name, button);
            finishTyping();
            behind(() => type(shell, name));
          });
          return button;
        }));
        pick(agent, choices.children[AGENTS.indexOf(agent)]);
        return type(shell, agent);
      },
      async go() {
        choices.replaceChildren();
        await wait(250);
        shell.agentIndex = 0;
        launch(shell, agent);
        play("open");
        await wait(300);
      },
    },
    {
      hint: "Tell it what to make.",
      button: ENTER,
      ready: () => type(shell, "Make a page where I can drag the moon and the sea follows it."),
      async go() {
        shell.name = "Drag the moon";
        mark(shell, "working");
        play("working");
        await wait(700);
        line(shell, "I'll draw the sky and the sea, then tie the water to the moon.");
        await wait(800);
        write(shell, "index.html", 0);
        await wait(900);
        write(shell, "src/moon.js", 1);
        await wait(500);
      },
    },
    {
      hint: "It's working. Open a second tab while you wait.",
      button: "New tab",
      async go() {
        second = addTab("tides", { agentIndex: 1 });
        second.project = "tides";
        line(second, ["p", "$"], ` ${agent}`);
        launch(second, agent);
        show(second);
        await wait(250);
      },
    },
    {
      hint: "Give the second agent the tests.",
      button: ENTER,
      ready: () => type(second, "Write tests for the moon and the sea."),
      async go() {
        second.name = "Write the tests";
        mark(second, "working");
        play("working");
        await wait(900);
        write(second, "tests/moon.test.js", 0);
        await wait(700);
        write(shell, "src/sea.js", 3);
        await wait(900);
        line(shell, "The page is ready to try. May I start it?");
        line(shell, ["dim", "  npm run dev"]);
        mark(shell, "waiting");
        play("waiting");
        behind(async () => {
          await wait(1800);
          write(second, "tests/sea.test.js", 2);
          await wait(1500);
          line(second, ["good", "✓"], " 9 tests pass");
          line(second, "Done.");
          mark(second, "done");
          sparks(second);
        });
      },
    },
    {
      hint: `The amber tab needs you. ${touch ? "Tap" : "Click"} it.`,
      icon: "waiting",
      button: "Go to it",
      tab: () => shell,
      onTab: true,
      async go() {
        show(shell);
        await wait(150);
      },
    },
    {
      hint: "It wants to run a command. Let it?",
      icon: "waiting",
      button: "Yes",
      no: "No",
      ready: () => type(shell, "Yes"),
      async go(refused) {
        mark(shell, "working");
        await wait(500);
        if (refused) {
          line(shell, "OK, I won't. You can start it yourself:");
          await wait(700);
          line(shell, ["p", "$"], " npm run dev ", ["dim", "(you, a moment later)"]);
        } else {
          ran(shell, "npm run dev");
        }
        await wait(600);
        server = true;
        line(shell, ["good", "✓"], " Running at ", ["link", "localhost:5173"]);
        line(shell, "Done.");
        mark(shell, "idle");
        drawPanel("server");
        play("done");
        sparks(shell);
        await wait(300);
      },
    },
    {
      id: "open",
      hint: "See what they made.",
      icon: "done",
      button: "Open it",
      async go() {
        openBrowser();
        await wait(100);
      },
    },
    {
      id: "commit-ready",
      hint: "Drag the moon.",
      button: "Next",
      async go() {
        closeBrowser();
        await wait(200);
      },
    },
    {
      hint: "Keep the work.",
      button: ENTER,
      ready: () => type(shell, "Looks good. Commit it."),
      async go() {
        show(shell, { quiet: true });
        mark(shell, "working");
        await wait(600);
        ran(shell, 'git commit -m "Let the moon pull the sea"');
        const count = changes.size;
        commits.push({ subject: "Let the moon pull the sea", files: [...changes.keys()], lines: [...changes.values()].reduce((sum, file) => sum + file.lines, 0) });
        changes.clear();
        tree.clear();
        drawPanel("commit");
        play("commit", count + 1);
        await wait(900);
        line(shell, "Done. Your first commit is in the history.");
        mark(shell, "idle");
        sparks(shell);
        await wait(400);
      },
    },
  ];

  function setHint(text, icon) {
    hintText.textContent = text;
    hintMark.replaceChildren(px(icon ?? "arrow", 3));
  }

  let at = -1;
  async function next() {
    at += 1;
    if (at >= STEPS.length) return finish();
    const now = STEPS[at];
    step = { ...now, tab: now.tab?.() };
    setHint(now.hint, now.icon);
    root.dataset.step = String(at + 1);
    yes.replaceChildren(now.button, ...(now.button === ENTER && !touch ? [span("key", "⏎")] : []));
    yes.disabled = false;
    no.hidden = !now.no;
    if (now.no) no.textContent = now.no;
    busy = false;
    await now.ready?.();
  }

  async function advance(refused = false) {
    if (busy || !step) return;
    busy = true;
    yes.disabled = true;
    no.hidden = true;
    const now = STEPS[at];
    const mine = run;
    const tab = now.ready ? (at === 4 ? second : shell) : null;
    if (tab) {
      show(tab, { quiet: true });
      if (refused && typing) typing.text = "No";
      finishTyping();
      closePrompt(tab);
    }
    // Whatever was opened to look at would cover what happens next.
    closeEditor(false);
    if (step.id !== "commit-ready") closeBrowser(false);
    play("enter");
    try {
      await now.go(refused);
      if (mine === run) await next();
    } catch (error) {
      if (!(error instanceof Stopped)) throw error;
    }
  }

  // --- vision.md ------------------------------------------------------------------------
  // The words are the page's own (vision.md in the site's folder), printed as
  // `cat` would. It stays at the top while they come, to be read from there.

  async function cat(tab) {
    const rows = vision.map((words) => {
      const row = words.cloneNode(true);
      row.classList.add("line", "told-by-cat");
      return row;
    });
    const pieces = rows.flatMap((row) => splitWords(row));
    const below = tab.screen.querySelector(".prompt");
    const command = [...tab.screen.querySelectorAll(".line:not(.prompt)")].pop();
    if (below) below.before(...rows);
    else tab.screen.append(...rows);
    tab.reading = true;
    if (command) tab.screen.scrollTop = command.offsetTop - 16;
    let all = still;
    tab.screen.addEventListener("pointerdown", () => (all = true), { once: true });
    for (const [i, piece] of pieces.entries()) {
      if (!all) {
        await wait(20);
        if (i % 4 === 0 && tab === front) play("key");
      }
      piece.classList.add("on");
    }
  }

  let visionTab = null;
  function openVision() {
    closeBrowser(false);
    if (visionTab) {
      show(visionTab);
      return visionTab.screen.focus({ preventScroll: true });
    }
    const tab = (visionTab = addTab("vision"));
    tab.project = "scry";
    show(tab);
    tab.screen.focus({ preventScroll: true });
    behind(async () => {
      await wait(450);
      await type(tab, "cat vision.md", { step: false });
      await wait(250);
      closePrompt(tab);
      play("enter");
      await cat(tab);
      openPrompt(tab);
    });
  }

  // --- After the last step -------------------------------------------------------------

  function finish() {
    step = null;
    busy = true;
    root.dataset.step = "end";
    setHint("That's Scry. Copy the command to install it, or keep playing.");
    guide.querySelector(".go").hidden = true;
    const download = el("a", "button primary", "Download for Mac");
    download.href = releases;
    const again = el("button", "button", "Start again");
    again.type = "button";
    again.addEventListener("click", () => {
      play("enter");
      begin(true);
    });
    const buttons = el("div", "go end", again, download);
    guide.append(buttons);
    play("done");

    const tab = addTab("zsh");
    tab.project = "tides";
    show(tab, { quiet: true });
    installLine(tab);
    line(tab, ["dim", "This tab is yours. Try "], ["link", "help"], ["dim", ", or open an agent: "], ["link", AGENTS.join(", ")], ["dim", "."]);
    freePrompt(tab);
  }

  // The real command, to copy into a real terminal: nothing is installed from
  // here. The address is the page's own (data-install), filled in at build.
  function installLine(tab) {
    line(tab, ["dim", "To install Scry on your Mac, run this in your own terminal:"]);
    const words = span("", "");
    // On a narrow screen it breaks after the address, not inside a name.
    words.append(...root.dataset.install.split(/(?<=\w\/)(?=\w)/).flatMap((part, i) => (i ? [el("wbr"), part] : [part])));
    const button = el("button", "copy-icon", px("copy", 2));
    button.type = "button";
    const label = (text) => {
      button.title = text;
      button.setAttribute("aria-label", text);
    };
    label("Copy the install command");
    const said = span("copied", "");
    said.setAttribute("role", "status");
    let back = 0;
    button.addEventListener("click", async () => {
      clearTimeout(back);
      try {
        await navigator.clipboard.writeText(root.dataset.install);
        play("tab");
        button.replaceChildren(px("tick", 2));
        button.classList.add("done");
        said.textContent = "Copied";
      } catch {
        // No clipboard to write to, so the words are selected for the reader.
        getSelection().selectAllChildren(words);
        said.textContent = "Selected, now copy it";
      }
      back = setTimeout(() => {
        button.replaceChildren(px("copy", 2));
        button.classList.remove("done");
        said.textContent = "";
      }, 2400);
    });
    line(tab, el("span", "command", span("p", "$"), " ", words), button, said).classList.add("get-scry");
  }

  function freePrompt(tab) {
    const input = el("input");
    Object.assign(input, { type: "text", autocomplete: "off", autocapitalize: "off", spellcheck: false, maxLength: 60 });
    const form = el("form");
    // The same line is the shell's prompt, or the agent's once one is open.
    const dress = () => {
      const [cls, ...children] = promptRow(tab, input);
      form.className = `${cls} free`;
      form.replaceChildren(...children);
      input.placeholder = tab.agent ? harness(tab.agent).hint : "";
      input.setAttribute("aria-label", tab.agent ? `Ask ${tab.agent}` : "Type a command");
      if (matchMedia("(pointer: fine)").matches) input.focus({ preventScroll: true });
    };
    const leave = () => {
      line(tab, ["dim", `${tab.agent} closed.`]);
      tab.agent = tab.agentIndex = null;
      tab.name = "zsh";
      play("close");
      mark(tab, "idle");
      dress();
    };
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      const command = input.value.trim();
      if (tab.mark === "working") return; // It is still answering the last one.
      tab.reading = false;
      play("enter");
      input.value = "";
      if (!tab.agent) {
        line(tab, ["p", "$"], ` ${command}`);
        if (isAgent(command.split(/\s+/)[0])) {
          tab.agentIndex = 2;
          tab.name = command.split(/\s+/)[0];
          launch(tab, tab.name);
          play("open");
          dress();
        } else if (command) obey(tab, command);
      } else if (/^\/?(exit|quit)$/.test(command)) {
        leave();
      } else if (command) {
        const [, ...said] = promptRow(tab, command);
        line(tab, ...said).classList.add("ask");
        if (/^(\?|\/.*|help)$/.test(command)) line(tab, ["dim", "Ask it for something, or type "], ["link", "exit"], ["dim", " to go back to the shell."]);
        else behind(() => answer(tab, command));
      }
      if (!tab.reading) tab.screen.scrollTop = tab.screen.scrollHeight;
    });
    input.addEventListener("input", () => play("key"));
    input.addEventListener("keydown", (event) => {
      if (event.ctrlKey && event.key === "c" && tab.agent && tab.mark !== "working") leave();
    });
    tab.screen.append(form);
    dress();
    tab.screen.addEventListener("click", (event) => {
      if (!event.target.closest("button") && getSelection().isCollapsed) input.focus({ preventScroll: true });
    });
  }

  // What an agent does with a request here: the look of a turn, and an honest
  // word about what this is. It goes round the files, so each turn lights
  // another one.
  let turns = 0;
  async function answer(tab, request) {
    const paths = Object.keys(FILES);
    const path = paths[(turns * 2 + 1) % paths.length];
    turns += 1;
    tab.name = request;
    mark(tab, "working");
    play("working");
    await wait(1100);
    line(tab, turns === 1 ? "I'm only drawn here, so I can't really do that. It would look like this:" : "Still only a drawing, but here goes:");
    await wait(900);
    write(tab, path, turns);
    await wait(1200);
    line(tab, turns === 1 ? "Done. The real one works in the app." : "Done.");
    mark(tab, "done");
    play("done");
    sparks(tab);
  }

  function obey(tab, command) {
    const [name, ...rest] = command.split(/\s+/);
    const say = (...parts) => line(tab, ...parts);
    const COMMANDS = {
      help() {
        for (const [what, does] of [["ls", "list the files"], ["cat <file>", "open one"], [AGENTS.slice(0, 2).join(", ") + ",", "open a coding agent"], [AGENTS.slice(2).join(", "), ""], ["moon", "play with the page again"], [`theme <name>`, themes.join(", ")], ["day, night", "change the light"], ["cat vision.md", "why Scry exists"], ["install", "put Scry on your Mac"], ["again", "start over"]]) {
          say(["strong", what.padEnd(15)], ["dim", does]);
        }
      },
      ls() {
        say(Object.keys(FILES).join("  "));
        say(["dim", "and "], ["link", "vision.md"], ["dim", " in ~/scry"]);
      },
      cat() {
        if (rest[0]?.endsWith("vision.md")) return behind(() => cat(tab));
        const path = Object.keys(FILES).find((file) => file === rest[0] || file.endsWith(`/${rest[0]}`));
        if (path) openEditor(path);
        else say(rest[0] ? `cat: ${rest[0]}: No such file` : "cat which file? Try ls.");
      },
      moon: openBrowser,
      theme() {
        if (themes.includes(rest[0])) onTheme({ theme: rest[0] });
        else say(`Themes: ${themes.join(", ")}`);
      },
      day: () => onTheme({ page: "day" }),
      night: () => onTheme({ page: "night" }),
      vision: () => behind(() => cat(tab)),
      download: () => document.getElementById("download").scrollIntoView({ behavior: still ? "auto" : "smooth" }),
      install: () => installLine(tab),
      curl() {
        say(["dim", "That one is for your own terminal. Nothing is installed from this page."]);
      },
      clear: () => tab.screen.querySelectorAll(".line:not(.prompt)").forEach((row) => row.remove()),
      again: () => begin(true),
      git: () => say("a1c0de5 Let the moon pull the sea"),
      sudo: () => say("Not here. Nice try."),
      exit: () => say(["dim", "This is the last shell. Try "], ["link", "again"], ["dim", " to start over."]),
    };
    if (Object.hasOwn(COMMANDS, name)) COMMANDS[name]();
    else {
      play("failed");
      say(["bad", `zsh: command not found: ${name}`]);
    }
  }

  // --- Starting -----------------------------------------------------------------------

  function begin(again = false) {
    run += 1;
    closeBrowser(false);
    guide.querySelector(".end")?.remove();
    guide.querySelector(".go").hidden = false;
    choices.replaceChildren();
    tabs = [];
    front = null;
    editor = null;
    typing = null;
    server = false;
    turns = 0;
    visionTab = null;
    agent = AGENTS[0];
    changes = new Map();
    commits = [];

    tabList = el("div", "tabs");
    crumbs = el("div", "crumbs");
    sweep = el("div", "sweep");
    screens = el("div", "screens");
    panel = el("div", "panel");
    windowBox = el("div", "scry window",
      el("div", "side", tabList, el("div", "side-foot", px("present", 2), px("question", 2), px("gear", 2))),
      el("div", "pane", crumbs, sweep, screens),
      panel);
    windowBox.setAttribute("role", "group");
    windowBox.setAttribute("aria-label", "A demo of Scry's window");
    stage.replaceChildren(windowBox);

    tree = fileTree({
      name: (index) => tabs.find((tab) => tab.agentIndex === index)?.agent,
      onFade: () => front.project === "tides" && drawPanel(),
    });

    shell = addTab("~");
    show(shell, { quiet: true });
    at = -1;
    behind(next);
    if (again) yes.focus({ preventScroll: true });
  }

  yes.addEventListener("click", () => {
    advance();
    // On a phone the panel, where the files light, is under the fold until the
    // buttons are at the top of the screen.
    const above = guide.getBoundingClientRect().top - 76;
    if (matchMedia("(max-width: 640px)").matches && above > 8) scrollBy({ top: above, behavior: still ? "auto" : "smooth" });
  });
  no.addEventListener("click", () => advance(true));

  // Enter goes on wherever the reader's focus is not on something of its own.
  let seen = false;
  new IntersectionObserver(([entry]) => (seen = entry.isIntersecting), { threshold: 0.35 }).observe(stage);
  addEventListener("keydown", (event) => {
    if (event.key === "Escape") {
      if (editor) closeEditor();
      else if (tides) step?.id === "commit-ready" ? advance() : closeBrowser();
      return;
    }
    if (event.key !== "Enter" || event.repeat || event.defaultPrevented || !seen) return;
    const focus = document.activeElement;
    if (focus && focus !== document.body && !focus.matches("canvas, .screen")) return;
    event.preventDefault();
    advance();
  });

  guide.hidden = false;
  begin();
  return { recolour: () => tides?.toy.recolour(), redraw: drawTabs, openVision };
}
