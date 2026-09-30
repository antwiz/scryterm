#!/usr/bin/env bash
# Fetches the pinned ghostty checkout into vendor/ghostty.
#
# vendor/ghostty is a read-only, gitignored dependency, not a submodule: we
# consume libghostty-vt's public C API unmodified and own our renderer, so
# there is nothing to fork. The pin lives in scripts/versions.sh.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=versions.sh
source "$repo_root/scripts/versions.sh"

dest="$repo_root/vendor/ghostty"

if [[ -d "$dest/.git" ]]; then
  current="$(git -C "$dest" rev-parse HEAD 2>/dev/null || echo none)"
  if [[ "$current" == "$GHOSTTY_COMMIT" ]]; then
    echo "==> vendor/ghostty already at ${GHOSTTY_COMMIT:0:12}" >&2
    exit 0
  fi
  echo "==> vendor/ghostty at ${current:0:12}, want ${GHOSTTY_COMMIT:0:12}" >&2
else
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "$GHOSTTY_REPO"
fi

git -C "$dest" remote set-url origin "$GHOSTTY_REPO"

echo "==> fetching ghostty ${GHOSTTY_COMMIT:0:12} ($GHOSTTY_DESCRIBE)" >&2
git -C "$dest" fetch --depth 1 origin "$GHOSTTY_COMMIT"
git -C "$dest" checkout -q --detach FETCH_HEAD

echo "==> vendor/ghostty at $(git -C "$dest" rev-parse HEAD)" >&2
