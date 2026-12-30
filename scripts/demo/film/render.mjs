// Draws the film's pieces: serves this folder, the website and the takes to
// headless Chrome, asks it for each frame and writes them as PNGs.
//
//   node render.mjs <takes-dir> <out-dir> [piece...]   every frame of those
//       pieces, or of all of them, in <out-dir>/<piece>/f00000.png
//   node render.mjs <takes-dir> <out-dir> city@2 ...   only those moments, as
//       <out-dir>/city@2.png
//   node render.mjs <takes-dir> <out-dir> --sound=full  a cut's sound, as
//       <out-dir>/full.wav, or that of pieces, --sound=tabs,city
//
// The frames are shared between a few pages, since each is drawn from its
// time alone. CHROME names the browser when it is not in its usual place.

import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const [takes, out, ...asked] = process.argv.slice(2);
const cut = asked.find((word) => word.startsWith("--sound="))?.slice(8);
const moments = asked.filter((word) => word.includes("@")), named = asked.filter((word) => !word.includes("@") && !word.startsWith("--"));
const chrome = process.env.CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const PAGES = 5;
if (!takes || !out) { console.error("usage: node render.mjs <takes> <out> [piece | piece@seconds | --sound=cut]..."); process.exit(2); }
if (!existsSync(chrome)) { console.error("render.mjs: needs Google Chrome, or CHROME set to one like it"); process.exit(1); }
mkdirSync(out, { recursive: true });

const roots = { site: join(here, "../../../site/public"), takes, film: here };
const types = { ".html": "text/html", ".js": "text/javascript", ".png": "image/png", ".woff2": "font/woff2", ".json": "application/json", ".opus": "audio/ogg" };
const server = createServer((request, response) => {
  const path = decodeURIComponent(new URL(request.url, "http://x").pathname);
  const [, root, ...rest] = path.split("/");
  const file = roots[root] && join(roots[root], normalize("/" + (rest.join("/") || "index.html")));
  if (!file || !existsSync(file)) { response.writeHead(404).end(); return; }
  response.writeHead(200, { "content-type": types[extname(file)] ?? "text/plain" }).end(readFileSync(file));
}).listen(0, "127.0.0.1");
await new Promise((ready) => server.on("listening", ready));
const address = `http://127.0.0.1:${server.address().port}/film/`;

const profile = mkdtempSync(join(tmpdir(), "scry-film-"));
const browser = spawn(chrome, ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`,
  "--no-first-run", "--enable-unsafe-swiftshader", "--disable-background-timer-throttling",
  "--disable-renderer-backgrounding", "about:blank"], { stdio: "ignore" });
const done = (code) => {
  browser.once("exit", () => { rmSync(profile, { recursive: true, force: true, maxRetries: 5 }); process.exit(code); });
  browser.kill();
};

const portFile = join(profile, "DevToolsActivePort");
while (!existsSync(portFile) || !readFileSync(portFile, "utf8").includes("\n")) await new Promise((r) => setTimeout(r, 50));
const port = readFileSync(portFile, "utf8").split("\n")[0];

async function openPage() {
  const target = await (await fetch(`http://127.0.0.1:${port}/json/new?${address}`, { method: "PUT" })).json();
  const socket = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((open) => { socket.onopen = open; });
  let last = 0;
  const waiting = new Map();
  socket.onmessage = ({ data }) => { const m = JSON.parse(data); waiting.get(m.id)?.(m); waiting.delete(m.id); };
  const run = (expression) => new Promise((answer, fail) => {
    waiting.set(++last, ({ result }) => (result?.exceptionDetails
      ? fail(new Error(result.exceptionDetails.exception?.description ?? "the page failed"))
      : answer(result?.result?.value)));
    socket.send(JSON.stringify({ id: last, method: "Runtime.evaluate", params: { expression, awaitPromise: true, returnByValue: true } }));
  });
  for (let i = 0; !(await run("!!window.film")); i++) {
    if (i > 200) throw new Error("the film page did not start: " + await run("String(window.failed ?? '')"));
    await new Promise((r) => setTimeout(r, 50));
  }
  return run;
}

try {
  // Runs of a second, so a page keeps the takes' frames it has already decoded.
  const pages = await Promise.all(Array.from({ length: PAGES }, openPage));
  const { fps, pieces } = await pages[0]("({ fps: film.fps, pieces: film.pieces })");
  const jobs = moments.map((moment) => { const [piece, t] = moment.split("@"); return [{ piece, t: Number(t), file: `${moment}.png` }]; });
  for (const piece of named.length || moments.length || cut ? named : Object.keys(pieces)) {
    if (!pieces[piece]) throw new Error(`no piece called ${piece}: there are ${Object.keys(pieces).join(", ")}`);
    mkdirSync(join(out, piece), { recursive: true });
    const frames = Array.from({ length: pieces[piece].seconds * fps }, (_, n) => ({ piece, t: n / fps, file: `${piece}/f${String(n).padStart(5, "0")}.png` }));
    for (let i = 0; i < frames.length; i += fps) jobs.push(frames.slice(i, i + fps));
  }
  const count = jobs.flat().length;
  const sound = async (page) => {
    if (!cut) return;
    const wanted = JSON.parse(readFileSync(join(here, "cuts.json"), "utf8"))[cut] ?? { order: cut.split(",") };
    if (!wanted.order.every((piece) => pieces[piece])) throw new Error(`no cut called ${cut} in cuts.json, nor pieces`);
    writeFileSync(join(out, `${cut}.wav`), Buffer.from(await page(`film.sound(${JSON.stringify(wanted)})`), "base64"));
  };
  await Promise.all(pages.map(async (page, i) => {
    if (i === 0) await sound(page);
    for (let job = jobs.shift(); job; job = jobs.shift()) for (const { piece, t, file } of job) {
      writeFileSync(join(out, file), Buffer.from(await page(`film.frame(${JSON.stringify(piece)}, ${t})`), "base64"));
    }
  }));
  if (count) console.log(`drew ${count} frames`);
  done(0);
} catch (error) {
  console.error(String(error));
  done(1);
}
