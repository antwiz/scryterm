# The scripted demo, for shoot.sh and video.sh to source: seeds two
# invented repositories under ~/Projects (ferry, atlas-api), and runs Scry
# with a config whose `command` is scripts/demo/pane.py, so each pane plays
# a part and no real shell, prompt or directory is ever shown. The
# repositories are removed when the sourcing script exits, and it refuses
# to start if either already exists.
#
# The repositories live in the home folder because the chrome shows a
# path inside it as `~/…`, and anywhere else as the full path.
#
# Sets: here, repo, root, bin, work. Provides: demo_start, run_scry.
#   NO_BUILD=1   uses build/Scry.app as it is; otherwise it is rebuilt first,
#                so nothing shows an old build
#   ROLES        what each pane plays (pane.py); COLUMNS_WIDE, the width

here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
root="$HOME/Projects"
app="$repo/build/Scry.app"
bin="$app/Contents/MacOS/scry"

demo_start() {
    for name in ferry atlas-api; do
        if [ -e "$root/$name" ]; then
            echo "$(basename "$0"): $root/$name exists; move it aside first" >&2
            exit 1
        fi
    done
    if [ -z "${NO_BUILD:-}" ] || [ ! -x "$bin" ]; then
        "$repo/scripts/bundle-app.sh" >/dev/null
    fi
    mkdir -p "$root"
    work=$(mktemp -d "${TMPDIR:-/tmp}/scry-demo.XXXXXX")
    trap 'rm -rf "$root/ferry" "$root/atlas-api" "$work"' EXIT INT TERM
    # The demo's own config folder: nothing of the user's settings, session
    # or jobs is read or written.
    mkdir -p "$work/config/scry"
}

# The appearance is pinned, or the pictures would turn light with the Mac
# they are taken on.
#
# Runs Scry on freshly seeded repositories, so the agent's writes land as
# new changes while the panel watches, from a scrubbed environment, as
# Finder would start it. Arguments go to scry.
run_scry() {
    rm -rf "$root/ferry" "$root/atlas-api"
    /usr/bin/python3 -I "$here/seed.py" "$root" >/dev/null
    cat > "$work/config/scry/config" <<EOF
command = /usr/bin/python3 -I '$here/pane.py' '$root' '${ROLES:-tests,agent,waiting,finished,server}'
sprites = false
appearance = dark
EOF
    # Started inside the demo's repository: until a pane has said where it is,
    # the side panel shows the folder the app was started from.
    (cd "$root/ferry" && env -i HOME="$HOME" USER="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
        XDG_CONFIG_HOME="$work/config" \
        "$bin" --config "$work/config/scry/config" --columns "${COLUMNS_WIDE:-100}" --rows 30 "$@" >/dev/null)
}
