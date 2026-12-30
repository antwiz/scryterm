#!/bin/sh
# Installs __NAME__ __VERSION__ on this Mac, or replaces an older copy:
#
#   curl -fsSL __SITE__/install.sh | sh
#
# It goes in /Applications, or in ~/Applications if you cannot write there.
# To put it somewhere else:
#
#   curl -fsSL __SITE__/install.sh | SCRY_INSTALL_DIR=~/Tools sh
#
# It never asks for a password, and changes nothing but the app.
set -eu

NAME="__NAME__"
VERSION="__VERSION__"
URL="__URL__"
SHA256="__SHA256__"
IDENTIFIER="__IDENTIFIER__"
TEAM="__TEAM__"
MACOS="__MACOS__"

fail() {
    echo "$NAME was not installed: $*" >&2
    exit 1
}

# The Info.plist value of an app, or nothing.
info() {
    /usr/bin/plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null || true
}

# Puts back a copy that was moved aside, if its replacement never arrived.
clean_up() {
    [ -n "$work" ] || return 0
    if [ -d "$work/old.app" ] && [ ! -e "$app" ]; then
        mv "$work/old.app" "$app" || { echo "your old copy is at $work/old.app" >&2; return 0; }
    fi
    rm -rf "$work"
}

# Everything is in functions, and main is called on the last line, so a script
# cut short on its way here does nothing.
main() {
    [ "$(uname -s)" = Darwin ] || fail "it runs only on a Mac."
    # Not uname -m, which says x86_64 in a shell running under Rosetta.
    [ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] ||
        fail "it needs a Mac with Apple silicon."
    macos="$(/usr/bin/sw_vers -productVersion)"
    [ "${macos%%.*}" -ge "${MACOS%%.*}" ] || fail "it needs macOS ${MACOS%%.*} or later, and this is $macos."

    # Where a copy already is, so there are never two.
    home_apps="$HOME/Applications"
    if [ -n "${SCRY_INSTALL_DIR:-}" ]; then
        folder="$SCRY_INSTALL_DIR"
    elif [ -d "/Applications/$NAME.app" ]; then
        folder=/Applications
    elif [ -d "$home_apps/$NAME.app" ] || [ ! -w /Applications ]; then
        folder="$home_apps"
    else
        folder=/Applications
    fi
    mkdir -p "$folder" 2>/dev/null || fail "$folder could not be made."
    folder="$(cd "$folder" && pwd -P)"
    [ -w "$folder" ] || fail "you cannot write to $folder. Set SCRY_INSTALL_DIR to a folder you can."
    app="$folder/$NAME.app"

    if [ -e "$app" ] && [ "$(info "$app" CFBundleIdentifier)" != "$IDENTIFIER" ]; then
        fail "$app is a different app."
    fi
    check_not_running

    # Beside the app, so putting it in place is a rename and never half a copy.
    work=""
    trap clean_up EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    work="$(mktemp -d "$folder/.scry-install.XXXXXX")"

    echo "Downloading $NAME $VERSION..."
    curl -fL --progress-bar --retry 2 -o "$work/app.zip" "$URL" || fail "the download failed."
    [ "$(/usr/bin/shasum -a 256 "$work/app.zip" | cut -d ' ' -f 1)" = "$SHA256" ] ||
        fail "the download is damaged or not the one this script was made for. Try again."
    /usr/bin/ditto -x -k "$work/app.zip" "$work/new" || fail "the download could not be unpacked."
    new="$work/new/$NAME.app"

    # macOS checks an app a browser downloaded when it is first opened, and not
    # one that came through curl. So check here what it would have.
    /usr/bin/codesign --verify --deep --strict -R "=identifier \"$IDENTIFIER\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\" and notarized" "$new" 2>/dev/null ||
        fail "its signature is not the one it should have."

    old_build="$(info "$app" CFBundleVersion)"
    new_build="$(info "$new" CFBundleVersion)"
    case "$old_build" in
        "" | *[!0-9]*) ;;
        *) [ "$old_build" -le "$new_build" ] || fail "the copy in $folder is newer (build $old_build, and this is $new_build)." ;;
    esac

    # Again: the download took a while.
    check_not_running
    if [ -e "$app" ]; then
        mv "$app" "$work/old.app" 2>/dev/null ||
            fail "macOS would not let the old copy be replaced. Allow your terminal under System Settings > Privacy & Security > App Management, or move $app to the Trash, and try again."
    fi
    mv "$new" "$app" || fail "it could not be moved to $folder."

    echo "Installed $NAME $VERSION in $folder."
    echo "To open it: open \"$app\""
}

check_not_running() {
    if ps -axo comm= | grep -Fxq "$app/Contents/MacOS/scry"; then
        fail "it is running. Quit it and try again from another terminal, or choose $NAME > Check for Updates."
    fi
}

main
