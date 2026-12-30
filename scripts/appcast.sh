#!/usr/bin/env bash
# Writes what a release puts on the website, in build/update: the zip under its
# release's name and its SHA-256, the signed feed installed copies of Scry read
# to learn there is something newer, install.sh, which installs that zip, and
# the disk image people download.
#
#   scripts/appcast.sh v0.1.0-beta.4 [notes.md]
#
# Run it on what scripts/release.sh made. Attach the five files to the
# GitHub release, then name that release in site/site.env: the site fetches
# them when it is built. The feed is signed as a whole: edit it by hand and
# every copy refuses it.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
# shellcheck source=app/updates.sh
source scripts/app/updates.sh
# shellcheck source=/dev/null
source site/site.env

tag="${1:?usage: scripts/appcast.sh <release tag> [notes.md]}"
notes="${2:-}"
[[ "$tag" =~ ^v[0-9A-Za-z.-]+$ ]] || { echo "a release tag looks like v0.1.0, not '$tag'" >&2; exit 2; }

name="$(sed -n 's/^NAME="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
version="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
zip="build/$name-$version.zip"
dmg="build/$name-$version.dmg"
for made in "$zip" "$dmg"; do
    [[ -f "$made" ]] || { echo "no $made: run scripts/release.sh first" >&2; exit 1; }
done
prefix="${SCRY_UPDATE_DOWNLOAD_URL:-$SITE/download}"

out="build/update"
rm -rf "$out"
mkdir -p "$out"
cp "$zip" "$out/$name-${tag#v}.zip"
if [[ -n "$notes" ]]; then cp "$notes" "$out/$name-${tag#v}.md"; fi

# A key file is for trying an update out; a release's key stays in the keychain.
key=(--account "$UPDATE_KEY_ACCOUNT")
if [[ -n "${SCRY_UPDATE_KEY_FILE:-}" ]]; then key=(--ed-key-file "$SCRY_UPDATE_KEY_FILE"); fi

# One version, whole: everyone moves to the newest, and a feed with no patches
# has nothing beside the zip to upload.
vendor/sparkle/bin/generate_appcast "${key[@]}" --maximum-versions 1 --maximum-deltas 0 \
    --embed-release-notes --download-url-prefix "$prefix/" --link "$SITE" -o "$out/appcast.xml" "$out"
rm -f "$out/$name-${tag#v}.md"
grep -q 'sparkle:edSignature' "$out/appcast.xml" || { echo "the update was not signed" >&2; exit 1; }

# Only now: generate_appcast takes every archive it finds for an update.
cp "$dmg" "$out/$name-${tag#v}.dmg"
(cd "$out" && shasum -a 256 "$name-${tag#v}.zip" "$name-${tag#v}.dmg" > "$name-${tag#v}.sha256")

# The installer names one zip by its hash and the signature it must carry, all
# read from the zip itself, so neither can be left at the last release's.
unpacked="$(mktemp -d)"
trap 'rm -rf "$unpacked"' EXIT
ditto -x -k "$out/$name-${tag#v}.zip" "$unpacked"
app="$unpacked/$name.app"
team="$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if ! codesign --verify --deep --strict -R "=anchor apple generic and notarized" "$app" 2>/dev/null; then
    echo "$zip is not notarized, so install.sh would refuse it: no installer written" >&2
    exit 1
fi
sed -e "s|__NAME__|$name|g" \
    -e "s|__SITE__|$SITE|g" \
    -e "s|__VERSION__|${tag#v}|g" \
    -e "s|__URL__|$prefix/$name-${tag#v}.zip|g" \
    -e "s|__SHA256__|$(shasum -a 256 "$out/$name-${tag#v}.zip" | cut -d ' ' -f 1)|g" \
    -e "s|__IDENTIFIER__|$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")|g" \
    -e "s|__MACOS__|$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")|g" \
    -e "s|__TEAM__|$team|g" scripts/app/install.sh > "$out/install.sh"
if grep -n '__[A-Z0-9]*__' "$out/install.sh"; then echo "install.sh has a blank left in it" >&2; exit 1; fi
sh -n "$out/install.sh"
echo "wrote $out: the feed and the installer for $prefix/$name-${tag#v}.zip"
