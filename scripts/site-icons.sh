#!/usr/bin/env bash
# Writes the website's icons from the app's (scripts/app/icon.py): the header's
# and the browser tab's, each by night and by day.
#
#   scripts/site-icons.sh
#   scripts/site-icons.sh --check   also draws the page's moving icon
#                                   (site/public/orb.js) at rest, and fails
#                                   unless it is the app's icon; needs node
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export PYTHONDONTWRITEBYTECODE=1

for half in "" -day; do
    python3 scripts/app/icon.py ${half:+--day} "$work/icon.png"
    sips -z 256 256 "$work/icon.png" --out "site/public/icon$half.png" >/dev/null
    sips -z 64 64 "$work/icon.png" --out "site/public/favicon$half.png" >/dev/null
done

if [ "${1:-}" = --check ]; then
    python3 -c '
import json, sys
sys.path.insert(0, "scripts/app")
import icon
print(json.dumps([[art.get((x, y)) for y in range(40) for x in range(40)] for art in map(icon.draw, (icon.NIGHT, icon.DAY))]))
' > "$work/app.json"
    cp site/public/orb.js "$work/orb.mjs"
    node --input-type=module -e '
        import { readFileSync } from "node:fs";
        const { drawOrb, NIGHT, DAY } = await import(process.argv[1] + "/orb.mjs");
        const app = JSON.parse(readFileSync(process.argv[1] + "/app.json"));
        [NIGHT, DAY].forEach((tones, half) => {
          const page = drawOrb(tones);
          const wrong = app[half].filter((colour, i) => (colour ?? null) !== (page[i] ?? null)).length;
          if (wrong) { console.error(`orb.js differs from icon.py in ${wrong} pixels by ${half ? "day" : "night"}`); process.exitCode = 1; }
        });' "$work" && echo "orb.js is the app's icon"
fi
