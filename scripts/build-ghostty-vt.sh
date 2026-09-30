#!/usr/bin/env bash
# Builds libghostty-vt from vendor/ghostty into an XCFramework that Swift PM
# consumes as a binaryTarget.
#
# The XCFramework carries a macOS universal slice (arm64 + x86_64) and, when
# the SDKs are installed, iOS device + simulator slices. ghostty's build also
# generates the Swift module map for us, exposing the C API as `GhosttyVt`:
#
#     module GhosttyVt { umbrella header "ghostty/vt.h" export * }
#
# All vt features are left enabled (the default). To trim the binary later,
# pass e.g. -Dvt-features=-all,+render-state,+input_encode via VT_FEATURES.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=versions.sh
source "$repo_root/scripts/versions.sh"

src="$repo_root/vendor/ghostty"
out="$repo_root/vendor/artifacts"
zig_framework="$out/lib/ghostty-vt.xcframework"
# Swift PM requires a binaryTarget's name to match its artifact basename, and
# ghostty's generated module map declares `module GhosttyVt`. Republish under
# that name so the target, the artifact, and the Swift module all agree.
framework="$out/GhosttyVt.xcframework"
stamp="$out/.build-stamp"
optimize="${OPTIMIZE:-ReleaseFast}"
vt_features="${VT_FEATURES:-}"

if [[ ! -f "$src/build.zig" ]]; then
  echo "vendor/ghostty is missing; run scripts/fetch-ghostty.sh first" >&2
  exit 1
fi

# Rebuild only when the pin, the optimize mode, or the feature set changes.
want_stamp="$GHOSTTY_COMMIT|$optimize|$vt_features|$ZIG_VERSION"
if [[ -d "$framework" && -f "$stamp" && "$(cat "$stamp")" == "$want_stamp" ]]; then
  echo "==> ghostty-vt.xcframework is up to date" >&2
  exit 0
fi

ZIG="${ZIG:-$("$repo_root/scripts/zig-toolchain.sh")}"
echo "==> zig $("$ZIG" version) at $ZIG" >&2

args=(
  build
  --prefix "$out"
  -Demit-lib-vt=true
  -Doptimize="$optimize"
)
[[ -n "$vt_features" ]] && args+=(-Dvt-features="$vt_features")

echo "==> building libghostty-vt ($optimize) -> vendor/artifacts/lib" >&2
( cd "$src" && "$ZIG" "${args[@]}" )

if [[ ! -d "$zig_framework" ]]; then
  echo "build finished but $zig_framework is missing" >&2
  echo "is xcodebuild on PATH? it is required to package the XCFramework" >&2
  exit 1
fi

rm -rf "$framework"
cp -R "$zig_framework" "$framework"

printf '%s' "$want_stamp" > "$stamp"
echo "==> built $framework" >&2
