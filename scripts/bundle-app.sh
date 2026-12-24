#!/usr/bin/env bash
# Builds the app: a release scry, the themes it ships with and its icon, in
# build/Scry.app. With --install, moves it to ~/Applications, where
# Launchpad finds it.
#
#   scripts/bundle-app.sh
#   scripts/bundle-app.sh --install
#
# Signed ad hoc, which is enough to run on the Mac that built it. A build for
# anyone else comes from scripts/release.sh, which signs and notarizes this one.
set -euo pipefail

# The name is here and nowhere else. The identifier is what macOS files this
# app's permissions under, so changing it asks for all of them again.
NAME="Scry"
IDENTIFIER="com.anantjoshi.scry"
VERSION="0.1.0"

root="$(cd "$(dirname "$0")/.." && pwd)"
app="$root/build/$NAME.app"
contents="$app/Contents"

install=false
case "${1:-}" in
    "") ;;
    --install) install=true ;;
    *) echo "usage: $0 [--install]" >&2; exit 2 ;;
esac

cd "$root"
swift build -c release --product scry
swift build -c release --product scry-ctl

rm -rf "$app"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
bin="$(swift build -c release --show-bin-path)"
cp "$bin/scry" "$contents/MacOS/scry"
# Beside the app, where its panes find it on PATH.
cp "$bin/scry-ctl" "$contents/MacOS/scry-ctl"
# Sparkle, without the services that only a sandboxed app needs. The linker's
# search path is for a build folder, where the framework is beside the binary.
framework="$contents/Frameworks/Sparkle.framework"
ditto vendor/sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$framework"
rm -rf "$framework/XPCServices" "$framework/Versions/B/XPCServices"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$contents/MacOS/scry" 2>/dev/null
# Sprites and ornaments resolve against the theme that names them, so the
# folder goes whole.
cp -R themes "$contents/Resources/themes"
cp -R shell-integration "$contents/Resources/shell-integration"
# The licenses travel with the binary: libghostty-vt and what it links are in it.
cp LICENSE THIRD_PARTY_NOTICES.txt "$contents/Resources/"
# The sidebar's "What's new" card reads the changelog itself, so a release
# updates the one file.
cp CHANGELOG.md "$contents/Resources/"

build="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
sed -e "s/__NAME__/$NAME/g" -e "s/__IDENTIFIER__/$IDENTIFIER/g" \
    -e "s/__VERSION__/$VERSION/g" -e "s/__BUILD__/$build/g" \
    scripts/app/Info.plist > "$contents/Info.plist"
# Where to look for updates, and the key they must be signed with. Only
# scripts/release.sh gives them: a build from a checkout must not offer to
# replace itself with a release.
if [[ -n "${SCRY_FEED_URL:-}" && -n "${SCRY_FEED_KEY:-}" ]]; then
    plutil -insert SUFeedURL -string "$SCRY_FEED_URL" "$contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$SCRY_FEED_KEY" "$contents/Info.plist"
fi
plutil -lint -s "$contents/Info.plist"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# The night's is the app's own; DockIcon.swift shows the day's.
for name in AppIcon AppIconDay; do
    PYTHONDONTWRITEBYTECODE=1 python3 scripts/app/icon.py $([[ $name == AppIconDay ]] && echo --day) "$work/icon.png"
    iconset="$work/$name.iconset"
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$work/icon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$work/icon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$contents/Resources/$name.icns"
done

# Last: a signature covers everything above, and a change after it invalidates it.
codesign --force --sign - --timestamp=none "$framework"
codesign --force --sign - --timestamp=none "$app"
echo "built $app"

if "$install"; then
    target="$HOME/Applications"
    mkdir -p "$target"
    rm -rf "${target:?}/$NAME.app"
    # Moved, not copied: Spotlight would find both, and either could open.
    mv "$app" "$target/$NAME.app"
    echo "installed $target/$NAME.app"
fi
