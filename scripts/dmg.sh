#!/usr/bin/env bash
# Puts an app in a disk image that opens on a window to drag it from:
#
#   scripts/dmg.sh build/Scry.app build/Scry-0.1.0.dmg
#
# scripts/release.sh runs it on the app it has notarized, with
# SCRY_SIGN_IDENTITY and SCRY_NOTARY_PROFILE set as it describes. The image is
# then signed, notarized and stapled as well: the app's own ticket is inside
# it, where macOS does not look before it opens the image.
set -euo pipefail

app="${1:?usage: scripts/dmg.sh <app> <image to write>}"
dmg="${2:?usage: scripts/dmg.sh <app> <image to write>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
identity="${SCRY_SIGN_IDENTITY:-}"
profile="${SCRY_NOTARY_PROFILE:-}"
if [[ -n "$profile" && -z "$identity" ]]; then
    echo "notarizing needs a Developer ID signature: set SCRY_SIGN_IDENTITY too" >&2
    exit 2
fi
codesign --verify --deep --strict "$app"
name="$(basename "$app" .app)"

work="$(mktemp -d)"
volume="$work/volume"
clean_up() {
    if mount | grep -Fq " on $(cd "$work" && pwd -P)/volume "; then hdiutil detach -quiet -force "$volume" || true; fi
    rm -rf "$work"
}
trap clean_up EXIT

mkdir "$work/files" "$volume"
ditto "$app" "$work/files/$name.app"
ln -s /Applications "$work/files/Applications"
cp "$app/Contents/Resources/AppIcon.icns" "$work/files/.VolumeIcon.icns"
# One file with both resolutions, so the arrow is sharp on every display.
export PYTHONDONTWRITEBYTECODE=1
python3 "$root/scripts/app/dmg_window.py" picture 1 "$work/picture.png"
python3 "$root/scripts/app/dmg_window.py" picture 2 "$work/picture@2x.png"
tiffutil -cathidpicheck "$work/picture.png" "$work/picture@2x.png" -out "$work/files/.background.tiff" 2>/dev/null

# Written to first, because the window's layout names the picture by where it
# is on this volume, then packed read-only.
hdiutil create -quiet -srcfolder "$work/files" -volname "$name" -fs HFS+ -format UDRW "$work/draft.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$volume" "$work/draft.dmg"
python3 "$root/scripts/app/dmg_window.py" layout "$volume" "$volume/.background.tiff" "$name.app"
# The bit that says the volume has an icon of its own.
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$volume"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
hdiutil detach -quiet "$volume"
rm -f "$dmg"
hdiutil convert -quiet "$work/draft.dmg" -format ULMO -o "$dmg"

if [[ -n "$identity" ]]; then codesign --force --timestamp --sign "$identity" "$dmg"; fi
if [[ -n "$profile" ]]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi
echo "wrote $dmg"
