#!/usr/bin/env bash
# Claude Code Stop hook: before a turn that changed Swift ends, formats the
# changed files, lints them, builds with warnings counted as failures, and
# runs the tests. A failure exits 2 with what failed, which sends Claude
# back to fix it instead of ending the turn.
#
# It checks the working tree against HEAD, so it covers edits made through
# the shell too, which the PostToolUse formatter never sees. A tree that
# already passed is not checked again, and a tree that failed and has not
# changed since is let go, so a turn that cannot fix something ends rather
# than looping.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root" || exit 0
state=".build/claude-hooks"
mkdir -p "$state"

input="$(cat)"
active="$(printf '%s' "$input" | jq -r '.stop_hook_active // false' 2>/dev/null)"

changed_files() {
    git status --porcelain --untracked-files=all -- Sources Tests Package.swift |
        awk '$1 != "D" { print substr($0, 4) }' | grep -E '\.swift$' | sed 's/.* -> //'
}

# What the checks are about: the diff and every untracked Swift file.
tree_key() {
    {
        git diff HEAD -- Sources Tests Package.swift
        changed_files | while IFS= read -r f; do
            [ -f "$f" ] && git hash-object -- "$f"
        done
    } | shasum | cut -d' ' -f1
}

files="$(changed_files)"
[ -n "$files" ] || exit 0

# Shell edits never went through the formatter.
printf '%s\n' "$files" | while IFS= read -r f; do
    [ -f "$f" ] && swift format format --in-place "$f" 2>/dev/null
done

key="$(tree_key)"
[ "$(cat "$state/passed" 2>/dev/null)" = "$key" ] && exit 0
if [ "$active" = "true" ] && [ "$(cat "$state/failed" 2>/dev/null)" = "$key" ]; then
    exit 0
fi

fail() {
    printf '%s' "$key" > "$state/failed"
    {
        printf 'The end-of-turn checks failed (scripts/hooks/check-turn.sh): %s\n\n' "$1"
        printf '%s\n' "$2" | tail -n 40
        printf '\nFix this before finishing. If a test stalled with every test started and none finished, '
        printf 'that is the font daemon (CLAUDE.md, build gotchas), not the change.\n'
    } >&2
    exit 2
}

existing=()
while IFS= read -r f; do [ -f "$f" ] && existing+=("$f"); done <<< "$files"
if [ ${#existing[@]} -gt 0 ]; then
    lint="$(swift format lint --strict "${existing[@]}" 2>&1)" || fail "swift-format lint" "$lint"
fi

build="$(swift build 2>&1)" || fail "swift build" "$(printf '%s\n' "$build" | grep -E 'error:' || printf '%s\n' "$build")"
warnings="$(printf '%s\n' "$build" | grep -E "^$root/(Sources|Tests)/.*: warning:" | sort -u)"
[ -z "$warnings" ] || fail "the build has warnings" "$warnings"

tests="$(swift test --no-parallel 2>&1)" ||
    fail "swift test" "$(printf '%s\n' "$tests" | grep -E '✘|error:|failed' || printf '%s\n' "$tests")"

printf '%s' "$key" > "$state/passed"
summary="$(printf '%s\n' "$tests" | grep -E '^✔ Test run' | tail -n 1 | sed 's/^✔ //')"
jq -n --arg m "Checks passed: format, lint, build without warnings. ${summary}" '{systemMessage: $m}'
exit 0
