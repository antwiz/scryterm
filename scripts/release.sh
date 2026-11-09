#!/usr/bin/env bash
# Builds a release of Spritty to hand to other people: build/Spritty-<version>.zip.
#
#   scripts/release.sh
#   SPRITTY_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   SPRITTY_NOTARY_PROFILE=spritty scripts/release.sh
#
# Another Mac's Gatekeeper opens only an app signed with a Developer ID and
# notarized by Apple. SPRITTY_SIGN_IDENTITY names the certificate in your
# keychain (`security find-identity -v -p codesigning` lists them), and
# SPRITTY_NOTARY_PROFILE a notarytool profile saved once with
#   xcrun notarytool store-credentials spritty --apple-id … --team-id …
# Without them the zip is signed ad hoc and runs only where it was built.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

name="$(sed -n 's/^NAME="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
version="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
app="build/$name.app"
zip="build/$name-$version.zip"
identity="${SPRITTY_SIGN_IDENTITY:-}"
profile="${SPRITTY_NOTARY_PROFILE:-}"

if [[ -n "$profile" && -z "$identity" ]]; then
    echo "notarizing needs a Developer ID signature: set SPRITTY_SIGN_IDENTITY too" >&2
    exit 2
fi
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "warning: the working tree has uncommitted changes; this release will not match a commit" >&2
fi

scripts/bundle-app.sh

if [[ -n "$identity" ]]; then
    # Inside out: a signature covers what it contains, so the helper is
    # signed before the app that holds it. The hardened runtime and a secure
    # timestamp are what notarization requires.
    sign=(codesign --force --timestamp --options runtime --sign "$identity")
    "${sign[@]}" "$app/Contents/MacOS/spritty-ctl"
    "${sign[@]}" --entitlements scripts/app/Spritty.entitlements "$app"
    codesign --verify --strict --deep "$app"
else
    echo "warning: no SPRITTY_SIGN_IDENTITY; signed ad hoc, so other Macs will refuse to open it" >&2
fi

rm -f "$zip"
# ditto, not zip: it keeps the extended attributes and symlinks a bundle needs.
ditto -c -k --keepParent "$app" "$zip"

if [[ -n "$profile" ]]; then
    xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait
    # Stapling puts the ticket in the app, so it opens offline; the zip is
    # made again to carry the stapled app.
    xcrun stapler staple "$app"
    rm -f "$zip"
    ditto -c -k --keepParent "$app" "$zip"
    spctl --assess --type execute --verbose "$app"
fi

shasum -a 256 "$zip"
echo "released $zip"
