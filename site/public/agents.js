// How each coding agent looks in the demo's terminal: what it draws as it
// starts, its prompt, and how it words its work. Each is an impression drawn
// from the page's own type and pixels, not a copy of its screen or its logo,
// and none of it states a version or a model that would go stale.

import { px } from "./px.js";

const el = (tag, cls, ...children) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children);
  return node;
};
const row = (name, value) => el("div", "", el("span", "dim", name.padEnd(11)), value);
const keys = (...pairs) => el("div", "keys", ...pairs.map(([key, does]) => el("span", "", el("b", "", key), ` ${does}`)));

const HARNESSES = {
  claude: {
    sign: ">",
    hint: "Ask for anything",
    busy: "✻ Pondering…",
    welcome: (folder) =>
      el("div", "hello hello-claude", px("spark", 5), el("div", "", el("b", "", "Claude Code"), row("folder", folder), el("div", "dim", "? for help"))),
    wrote: (dot, path, lines) => [dot, " ", ["strong", "Write"], `(${path}) `, ["dim", `+${lines}`]],
    ran: (dot, command) => [dot, " ", ["strong", "Bash"], `(${command})`],
  },
  codex: {
    sign: "›",
    hint: "Describe a task",
    busy: "• Working (esc to interrupt)",
    welcome: (folder) =>
      el("div", "hello hello-codex", el("div", "", el("span", "dim", ">_ "), el("b", "", "Codex")), row("directory:", folder), row("help:", "/help")),
    wrote: (dot, path, lines) => [["dim", "•"], " ", ["strong", "Added"], ` ${path} (`, ["good", `+${lines}`], ")"],
    ran: (dot, command) => [["dim", "•"], " ", ["strong", "Ran"], ` ${command}`],
  },
  pi: {
    sign: "",
    hint: "",
    busy: "⠹ Working...",
    welcome: (folder) =>
      el("div", "hello hello-pi", el("div", "", el("b", "accent", "pi")), keys(["escape", "to interrupt"], ["/", "for commands"], ["!", "to run bash"]), el("div", "dim", folder)),
    wrote: (dot, path, lines) => [["strong", "write"], " ", ["link", path], ["dim", ` ${lines} lines`]],
    ran: (dot, command) => [["strong", `$ ${command}`]],
  },
  opencode: {
    sign: "",
    hint: "Ask anything…",
    busy: "■ ■ ▪ · · working",
    welcome: (folder) =>
      el("div", "hello hello-opencode", el("div", "wordmark", el("span", "dim", "open"), "code"), keys(["tab", "agents"], ["/", "commands"]), el("div", "dim", folder)),
    wrote: (dot, path, lines) => [["dim", "←"], ` Write ${path} `, ["good", `+${lines}`]],
    ran: (dot, command) => [["dim", "$"], ` ${command}`],
  },
};

// The four the demo offers, and others it knows by name and draws plainly.
export const AGENTS = Object.keys(HARNESSES);
const OTHERS = ["aider", "amp", "copilot", "cursor-agent", "droid", "gemini", "goose", "qwen"];
export const isAgent = (name) => AGENTS.includes(name) || OTHERS.includes(name);

export const harness = (name) =>
  HARNESSES[name] ?? {
    ...HARNESSES.claude,
    busy: "· Working…",
    welcome: (folder) => el("div", "hello hello-plain", el("b", "", name), el("div", "dim", folder)),
    wrote: (dot, path, lines) => [dot, ` Write ${path} `, ["dim", `+${lines}`]],
    ran: (dot, command) => [dot, ` ${command}`],
  };
