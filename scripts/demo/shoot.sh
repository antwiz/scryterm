#!/bin/sh
# Takes the website's screenshots from a scripted demo, never a real shell.
#
#   scripts/demo/shoot.sh [out-dir]
#
# Writes <name>.webp for each shot into out-dir, by default the website's
# images: site/public/images.
#   SHOTS=window,activity   takes only those
#   FORMAT=png              writes the PNGs as captured instead, for looking
#                           at a shot before it goes on the page
#   NO_BUILD=1              uses build/Scry.app as it is; otherwise it is
#                           rebuilt first, so a shot never shows an old build
#   PUBLISH=<dir>           takes nothing: converts the PNGs a FORMAT=png
#                           run left in <dir>, the ones already looked at
# Then it checks the size every page in site/public gives each image it wrote.
#
# Runs the scripted demo (demo.sh) and captures the window through the
# app's own renderer.

set -eu

. "$(cd "$(dirname "$0")" && pwd)/demo.sh"
out=${1:-$repo/site/public/images}
if [ -z "${1:-}" ] && [ ! -d "$repo/site/public" ]; then
    echo "shoot.sh: site/public is missing; name an out-dir" >&2
    exit 1
fi

format=${FORMAT:-webp}
case $format in
    webp) command -v cwebp >/dev/null || { echo "shoot.sh: needs cwebp (brew install webp)" >&2; exit 1; } ;;
    png) ;;
    *) echo "shoot.sh: FORMAT is webp or png" >&2; exit 2 ;;
esac

if [ -n "${PUBLISH:-}" ]; then
    mkdir -p "$out"
    for png in "$PUBLISH"/*.png; do
        name=$(basename "$png" .png)
        case ",${SHOTS:-$name}," in *",$name,"*) ;; *) continue ;; esac
        cwebp -quiet -q 86 -m 6 "$png" -o "$out/$name.webp"
        echo "wrote $out/$name.webp"
    done
    exec /usr/bin/python3 -I "$here/page-sizes.py" "$PUBLISH" "$repo/site/public"
fi

demo_start
mkdir -p "$out" "$work/shots"

shot() {
    name=$1
    shift
    case ",${SHOTS:-$name}," in *",$name,"*) ;; *) return 0 ;; esac
    run_scry --capture "$work/shots/$name.png" "$@"
    # Quality 86 keeps text crisp at a fifth of the PNG's size.
    case $format in
        webp) cwebp -quiet -q 86 -m 6 "$work/shots/$name.png" -o "$out/$name.webp" ;;
        png) cp "$work/shots/$name.png" "$out/$name.png" ;;
    esac
    echo "wrote $out/$name.$format"
}

# The window: an agent at work beside the user's tests in its companion,
# three more tabs in the sidebar, and the changes panel lighting what the
# agent writes.
shot window --split right --companion --tabs 3 --changes --capture-after 12
# The tab's activity card, in words.
shot activity --split right --companion --tabs 3 --capture-after 12 --capture-activity
# The dashboard: history, the changes map and the rest of the panel, wide.
shot dashboard --split right --companion --tabs 3 --dashboard --capture-after 12
# A Markdown file the agent changed, open in the editor, formatted.
# Just the agent, so the file has room. (Set and unset rather than prefix
# the call: sh keeps a prefix assignment to a function after it returns.)
ROLES=agent COLUMNS_WIDE=120
shot editor --changes --capture-after 12 --capture-open "$root/ferry/README.md"
unset ROLES COLUMNS_WIDE

/usr/bin/python3 -I "$here/page-sizes.py" "$work/shots" "$repo/site/public"
