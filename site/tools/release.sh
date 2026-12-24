#!/bin/sh
# Puts a release's download into the built site:
#
#   sh tools/release.sh v0.1.0-beta.4 dist
#
# The four files are attached to that GitHub release (scripts/appcast.sh wrote
# them), so no zip is ever committed here. The feed and the installer each
# name the zip they are for, and nothing goes up unless all three agree: an
# app offered a download that is missing or another release's refuses it.
# The disk image stays on GitHub, where the download button leads.
set -eu
cd "$(dirname "$0")/.."
. ./site.env
tag="${1:?usage: tools/release.sh <release tag> <built site>}"
dist="${2:?usage: tools/release.sh <release tag> <built site>}"
zip="Scry-${tag#v}.zip"
fail() { echo "release $tag: $*" >&2; exit 1; }

# Kept between builds: `wrangler dev` builds again at every edit.
files=".release/$tag"
if [ ! -f "$files/complete" ]; then
  rm -rf "$files"
  mkdir -p "$files"
  for name in "$zip" "${zip%.zip}.sha256" appcast.xml install.sh; do
    gh release download "$tag" --repo "$APP_REPO" --pattern "$name" --dir "$files" ||
      fail "$name could not be downloaded from it."
  done
fi

if command -v sha256sum >/dev/null; then sum=$(sha256sum "$files/$zip"); else sum=$(shasum -a 256 "$files/$zip"); fi
sum=${sum%% *}
grep -q "^$sum  $zip\$" "$files/${zip%.zip}.sha256" || fail "the zip is not the one its .sha256 names."
grep -qx "SHA256=\"$sum\"" "$files/install.sh" || fail "install.sh is for another zip."
grep -qx "URL=\"$SITE/download/$zip\"" "$files/install.sh" || fail "install.sh downloads from somewhere else."
grep -q "url=\"$SITE/download/$zip\"" "$files/appcast.xml" || fail "appcast.xml offers something else."
grep -q "sparkle:edSignature=" "$files/appcast.xml" || fail "appcast.xml is not signed."
grep -q "  ${zip%.zip}.dmg\$" "$files/${zip%.zip}.sha256" || fail "its .sha256 names no disk image to download."
gh release view "$tag" --repo "$APP_REPO" --json assets --jq '.assets[].name' | grep -qx "${zip%.zip}.dmg" ||
  fail "${zip%.zip}.dmg is not attached to it, and the download button leads there."
touch "$files/complete"

mkdir -p "$dist/download"
cp "$files/$zip" "$files/${zip%.zip}.sha256" "$dist/download/"
cp "$files/appcast.xml" "$files/install.sh" "$dist/"
echo "serving $zip from release $tag"
