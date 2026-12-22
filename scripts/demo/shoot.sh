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
# Seeds two invented repositories under ~/Projects (ferry, atlas-api),
# runs Scry with a config whose `command` is scripts/demo/pane.py, so each
# pane plays a part, and captures the window through the app's own
# renderer. The repositories are removed when it finishes. It refuses to
# run if either already exists.
#
# The repositories live in the home folder because the chrome shows a
# path inside it as `~/…`, and anywhere else as the full path.

set -eu

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
out=${1:-$repo/site/public/images}
if [ -z "${1:-}" ] && [ ! -d "$repo/site/public" ]; then
    echo "shoot.sh: site/public is missing; name an out-dir" >&2
    exit 1
fi
root="$HOME/Projects"
app="$repo/build/Scry.app"
bin="$app/Contents/MacOS/scry"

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

for name in ferry atlas-api; do
    if [ -e "$root/$name" ]; then
        echo "shoot.sh: $root/$name exists; move it aside first" >&2
        exit 1
    fi
done

if [ -z "${NO_BUILD:-}" ] || [ ! -x "$bin" ]; then
    "$repo/scripts/bundle-app.sh" >/dev/null
fi
mkdir -p "$out" "$root"
work=$(mktemp -d "${TMPDIR:-/tmp}/scry-demo.XXXXXX")
cleanup() { rm -rf "$root/ferry" "$root/atlas-api" "$work"; }
trap cleanup EXIT INT TERM
mkdir -p "$work/shots"

/usr/bin/python3 -I "$here/seed.py" "$root" >/dev/null

# The demo's own config folder: nothing of the user's settings, session or
# jobs is read or written. ROLES says what each pane plays (pane.py).
# The appearance is pinned, or the pictures would turn light with the Mac
# they are taken on.
mkdir -p "$work/config/scry"
configure() {
    cat > "$work/config/scry/config" <<EOF
command = /usr/bin/python3 -I '$here/pane.py' '$root' '${ROLES:-tests,agent,waiting,finished,server}'
sprites = false
appearance = dark
EOF
}

# Each shot starts from freshly seeded repositories, so the agent's writes
# land as new changes while the panel watches.
reseed() {
    rm -rf "$root/ferry" "$root/atlas-api"
    /usr/bin/python3 -I "$here/seed.py" "$root" >/dev/null
}

shot() {
    name=$1
    shift
    case ",${SHOTS:-$name}," in *",$name,"*) ;; *) return 0 ;; esac
    reseed
    configure
    env -i HOME="$HOME" USER="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
        XDG_CONFIG_HOME="$work/config" \
        "$bin" --config "$work/config/scry/config" --columns "${COLUMNS_WIDE:-100}" --rows 30 \
        --capture "$work/shots/$name.png" "$@" >/dev/null
    # Quality 86 keeps text crisp at a fifth of the PNG's size.
    case $format in
        webp) cwebp -quiet -q 86 -m 6 "$work/shots/$name.png" -o "$out/$name.webp" ;;
        png) cp "$work/shots/$name.png" "$out/$name.png" ;;
    esac
    echo "wrote $out/$name.$format"
}

# The window: an agent at work beside its tests, three more tabs in the
# sidebar, and the changes panel lighting what the agent writes.
shot window --split right --tabs 3 --changes --capture-after 12
# The tab's activity card, in words.
shot activity --split right --tabs 3 --capture-after 12 --capture-activity
# The dashboard: history, the changes map and the rest of the panel, wide.
shot dashboard --split right --tabs 3 --dashboard --capture-after 12
# A Markdown file the agent changed, open in the editor, formatted.
# Just the agent, so the file has room. (Set and unset rather than prefix
# the call: sh keeps a prefix assignment to a function after it returns.)
ROLES=agent COLUMNS_WIDE=120
shot editor --changes --capture-after 12 --capture-open "$root/ferry/README.md"
unset ROLES COLUMNS_WIDE

/usr/bin/python3 -I "$here/page-sizes.py" "$work/shots" "$repo/site/public"
