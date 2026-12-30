#!/usr/bin/env bash
# Builds a release of Scry to hand to other people: build/Scry-<version>.zip,
# which updates and the install script use, and the .dmg people download.
#
#   scripts/release.sh
#   SCRY_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   SCRY_NOTARY_PROFILE=scry scripts/release.sh
#
# Another Mac's Gatekeeper opens only an app signed with a Developer ID and
# notarized by Apple. SCRY_SIGN_IDENTITY names the certificate in your
# keychain (`security find-identity -v -p codesigning` lists them), and
# SCRY_NOTARY_PROFILE a notarytool profile saved once with
#   xcrun notarytool store-credentials scry --apple-id … --team-id …
# Without them both are signed ad hoc and run only where they were built.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

name="$(sed -n 's/^NAME="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
version="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/bundle-app.sh)"
app="build/$name.app"
zip="build/$name-$version.zip"
dmg="build/$name-$version.dmg"
identity="${SCRY_SIGN_IDENTITY:-}"
profile="${SCRY_NOTARY_PROFILE:-}"

if [[ -n "$profile" && -z "$identity" ]]; then
    echo "notarizing needs a Developer ID signature: set SCRY_SIGN_IDENTITY too" >&2
    exit 2
fi
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "warning: the working tree has uncommitted changes; this release will not match a commit" >&2
fi

# A signed release updates itself; an ad hoc one is for this Mac.
if [[ -n "$identity" ]]; then
    # shellcheck source=app/updates.sh
    source scripts/app/updates.sh
    if [[ -z "$UPDATE_PUBLIC_KEY" ]]; then
        echo "no update key: scripts/app/updates.sh says how to make one" >&2
        exit 2
    fi
    export SCRY_FEED_URL="$UPDATE_FEED_URL" SCRY_FEED_KEY="$UPDATE_PUBLIC_KEY"
fi
scripts/bundle-app.sh

if [[ -n "$identity" ]]; then
    # Inside out: a signature covers what it contains, so Sparkle's helpers,
    # then its framework and ours are signed before the app that holds them. The hardened runtime and a secure
    # timestamp are what notarization requires.
    sign=(codesign --force --timestamp --options runtime --sign "$identity")
    sparkle="$app/Contents/Frameworks/Sparkle.framework"
    "${sign[@]}" "$sparkle/Versions/B/Autoupdate"
    "${sign[@]}" "$sparkle/Versions/B/Updater.app"
    "${sign[@]}" "$sparkle"
    "${sign[@]}" "$app/Contents/MacOS/scry-ctl"
    "${sign[@]}" --entitlements scripts/app/Scry.entitlements "$app"
    codesign --verify --strict --deep "$app"
else
    echo "warning: no SCRY_SIGN_IDENTITY; signed ad hoc, so other Macs will refuse to open it" >&2
fi

rm -f "$zip" "$dmg"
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

scripts/dmg.sh "$app" "$dmg"

shasum -a 256 "$zip" "$dmg"
echo "released $zip and $dmg"
