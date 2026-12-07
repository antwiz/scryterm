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
want_stamp="$GHOSTTY_COMMIT|$GHOSTTY_VT_VERSION|$optimize|$vt_features|$ZIG_VERSION"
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
  # Opt-in since libghostty-vt 1.0: it needs xcodebuild, which a packager of
  # the plain libraries does not have.
  -Demit-xcframework=true
  # A shallow fetch has no tags, so git alone would call this release a "-dev".
  -Dlib-version-string="$GHOSTTY_VT_VERSION"
  -Doptimize="$optimize"
)
[[ -n "$vt_features" ]] && args+=(-Dvt-features="$vt_features")

# Packages come from scripts/fetch-zig-deps.sh rather than the build's own
# fetcher; that script says why. --system makes the build use only those.
"$repo_root/scripts/fetch-zig-deps.sh"
deps="$repo_root/.toolchain/zig-deps"
export ZIG_GLOBAL_CACHE_DIR="$repo_root/.toolchain/zig-cache"
args+=(--system "$deps")

# Nothing from the last build may survive into this one. Zig only adds to its
# prefix, so a build that stops emitting the XCFramework leaves the old one in
# place, and publishing that would ship the previous library under the new
# stamp -- which is what moving to 1.0 did before this line existed.
rm -rf "$out/lib" "$out/include" "$out/share" "$framework" "$stamp"

echo "==> building libghostty-vt ($optimize) -> vendor/artifacts/lib" >&2
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
# A lazy dependency is only known once the build asks for it, so a build that
# names one gets it fetched and runs again. Bounded, so a package that never
# resolves cannot loop forever.
for attempt in 1 2 3 4 5 6 7 8; do
  if ( cd "$src" && "$ZIG" "${args[@]}" ) 2>&1 | tee "$log" >&2; then
    break
  fi
  missing="$(grep -o 'lazy dependency package not found: [^[:space:]]*' "$log" \
    | sed 's|.*/||' | sort -u)"
  if [[ -z "$missing" || "$attempt" == 8 ]]; then
    echo "libghostty-vt build failed" >&2
    exit 1
  fi
  "$repo_root/scripts/fetch-zig-deps.sh" $missing
done

if [[ ! -d "$zig_framework" ]]; then
  echo "build finished but $zig_framework is missing" >&2
  echo "is xcodebuild on PATH? it is required to package the XCFramework" >&2
  exit 1
fi

cp -R "$zig_framework" "$framework"

printf '%s' "$want_stamp" > "$stamp"
echo "==> built $framework" >&2
