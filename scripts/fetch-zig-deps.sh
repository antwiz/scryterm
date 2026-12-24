#!/usr/bin/env bash
# Prepares ghostty's Zig package dependencies for an offline `zig build --system`.
#
#   scripts/fetch-zig-deps.sh            the required packages and everything they need
#   scripts/fetch-zig-deps.sh HASH...    those packages too (the build names lazy ones)
#
# Why not let `zig build` fetch them itself: under Zig 0.17.0 that fails in
# two ways we have hit. Its build-time fetcher cannot initialise TLS in some
# sandboxed environments. And a package it reads back from a cache that
# `zig fetch` filled arrives without its build.zig.zon -- the cached archive
# keeps the upstream tarball's top directory -- so every named package fails
# its hash check. ghostty's own packaging guidance is these same two steps:
# fetch each dependency with `zig fetch`, then build with `--system`.
#
# Every package is verified by `zig fetch` against the hash its manifest
# declares before anything is extracted.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$repo_root/scripts/versions.sh"

src="$repo_root/vendor/ghostty"
deps="$repo_root/.toolchain/zig-deps"
export ZIG_GLOBAL_CACHE_DIR="$repo_root/.toolchain/zig-cache"
ZIG="${ZIG:-$("$repo_root/scripts/zig-toolchain.sh")}"
mkdir -p "$deps" "$ZIG_GLOBAL_CACHE_DIR"

# Prints "url hash lazy" for each remote dependency declared in the given
# manifests. Path dependencies have no url and are skipped.
manifest_deps() {
  awk '
    /^[[:space:]]*\.[-A-Za-z0-9_@"]+ *= *\.\{/ { url = ""; hash = ""; lazy = 0 }
    /\.url *= *"/  { match($0, /"[^"]+"/); url = substr($0, RSTART + 1, RLENGTH - 2) }
    /\.hash *= *"/ { match($0, /"[^"]+"/); hash = substr($0, RSTART + 1, RLENGTH - 2) }
    /\.lazy *= *true/ { lazy = 1 }
    /^[[:space:]]*\},/ { if (url != "" && hash != "") print url, hash, lazy; url = ""; hash = "" }
  ' "$@"
}

# Every manifest a dependency could be declared in: ghostty's own, its local
# packages', and those of every package extracted so far.
manifests() {
  ls "$src/build.zig.zon" "$src"/pkg/*/build.zig.zon "$deps"/*/build.zig.zon 2>/dev/null
}

# Fetches, verifies and extracts one package by hash.
fetch() {
  local hash="$1" url archive tmp root entries
  [[ -d "$deps/$hash" ]] && return 0

  url="$(manifest_deps $(manifests) | awk -v h="$hash" '$2 == h { print $1; exit }')"
  if [[ -z "$url" ]]; then
    echo "no manifest declares $hash" >&2
    return 1
  fi

  echo "==> fetching ${url##*/}" >&2
  # Several hosts serve these, and one that is down for a moment should not
  # end the build. What Zig says is kept, or the script stops with no reason.
  local got out try
  for try in 1 2 3; do
    if out="$("$ZIG" fetch "$url" 2>&1)"; then break; fi
    printf 'could not fetch %s (try %s of 3)\n%s\n' "$url" "$try" "$out" >&2
    if (( try == 3 )); then return 1; fi
    sleep $(( try * ${FETCH_RETRY_DELAY:-10} ))
  done
  got="$(printf '%s\n' "$out" | grep -v '^warning' | tail -n 1)"
  if [[ "$got" != "$hash" ]]; then
    echo "hash mismatch for $url" >&2
    echo "  manifest: $hash" >&2
    echo "  fetched:  $got" >&2
    return 1
  fi

  archive="$(ls "$ZIG_GLOBAL_CACHE_DIR/p/$hash".* 2>/dev/null | head -n 1)"
  tmp="$(mktemp -d "$deps/.extract.XXXXXX")"
  tar -xf "$archive" -C "$tmp"
  root="$tmp/$hash"
  # The archive holds the package under its hash, and for a tarball also
  # under the tarball's own top directory. Zig strips a lone top directory
  # when it unpacks a package, so do the same.
  entries="$(find "$root" -mindepth 1 -maxdepth 1)"
  if [[ "$(printf '%s\n' "$entries" | wc -l | tr -d ' ')" == 1 && -d "$entries" ]]; then
    root="$entries"
  fi
  mv "$root" "$deps/$hash"
  rm -rf "$tmp"
}

# The required set: every non-lazy dependency, then whatever those need, until
# nothing new appears.
fetch_required() {
  local added=1
  while (( added )); do
    added=0
    while read -r _ hash lazy; do
      if [[ "$lazy" == 0 && ! -d "$deps/$hash" ]]; then
        fetch "$hash"
        added=1
      fi
    done < <(manifest_deps $(manifests) | sort -u)
  done
}

if (( $# )); then
  for hash in "$@"; do fetch "$hash"; done
fi
fetch_required
