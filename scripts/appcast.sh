#!/usr/bin/env bash
# Writes the update feed for a release: build/update/appcast.xml, signed, and
# beside it the zip under its release's name. Installed copies of Scry read
# the feed to learn there is something newer.
#
#   scripts/appcast.sh v0.1.0-beta.4 [notes.md]
#
# Run it on the zip scripts/release.sh made. Then, in this order, so nobody is
# offered a download that is not there yet: upload the zip to that GitHub
# release, and put the feed at site/public/appcast.xml and deploy the site.
# The feed is signed as a whole: edit it by hand and every copy refuses it.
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
[[ -f "$zip" ]] || { echo "no $zip: run scripts/release.sh first" >&2; exit 1; }
prefix="${SCRY_UPDATE_DOWNLOAD_URL:-https://github.com/$APP_REPO/releases/download/$tag}"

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
echo "wrote $out/appcast.xml for $prefix/$name-${tag#v}.zip"
