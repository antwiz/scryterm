#!/usr/bin/env bash
# Writes THIRD_PARTY_NOTICES.txt: the licenses of everything linked into the
# app, which their terms say must travel with it. libghostty-vt is static, so
# what it links -- simdutf, Highway, Wuffs, zlib, uucode's tables -- is in
# our binary too, and Sparkle is beside it. Rerun after a pin bump, once
# bootstrap has fetched the new sources, and check the list against `nm` of a
# build.
#
#   scripts/notices.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
ghostty="$root/vendor/ghostty"
deps="$root/.toolchain/zig-deps"
out="$root/THIRD_PARTY_NOTICES.txt"

# The fetched source of a package, by the hash its manifest pins.
source_of() {
    local manifest="$1" hash
    hash="$(grep -o '\.hash *= *"[^"]*"' "$manifest" | head -n 1 | sed 's/.*"\(.*\)"/\1/')"
    [[ -d "$deps/$hash" ]] || { echo "not fetched: $manifest ($hash); run scripts/bootstrap.sh" >&2; exit 1; }
    echo "$deps/$hash"
}

uucode_hash="$(awk '/\.uucode = \.\{/ { found = 1 } found && /\.hash/ { match($0, /"[^"]+"/); print substr($0, RSTART + 1, RLENGTH - 2); exit }' "$ghostty/build.zig.zon")"

section() {
    printf '\n================================================================================\n'
    printf '%s\n%s\n' "$1" "$2"
    printf '================================================================================\n\n'
}

{
    echo "Scry includes the following third-party software."
    section "libghostty-vt (Ghostty)" "https://github.com/ghostty-org/ghostty -- MIT"
    cat "$ghostty/LICENSE"
    section "uucode" "https://github.com/jacobsandlund/uucode -- MIT"
    cat "$deps/$uucode_hash/LICENSE.md"
    # It names the licenses of what it includes -- Unicode's data, a UTF-8
    # decoder -- but its package leaves their texts out, so they are kept in
    # scripts/licenses. One it names and we lack stops the script.
    grep -o '(\./licenses/[^)]*)' "$deps/$uucode_hash/LICENSE.md" | sed 's/.*\/\(.*\))/\1/' |
        while read -r name; do
            text="$root/scripts/licenses/uucode/$name"
            [[ -f "$text" ]] || { echo "uucode names $name; add it from its repository as $text" >&2; exit 1; }
            section "uucode: $name" "https://github.com/jacobsandlund/uucode/blob/main/licenses/$name"
            cat "$text"
        done
    # Vendored as one amalgamated file, without its license file; simdutf is
    # dual-licensed MIT or Apache-2.0, and this is its MIT notice.
    section "simdutf" "https://github.com/simdutf/simdutf -- MIT or Apache-2.0"
    cat <<'MIT'
Copyright 2021 The simdutf authors

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of
the Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
MIT
    highway="$(source_of "$ghostty/pkg/highway/build.zig.zon")"
    section "Highway" "https://github.com/google/highway -- Apache-2.0 or BSD-3-Clause"
    cat "$highway/LICENSE-BSD3"
    wuffs="$(source_of "$ghostty/pkg/wuffs/build.zig.zon")"
    section "Wuffs" "https://github.com/google/wuffs -- Apache-2.0 or MIT"
    cat "$wuffs/LICENSE-MIT"
    zlib="$(source_of "$ghostty/pkg/zlib/build.zig.zon")"
    section "zlib" "https://zlib.net -- zlib License"
    cat "$zlib/LICENSE"
    # Its license file ends with those of what it includes: bsdiff, sais-lite
    # and an Ed25519 implementation.
    section "Sparkle" "https://github.com/sparkle-project/Sparkle -- MIT"
    cat "$root/vendor/sparkle/LICENSE"
} > "$out"
echo "wrote $out"
