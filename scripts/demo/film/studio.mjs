// The studio: a page to play with the film's pieces. It plays them in any order,
// makes the music for that order, and saves the cut.
//
//   node studio.mjs [pieces-dir] [port]     build/film/pieces and 8766
//
// The pieces are the clips `scripts/demo/video.sh --pieces` draws. Saving
// writes the order and levels to cuts.json, and the film beside the pieces'
// folder. It listens on this machine alone.

import { spawnSync } from "node:child_process";
import { createServer } from "node:http";
import { createReadStream, existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, extname, join, normalize, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const pieces = resolve(process.argv[2] ?? join(here, "../../../build/film/pieces")), port = Number(process.argv[3] ?? 8766);
if (!existsSync(pieces)) { console.error(`studio.mjs: no pieces in ${pieces}; draw them with scripts/demo/video.sh --pieces`); process.exit(1); }

const roots = { site: join(here, "../../../site/public"), film: here, pieces };
const types = { ".html": "text/html", ".js": "text/javascript", ".json": "application/json", ".png": "image/png", ".jpg": "image/jpeg",
  ".woff2": "font/woff2", ".opus": "audio/ogg", ".mp4": "video/mp4" };
const home = `http://127.0.0.1:${port}`;

const body = async (request) => {
  const parts = [];
  for await (const part of request) parts.push(part);
  return JSON.parse(Buffer.concat(parts));
};

function save({ name, order, levels, sound }) {
  if (!/^[a-z0-9-]{1,40}$/.test(name)) throw new Error("A cut's name is small letters, numbers and dashes.");
  const known = (key) => /^[a-z]+$/.test(key) && existsSync(join(pieces, `${key}.mp4`));
  if (!Array.isArray(order) || !order.length || !order.every(known)) throw new Error("A piece of that cut isn't drawn yet.");
  const work = mkdtempSync(join(tmpdir(), "scry-cut-")), out = join(dirname(pieces), `${name}.mp4`);
  try {
    writeFileSync(join(work, "list.txt"), order.map((key) => `file '${join(pieces, key)}.mp4'\n`).join(""));
    writeFileSync(join(work, "sound.wav"), Buffer.from(sound, "base64"));
    const made = spawnSync("ffmpeg", ["-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", join(work, "list.txt"), "-i", join(work, "sound.wav"),
      "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-c:a", "aac", "-b:a", "256k", "-shortest", "-movflags", "+faststart", out]);
    if (made.status !== 0) throw new Error(String(made.stderr ?? made.error));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
  const file = join(here, "cuts.json"), cuts = JSON.parse(readFileSync(file, "utf8"));
  cuts[name] = { order, levels };
  writeFileSync(file, `{\n${Object.entries(cuts).map(([key, cut]) => `  ${JSON.stringify(key)}: ${JSON.stringify(cut)}`).join(",\n")}\n}\n`);
  return { file: out };
}

createServer(async (request, response) => {
  // Only this page, on this machine: another site's page cannot save here.
  if (request.headers.host !== `127.0.0.1:${port}` && request.headers.host !== `localhost:${port}`) { response.writeHead(403).end(); return; }
  if (request.method === "POST") {
    const from = request.headers.origin;
    if (request.url !== "/save" || (from !== home && from !== `http://localhost:${port}`)) { response.writeHead(403).end(); return; }
    try {
      response.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(save(await body(request))));
    } catch (error) {
      response.writeHead(400, { "content-type": "application/json" }).end(JSON.stringify({ error: error.message }));
    }
    return;
  }
  const path = decodeURIComponent(new URL(request.url, home).pathname);
  if (path === "/") { response.writeHead(302, { location: "/film/studio.html" }).end(); return; }
  const [, root, ...rest] = path.split("/");
  const file = Object.hasOwn(roots, root) && join(roots[root], normalize("/" + rest.join("/")));
  if (!file || !existsSync(file) || !statSync(file).isFile()) { response.writeHead(404).end(); return; }
  const size = statSync(file).size, head = { "content-type": types[extname(file)] ?? "text/plain", "cache-control": "no-cache", "accept-ranges": "bytes" };
  const asked = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? "");
  if (asked && Number(asked[1]) < size) {
    const start = Number(asked[1]), end = asked[2] ? Math.min(size - 1, Number(asked[2])) : size - 1;
    response.writeHead(206, { ...head, "content-range": `bytes ${start}-${end}/${size}`, "content-length": end - start + 1 });
    createReadStream(file, { start, end }).pipe(response);
  } else {
    response.writeHead(200, { ...head, "content-length": size });
    createReadStream(file).pipe(response);
  }
}).listen(port, "127.0.0.1", () => console.log(`The studio is at ${home}`));
