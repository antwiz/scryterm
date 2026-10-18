#!/usr/bin/env bash
# Runs the performance benchmark in release mode.
#
#   scripts/bench.sh               run and print
#   scripts/bench.sh --record      overwrite benchmarks/baseline.json
#   scripts/bench.sh --compare     compare against it; non-zero on regression
#
# Extra arguments pass through to ttybench (--filter, --quick, --theme).
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

baseline="benchmarks/baseline.json"
mode=()
case "${1:-}" in
  --record)  shift; mode=(--record "$baseline") ;;
  --compare) shift; mode=(--compare "$baseline") ;;
esac

# Release only: debug Swift is an order of magnitude slower and not uniformly
# so, which makes a debug comparison worse than none.
swift build -c release --product ttybench >&2
binary="$(swift build -c release --show-bin-path)/ttybench"

# Exit 3 means a control benchmark moved: the machine, not the code, changed.
exec "$binary" "${mode[@]}" "$@"
