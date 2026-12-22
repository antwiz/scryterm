#!/bin/sh
# Films the website's intro video from the scripted demo, never a real
# shell or a screen recording.
#
#   scripts/demo/video.sh [out.mp4]
#
# Each scene is the demo (demo.sh) running in Scry, filmed through the
# app's own renderer (`--capture-seconds`); video.py lays the captions over
# the films, in the website's type, and cuts them together. By default it
# writes the website's site/public/videos/intro.mp4, and intro.webp beside
# it: the poster shown before it plays.
#   SCENES=window,editor   films only those, into KEEP_FILMS, to look at one
#                          again; the cut needs them all, so there is none
#   NO_BUILD=1             uses build/Scry.app as it is
#   KEEP_FILMS=<dir>       also keeps the raw films there, to look at
#
# Needs ffmpeg with libx264 (brew install ffmpeg) and cwebp (brew install webp).

set -eu

. "$(cd "$(dirname "$0")" && pwd)/demo.sh"
out=${1:-$repo/site/public/videos/intro.mp4}
command -v ffmpeg >/dev/null || { echo "video.sh: needs ffmpeg (brew install ffmpeg)" >&2; exit 1; }
command -v cwebp >/dev/null || { echo "video.sh: needs cwebp (brew install webp)" >&2; exit 1; }

demo_start
films="$work/films"
mkdir -p "$films" "$(dirname "$out")"
swiftc -O "$here/card.swift" -o "$work/card" 2>/dev/null

film() {
    name=$1
    shift
    case ",${SCENES:-$name}," in *",$name,"*) ;; *) return 0 ;; esac
    run_scry --capture "$films/$name" "$@"
    echo "filmed $name: $(ls "$films/$name" | grep -c png) frames"
}

# The scenes video.py cuts, in its order. Each starts the demo afresh; the
# window is filmed from launch, so the agent's writes land on camera.
film window --split right --companion --tabs 3 --changes --capture-after 1.2 --capture-seconds 12
film activity --split right --companion --tabs 3 --capture-after 9 --capture-activity --capture-seconds 4.5
film dashboard --split right --companion --tabs 3 --dashboard --capture-after 10 --capture-seconds 4.5
ROLES=agent COLUMNS_WIDE=120
film editor --changes --capture-after 10 --capture-open "$root/ferry/README.md" --capture-seconds 4.5
unset ROLES COLUMNS_WIDE

if [ -n "${KEEP_FILMS:-}" ]; then
    mkdir -p "$KEEP_FILMS"
    cp -R "$films"/. "$KEEP_FILMS"
fi
[ -z "${SCENES:-}" ] || exit 0
/usr/bin/python3 -I "$here/video.py" "$films" "$work/card" "$repo/site/public" "$out"
