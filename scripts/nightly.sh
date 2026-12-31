#!/usr/bin/env bash
# Builds Scry Nightly and installs it in ~/Applications, beside the Scry you
# use. It is for this Mac: what goes to other people is a release.
#
#   scripts/nightly.sh                  # the newest main on GitHub
#   scripts/nightly.sh --here           # this checkout, uncommitted changes too
#   scripts/nightly.sh --ref <branch>   # another branch or commit
#   scripts/nightly.sh --force          # even if it is installed already
#
# All but --here build in a worktree of their own, build/nightly in the main
# checkout, so they touch no branch and none of your changes.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
installed="$HOME/Applications/Scry Nightly.app"

force=false
ref=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --here) exec "$root/scripts/bundle-app.sh" --nightly --install ;;
        --force) force=true; shift ;;
        --ref) ref="${2:?--ref needs a branch or a commit}"; shift 2 ;;
        *) echo "usage: $0 [--here | --ref <branch or commit>] [--force]" >&2; exit 2 ;;
    esac
done

if [[ -z "$ref" ]]; then
    git -C "$root" fetch --quiet origin main
    ref=FETCH_HEAD
fi
commit="$(git -C "$root" rev-parse --verify --quiet "$ref^{commit}")" || {
    echo "no branch or commit called $ref" >&2
    exit 2
}

have="$(plutil -extract ScryCommit raw "$installed/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$have" == "$commit" ]] && ! "$force"; then
    echo "Scry Nightly is already at ${commit:0:7}"
    exit 0
fi

# One tree, whichever worktree this runs from.
main="$(dirname "$(git -C "$root" rev-parse --path-format=absolute --git-common-dir)")"
tree="$main/build/nightly"
if [[ ! -e "$tree/.git" ]]; then
    # Forced, for a tree whose folder was deleted: git still lists it, and
    # refuses to make it again.
    git -C "$root" worktree add --quiet --force --detach "$tree" "$commit"
    # The toolchain and the libraries are gigabytes to fetch and minutes to
    # build. Cloned, they cost nothing, and bootstrap checks each against
    # this commit's pins.
    for part in .toolchain vendor/ghostty vendor/artifacts vendor/sparkle; do
        [[ -d "$main/$part" && ! -e "$tree/$part" ]] || continue
        mkdir -p "$(dirname "$tree/$part")"
        cp -Rc "$main/$part" "$tree/$part"
    done
else
    git -C "$tree" checkout --quiet --detach "$commit"
fi
if ! grep -q -- --nightly "$tree/scripts/bundle-app.sh"; then
    echo "${commit:0:7} is from before there were nightly builds" >&2
    exit 1
fi

echo "building Scry Nightly from ${commit:0:7}"
"$tree/scripts/bootstrap.sh" >/dev/null
# From clean: an incremental build can keep code compiled against an older
# layout, which crashes in ways that look like bugs in the newest change.
rm -rf "$tree/.build"
"$tree/scripts/bundle-app.sh" --nightly --install
