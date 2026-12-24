#!/usr/bin/env bash
# One-command setup: pinned Zig, pinned ghostty checkout, libghostty-vt build,
# and the pinned Sparkle.
# Idempotent -- re-run it after changing any pin in scripts/versions.sh.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$repo_root/scripts/zig-toolchain.sh" >/dev/null
"$repo_root/scripts/fetch-ghostty.sh"
"$repo_root/scripts/build-ghostty-vt.sh"
"$repo_root/scripts/fetch-sparkle.sh"

echo
echo "Ready. Next:"
echo "  swift build              # build the Swift side"
echo "  swift run ttyvt-dump     # render-state smoke test"
