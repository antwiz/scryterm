#!/bin/sh
# Films the website's intro video from the scripted demo, never a real
# shell or a screen recording.
#
#   scripts/demo/video.sh [out.mp4]
#
# The demo (demo.sh) runs in Scry and is filmed through the app's own
# renderer (`--capture-seconds`), one take for each thing shown. film/ then
# draws the film's pieces from the takes in headless Chrome, with the website's
# mist, icon, type and sounds round them (film/pieces.js), and joins the ones a
# cut in film/cuts.json names. By default it writes the website's
# site/public/videos/intro.mp4, and intro.webp beside it: the poster shown
# before it plays. With it goes docs/images/film.webp, the poster with a play
# button, for the README.
#   CUT=short              which cut to join, "full" if not said; or pieces
#                          themselves, as CUT=tabs,city
#   PIECES=city,themes     draws only those again, and keeps the rest as they
#                          are in build/film/pieces; PIECES= draws none
#   TAKES=agent,tests      films only those, into KEEP_FILMS, to look at one
#                          again; the film needs them all, so there is none
#   KEEP_FILMS=<dir>       also keeps the takes there
#   USE_FILMS=<dir>        films nothing: draws from takes kept there
#   QUALITY=18             x264's, lower is better and larger; 31 is for the web
#   NO_BUILD=1             uses build/Scry.app as it is
#
#   scripts/demo/video.sh --pieces    draws the pieces and joins nothing, for
#                                     the studio (node scripts/demo/film/studio.mjs)
#
# To look at a few moments, `node film/render.mjs <takes> <out> city@2 end@1`.
# While it films, the demo's window is in front and has the keyboard.
#
# Needs ffmpeg with libx264 (brew install ffmpeg), cwebp (brew install webp),
# node and Google Chrome.

set -eu

. "$(cd "$(dirname "$0")" && pwd)/demo.sh"
only=
[ "${1:-}" != --pieces ] || { only=1; shift; }
out=${1:-$repo/site/public/videos/intro.mp4}
pieces="$repo/build/film/pieces"
command -v ffmpeg >/dev/null || { echo "video.sh: needs ffmpeg (brew install ffmpeg)" >&2; exit 1; }
command -v node >/dev/null || { echo "video.sh: needs node (brew install node)" >&2; exit 1; }
command -v cwebp >/dev/null || { echo "video.sh: needs cwebp (brew install webp)" >&2; exit 1; }

# Each piece's frames into a clip, at 30 a second, all alike so that they join
# without another pass; and a still from it for the studio. A piece at a time:
# its frames are large.
draw() {
    mkdir -p "$pieces"
    all=$(sed -n 's/^  \([a-z]*\): { title: .*/\1/p' "$here/film/pieces.js")
    for piece in $(printf '%s' "${PIECES-$all}" | tr ',' ' '); do
        frames=$(mktemp -d "${TMPDIR:-/tmp}/scry-film.XXXXXX")
        node "$here/film/render.mjs" "$1" "$frames" "$piece" >/dev/null
        ffmpeg -hide_banner -loglevel error -y -framerate 30 -i "$frames/$piece/f%05d.png" \
            -vf "scale=out_color_matrix=bt709:out_range=tv" -c:v libx264 -preset medium -crf 15 -g 30 -pix_fmt yuv420p \
            -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart "$pieces/$piece.mp4"
        middle=$(printf 'f%05d.png' $(($(ls "$frames/$piece" | wc -l) * 6 / 10)))
        ffmpeg -hide_banner -loglevel error -y -i "$frames/$piece/$middle" -vf scale=480:-1 -q:v 3 "$pieces/$piece.jpg"
        rm -rf "$frames"
        echo "drew $piece"
    done
}

# A cut's pieces joined, with its sound. The dithered mist is noise to an
# encoder, so it is given more to work with than a screen recording needs. The
# last option lets a browser play it before it has it all.
cut() {
    name=${CUT:-full}
    joined=$(mktemp -d "${TMPDIR:-/tmp}/scry-cut.XXXXXX")
    node -e 'const order = JSON.parse(require("fs").readFileSync(process.argv[1]))[process.argv[2]]?.order ?? process.argv[2].split(",");
        for (const piece of order) console.log(`file ${"\x27"}${process.argv[3]}/${piece}.mp4${"\x27"}`);' "$here/film/cuts.json" "$name" "$pieces" > "$joined/list.txt"
    node "$here/film/render.mjs" "$1" "$joined" "--sound=$name"
    ffmpeg -hide_banner -loglevel error -y -f concat -safe 0 -i "$joined/list.txt" -i "$joined/$name.wav" \
        -map 0:v -map 1:a -af areverse,afade=d=0.3,areverse -c:v libx264 -preset slow -crf "${QUALITY:-31}" -pix_fmt yuv420p \
        -colorspace bt709 -color_primaries bt709 -color_trc bt709 -c:a aac -b:a 192k -shortest -movflags +faststart "$out"
    # The poster: Scry seen in the crystal ball.
    node "$here/film/render.mjs" "$1" "$joined" glass@1.75 >/dev/null
    cwebp -quiet -q 82 "$joined/glass@1.75.png" -o "${out%.mp4}.webp"
    # GitHub plays no video in a README, so there the poster has a play button on
    # it, in the site's square pixels, and is a link to the film on the website.
    if [ "$out" = "$repo/site/public/videos/intro.mp4" ]; then
        button="drawbox=828:444:264:192:0x16151c:fill,drawbox=816:456:288:168:0x16151c:fill"
        button="$button,drawbox=840:456:240:168:0xa78bfa:fill,drawbox=828:468:264:144:0xa78bfa:fill"
        for step in 0 1 2 3 4; do
            button="$button,drawbox=$((918 + step * 18)):$((486 + step * 12)):18:$((108 - step * 24)):0x16151c:fill"
        done
        ffmpeg -hide_banner -loglevel error -y -i "$joined/glass@1.75.png" -vf "format=rgb24,$button,scale=1280:-1:flags=area" "$joined/readme.png"
        mkdir -p "$repo/docs/images"
        cwebp -quiet -q 82 "$joined/readme.png" -o "$repo/docs/images/film.webp"
    fi
    rm -rf "$joined"
    echo "wrote $out"
}

make() {
    draw "$1"
    [ -n "$only" ] || cut "$1"
}

if [ -n "${USE_FILMS:-}" ]; then
    make "$USE_FILMS"
    exit 0
fi

demo_start
films="$work/films"
mkdir -p "$films"

take() {
    name=$1
    shift
    case ",${TAKES:-$name}," in *",$name,"*) ;; *) return 0 ;; esac
    run_scry --capture "$films/$name" "$@"
    echo "filmed $name: $(ls "$films/$name" | grep -c png) frames"
}

# The takes film/pieces.js moves its camera over. Each starts the demo afresh, in
# a window with room for what it shows: a pane under about sixty columns wraps
# the agent's words. `--changes` even where the panel would open by itself, or
# it takes its room from the panes.
#
# Filming runs in the app, and a large window at a high rate leaves it too busy
# to answer the demo's agent, so only the take with the lights in it is fast.
ROLES=agent,waiting,finished,server COLUMNS_WIDE=109
take agent --rows 41 --tabs 3 --changes --capture-after 0.8 --capture-seconds 13 --capture-fps 20
take tabs --rows 41 --tabs 3 --changes --capture-after 9 --capture-activity --capture-seconds 4 --capture-fps 15
unset ROLES
COLUMNS_WIDE=143
take tests --rows 51 --split right --companion --tabs 3 --changes --capture-after 3 --capture-seconds 8
COLUMNS_WIDE=180
take dashboard --rows 51 --split right --companion --tabs 3 --dashboard --capture-after 10 --capture-seconds 4 --capture-fps 15
# A window rearranged: a still of each arrangement, since what the app shows on
# the way is Core Animation's, which it cannot film. film/pieces.js moves the
# panes between them as the app does.
ROLES=agent,tests,waiting,finished,server COLUMNS_WIDE=143
take tiles-1 --rows 51 --split right --tabs 3 --changes --capture-after 11 --capture-seconds 0.4 --capture-fps 5
i=1
for sections in "" history history,changes; do
    i=$((i + 1))
    take "tiles-$i" --rows 51 --split down --tabs 3 --changes ${sections:+--section-panes $sections} --capture-after 11 --capture-seconds 0.4 --capture-fps 5
done
# The window in each theme, at night: a moment of each is enough.
ROLES=agent,waiting,finished,server COLUMNS_WIDE=109
for theme in scry cozy cyberpunk fantasy red-alert; do
    take "theme-$theme" --theme "$repo/themes/$theme.css" --rows 41 --tabs 3 --changes --capture-after 10.5 --capture-seconds 0.4 --capture-fps 5
done
unset ROLES COLUMNS_WIDE

if [ -n "${KEEP_FILMS:-}" ]; then
    mkdir -p "$KEEP_FILMS"
    cp -R "$films"/. "$KEEP_FILMS"
fi
[ -z "${TAKES:-}" ] || exit 0
make "$films"
