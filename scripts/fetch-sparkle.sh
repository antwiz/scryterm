#!/usr/bin/env bash
# Fetches the pinned Sparkle release into vendor/sparkle: the framework the app
# links, its license, and in bin/ the tools that sign an update.
#
# A checked download rather than a Swift package dependency, so its pin is in
# scripts/versions.sh with the others and `swift build` never needs the network.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=versions.sh
source "$repo_root/scripts/versions.sh"

dest="$repo_root/vendor/sparkle"
stamp="$dest/.version"

if [[ -f "$stamp" && "$(cat "$stamp")" == "$SPARKLE_SHA256" ]]; then
  echo "==> vendor/sparkle already at $SPARKLE_VERSION" >&2
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
archive="Sparkle-for-Swift-Package-Manager.zip"
url="https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/$archive"

echo "==> downloading $url" >&2
curl -fL --retry 3 --progress-bar -o "$tmp/$archive" "$url"
actual="$(shasum -a 256 "$tmp/$archive" | awk '{print $1}')"
if [[ "$actual" != "$SPARKLE_SHA256" ]]; then
  echo "checksum mismatch for $archive" >&2
  echo "  expected: $SPARKLE_SHA256" >&2
  echo "  actual:   $actual" >&2
  exit 1
fi

rm -rf "$dest"
mkdir -p "$dest"
# ditto, not unzip: a framework is symlinks, and its signature covers them.
ditto -x -k "$tmp/$archive" "$dest"
# Last, so a fetch cut short is fetched again.
echo "$SPARKLE_SHA256" > "$stamp"
echo "==> vendor/sparkle at $SPARKLE_VERSION" >&2
