#!/usr/bin/env bash
# Claude Code PostToolUse hook: formats a Swift file Claude just wrote with
# the repository's .swift-format, so the code stays formatted as it is
# written rather than in a sweep afterwards.
#
# Reads the hook's JSON on stdin. Never fails the edit: a file caught
# half-written does not parse, and the Stop hook's build reports that
# properly at the end of the turn.
set -u
root="$(cd "$(dirname "$0")/../.." && pwd)"
file="$(jq -r '.tool_input.file_path // .tool_response.filePath // empty')"

case "$file" in
    "$root"/Sources/*.swift | "$root"/Tests/*.swift | "$root"/Package.swift) ;;
    *) exit 0 ;;
esac
[ -f "$file" ] || exit 0

cd "$root" && swift format format --in-place "$file" 2>/dev/null
exit 0
