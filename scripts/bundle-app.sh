#!/usr/bin/env bash
# Builds the app: a release scry, the themes it ships with and its icon, in
# build/Scry.app. With --install, moves it to ~/Applications, where
# Launchpad finds it.
#
#   scripts/bundle-app.sh
#   scripts/bundle-app.sh --install
#
# With --nightly it is Scry Nightly instead: an app with its own name, icon,
# settings and session, to run beside the Scry you use (BuildChannel.swift).
# scripts/nightly.sh is the way to make one.
#
# Signed ad hoc, which is enough to run on the Mac that built it. A build for
# anyone else comes from scripts/release.sh, which signs and notarizes this one.
set -euo pipefail

# The name is here and nowhere else. The identifier is what macOS files this
# app's permissions under, so changing it asks for all of them again.
NAME="Scry"
IDENTIFIER="com.anantjoshi.scry"
VERSION="0.1.1"

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

install=false
nightly=false
for argument in "$@"; do
    case "$argument" in
        --install) install=true ;;
        --nightly) nightly=true ;;
        *) echo "usage: $0 [--nightly] [--install]" >&2; exit 2 ;;
    esac
done

name="$NAME"
identifier="$IDENTIFIER"
version="$VERSION"
commit=""
if "$nightly"; then
    name="$NAME Nightly"
    identifier="$IDENTIFIER.nightly"
    # Which code it is, for the About panel and a bug report. One with
    # uncommitted changes is no commit's, and nightly.sh must not take it
    # for one.
    version="$VERSION-nightly+$(git rev-parse --short HEAD)"
    if [[ -z "$(git status --porcelain)" ]]; then
        commit="$(git rev-parse HEAD)"
    else
        version="$version.modified"
    fi
fi
app="$root/build/$name.app"
contents="$app/Contents"
target="$HOME/Applications"

# Said before the build rather than after it. An app replaced while it runs
# loses the themes and scripts it has yet to read.
if "$install" && "$nightly" && pgrep -qf "$target/$name.app/Contents/MacOS/scry"; then
    echo "$name is running; quit it, then run this again" >&2
    exit 1
fi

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
sed -e "s/__NAME__/$name/g" -e "s/__IDENTIFIER__/$identifier/g" \
    -e "s/__VERSION__/$version/g" -e "s/__BUILD__/$build/g" \
    scripts/app/Info.plist > "$contents/Info.plist"
if "$nightly"; then
    plutil -insert ScryChannel -string nightly "$contents/Info.plist"
    [[ -z "$commit" ]] || plutil -insert ScryCommit -string "$commit" "$contents/Info.plist"
fi
# Where to look for updates, and the key they must be signed with. Only
# scripts/release.sh gives them: a build from a checkout must not offer to
# replace itself with a release.
if ! "$nightly" && [[ -n "${SCRY_FEED_URL:-}" && -n "${SCRY_FEED_KEY:-}" ]]; then
    plutil -insert SUFeedURL -string "$SCRY_FEED_URL" "$contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$SCRY_FEED_KEY" "$contents/Info.plist"
fi
plutil -lint -s "$contents/Info.plist"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# The night's is the app's own; DockIcon.swift shows the day's.
for icon in AppIcon AppIconDay; do
    PYTHONDONTWRITEBYTECODE=1 python3 scripts/app/icon.py \
        $([[ $icon == AppIconDay ]] && echo --day) $("$nightly" && echo --nightly) "$work/icon.png"
    iconset="$work/$icon.iconset"
    mkdir "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$work/icon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$work/icon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$contents/Resources/$icon.icns"
done

# Last: a signature covers everything above, and a change after it invalidates it.
codesign --force --sign - --timestamp=none "$framework"
codesign --force --sign - --timestamp=none "$app"
echo "built $app"

if "$install"; then
    mkdir -p "$target"
    rm -rf "${target:?}/$name.app"
    # Moved, not copied: Spotlight would find both, and either could open.
    mv "$app" "$target/$name.app"
    echo "installed $target/$name.app"
fi
