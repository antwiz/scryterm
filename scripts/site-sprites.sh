#!/usr/bin/env bash
# Writes the website's sprites from the shipped `.sprite` files: an animated
# WebP of every mood in turn, and its first frame as a PNG for visitors who
# ask for reduced motion.
#
# Clear pixels stay clear, so a sprite can sit on the page itself or on a
# card of its theme's colour. ImageIO cannot write WebP, so ttysprite writes
# a GIF and ffmpeg re-encodes it losslessly: a GIF with transparency is
# stored as whole frames, and came out more than ten times the size.
#
# The site shows no sprites for now, so they go to build/site-sprites, which
# is not published; copy the ones a page uses into site/public/sprites.
#
#   scripts/site-sprites.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/build/site-sprites"
mkdir -p "$out"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

command -v ffmpeg >/dev/null || { echo "needs ffmpeg" >&2; exit 1; }
swift build --package-path "$root" --product ttysprite >/dev/null
ttysprite="$(swift build --package-path "$root" --show-bin-path)/ttysprite"

for name in kitten loaf mug dragon owl mimic candle cat drone; do
  "$ttysprite" "$root/themes/sprites/$name.sprite" "$work/$name.gif" --scale 4 --background none >/dev/null
  ffmpeg -hide_banner -loglevel error -y -i "$work/$name.gif" \
    -c:v libwebp_anim -lossless 1 -compression_level 6 -loop 0 "$out/$name.webp"
  sips -s format png "$work/$name.gif" --out "$out/$name.png" >/dev/null
  echo "wrote $name.webp and $name.png"
done
