// The page render.mjs and the studio draw with: `film.frame(piece, t)` is the
// moment `t` seconds into a piece, and `film.sound(cut)` the sound of a cut
// from cuts.json.

import { FPS, ctx, canvas, load } from "./draw.js";
import { BAR } from "./times.js";
import { PIECES } from "./pieces.js";

try {
  await load();
  window.film = {
    fps: FPS,
    pieces: Object.fromEntries(Object.entries(PIECES).map(([key, { title, about, bars, mood }]) => [key, { title, about, mood, seconds: bars * BAR }])),
    async sound({ order, levels }) {
      const { record, mix } = await import("./score.js");
      return mix(await record(order), levels);
    },
    async frame(piece, t) {
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.globalAlpha = 1;
      await PIECES[piece].draw(t);
      return canvas.toDataURL("image/png").split(",")[1];
    },
  };
  const asked = new URLSearchParams(location.search);
  if (asked.has("piece")) await film.frame(asked.get("piece"), Number(asked.get("t") ?? 0));
} catch (error) {
  window.failed = error.stack;
  throw error;
}
