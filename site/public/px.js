// Pixel marks, drawn from small maps the way the app draws its own.

const COLOURS = { a: "var(--accent)", d: "var(--dim)", c: "currentColor", o: "var(--clay)" };

// A commit in the history: a coin, or a spark for one an agent helped write.
const coin = (body) => ({ a: `color-mix(in srgb, ${body} 55%, var(--raised))`, b: body, c: `color-mix(in srgb, ${body} 55%, white)` });
const TONES = { commit: coin("color-mix(in srgb, var(--text) 85%, var(--raised))"), agentCommit: coin("var(--accent)"), uncommitted: { a: "var(--warn)" } };

const ART = {
  commit: [".aaa.", "acbba", "abbba", "abbba", ".aaa."],
  agentCommit: ["...a...", "..aba..", ".abcba.", "abcbbba", ".abbba.", "..aba..", "...a..."],
  uncommitted: ["aa.aa", "a...a", ".....", "a...a", "aa.aa"],
  spark: ["o.o.o", ".ooo.", "ooooo", ".ooo.", "o.o.o"],
  arrow: [".a...", ".aa..", ".aaa.", ".aa..", ".a..."],
  idle: ["....", ".dd.", ".dd.", "...."],
  sheets: ["..cccc", "..c..c", "aaaa.c", "a..acc", "a..a..", "aaaa.."],
  hollow: ["cccc", "c..c", "c..c", "cccc"],
  copy: ["cccccc..", "c....c..", "c.cccccc", "c.c....c", "c.c....c", "ccc....c", "..c....c", "..cccccc"],
  tick: [".......c", "......cc", "c....cc.", "cc..cc..", ".cccc...", "..cc...."],
  // The foot of the sidebar: What's new, Help and Settings.
  present: [".cc...cc.", ".c.c.c.c.", "..ccccc..", "ccccccccc", "c...c...c", "ccccccccc", ".c..c..c.", ".c..c..c.", ".ccccccc."],
  question: [".cccc.", "cc..cc", "....cc", "...cc.", "..cc..", "......", "..cc.."],
  gear: ["..c..c..", ".cccccc.", "ccc..ccc", ".c....c.", ".c....c.", "ccc..ccc", ".cccccc.", "..c..c.."],
  sound: ["...c......", "..cc...c..", "cccc.c..c.", "cccc..c.c.", "cccc..c.c.", "cccc.c..c.", "..cc...c..", "...c......"],
  muted: ["...c......", "..cc......", "cccc.c...c", "cccc..c.c.", "cccc...c..", "cccc..c.c.", "..cc.c...c", "...c......"],
};

// The app's sets of status symbols (Sources/TTYTheme/StatusSymbols.swift).
// `x` is the state's colour, `b` and `c` are fainter. "ring" is the spinner.
export const STATES = { working: "--accent", waiting: "--warn", done: "--good", failed: "--bad" };
export const SETS = {
  shapes: {
    working: "ring",
    waiting: [[".xx.", "xxxx", "xxxx", ".xx."]],
    done: [[".xx.", "x..x", "x..x", ".xx."]],
    failed: [["x..x", ".xx.", ".xx.", "x..x"]],
  },
  signs: {
    working: [["x....", "..c.c"], ["..x..", "c...c"], ["....x", "c.c.."], [".....", "c.c.c"]],
    waiting: [["xxx.", "...x", ".xx.", "....", ".x.."]],
    done: [["....x", "...xx", "x.xx.", "xxx..", ".x..."]],
    failed: [["x...x", ".x.x.", "..x..", ".x.x.", "x...x"]],
  },
  faces: {
    working: [["x..x.", "x..x.", ".....", ".xxx."], [".x..x", ".x..x", ".....", ".xxx."]],
    waiting: [[".x.x.", ".....", ".xxx.", ".x.x.", ".xxx."]],
    done: [[".x.x.", ".x.x.", ".....", "x...x", ".xxx."]],
    failed: [[".x.x.", ".x.x.", ".....", ".xxx.", "x...x"]],
  },
  weather: {
    working: [[".xxx.", "xxxxx", "b.b..", "....b", "..b.."], [".xxx.", "xxxxx", "..b..", "b.b..", "....b"], [".xxx.", "xxxxx", "....b", "..b..", "b.b.."]],
    waiting: [[".xx..", "xxxx.", "xxxxx"]],
    done: [["x.x.x", ".xxx.", "xxxxx", ".xxx.", "x.x.x"]],
    failed: [["...xx", "..xx.", ".xxxx", "..xx.", ".x..."]],
  },
};

// The set each state takes its symbol from: one choice for the whole page,
// as it is one choice for the whole app.
export const symbols = { working: "shapes", waiting: "shapes", done: "shapes", failed: "shapes" };

const RING = [];
for (let i = 0; i < 3; i++) RING.push([i, 0]);
for (let i = 0; i < 3; i++) RING.push([3, i]);
for (let i = 0; i < 3; i++) RING.push([3 - i, 3]);
for (let i = 0; i < 3; i++) RING.push([0, 3 - i]);

const svgNode = (tag) => document.createElementNS("http://www.w3.org/2000/svg", tag);
function cell(into, x, y, fill) {
  const rect = svgNode("rect");
  for (const [key, value] of Object.entries({ x, y, width: 1, height: 1 })) rect.setAttribute(key, value);
  rect.style.fill = fill;
  into.append(rect);
  return rect;
}

export function px(name, scale = 2) {
  const svg = svgNode("svg");
  let width = 4;
  let height = 4;
  const state = STATES[name];
  const frames = state ? SETS[symbols[name]][name] : [ART[name]];
  if (frames === "ring") {
    svg.classList.add("spin");
    RING.forEach(([x, y], i) => (cell(svg, x, y, `var(${state})`).style.animationDelay = `${(i / RING.length - 1) * 0.96}s`));
  } else {
    const tones = state
      ? { x: `var(${state})`, b: `color-mix(in srgb, var(${state}) 65%, var(--raised))`, c: `color-mix(in srgb, var(${state}) 40%, var(--raised))` }
      : TONES[name] ?? COLOURS;
    height = frames[0].length;
    width = frames[0][0].length;
    frames.forEach((rows, i) => {
      const frame = svgNode("g");
      if (frames.length > 1) {
        frame.classList.add("frame");
        frame.style.animation = `frame-${frames.length} ${frames.length * 0.28}s linear ${(i - frames.length) * 0.28}s infinite`;
      }
      rows.forEach((row, y) => [...row].forEach((key, x) => key !== "." && cell(frame, x, y, tones[key])));
      svg.append(frame);
    });
  }
  svg.setAttribute("viewBox", `0 0 ${width} ${height}`);
  svg.setAttribute("width", width * scale);
  svg.setAttribute("height", height * scale);
  svg.setAttribute("shape-rendering", "crispEdges");
  svg.setAttribute("aria-hidden", "true");
  svg.classList.add("px");
  return svg;
}

// The side panel's marks, by name.
export const draw = {
  waiting: () => px("waiting"),
  commit: () => px("commit"),
  agentCommit: () => px("agentCommit"),
  uncommitted: () => px("uncommitted"),
};
