#!/usr/bin/env bash
# Downloads the pinned Zig toolchain into .toolchain/ and prints its path.
#
# We pin rather than use a system/brew Zig so that a `brew upgrade` can never
# silently break the libghostty-vt build, and so CI and every dev machine
# compile with the identical compiler.
#
# Usage:  ZIG="$(scripts/zig-toolchain.sh)"
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=versions.sh
source "$repo_root/scripts/versions.sh"

case "$(uname -s)" in
  Darwin) os="macos" ;;
  Linux)  os="linux" ;;
  *) echo "unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac

case "$(uname -m)" in
  arm64|aarch64) arch="aarch64" ;;
  x86_64)        arch="x86_64" ;;
  *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
esac

slug="zig-${arch}-${os}-${ZIG_VERSION}"
dest="$repo_root/.toolchain/$slug"
zig_bin="$dest/zig"

if [[ -x "$zig_bin" ]]; then
  echo "$zig_bin"
  exit 0
fi

checksum_var="ZIG_SHA256_${arch}_${os}"
expected="${!checksum_var:-}"
if [[ -z "$expected" ]]; then
  echo "no pinned checksum for ${arch}-${os}; add $checksum_var to scripts/versions.sh" >&2
  exit 1
fi

tarball="$slug.tar.xz"
url="https://ziglang.org/download/${ZIG_VERSION}/${tarball}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "==> downloading $url" >&2
curl -fL --retry 3 --progress-bar -o "$tmp/$tarball" "$url"

echo "==> verifying sha256" >&2
actual="$(shasum -a 256 "$tmp/$tarball" | awk '{print $1}')"
if [[ "$actual" != "$expected" ]]; then
  echo "checksum mismatch for $tarball" >&2
  echo "  expected: $expected" >&2
  echo "  actual:   $actual" >&2
  exit 1
fi

echo "==> extracting to .toolchain/$slug" >&2
mkdir -p "$repo_root/.toolchain"
tar -xJf "$tmp/$tarball" -C "$tmp"
rm -rf "$dest"
mv "$tmp/$slug" "$dest"

"$zig_bin" version >/dev/null
echo "$zig_bin"
