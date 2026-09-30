#!/usr/bin/env bash
# Single source of truth for every pinned external dependency.
# Sourced by the other scripts; safe to source more than once.

# --- Zig toolchain -----------------------------------------------------------
# Must satisfy ghostty's build.zig.zon `minimum_zig_version`.
ZIG_VERSION="0.16.0"
ZIG_SHA256_aarch64_macos="b23d70deaa879b5c2d486ed3316f7eaa53e84acf6fc9cc747de152450d401489"
ZIG_SHA256_x86_64_macos="0387557ed1877bc6a2e1802c8391953baddba76081876301c522f52977b52ba7"

# --- libghostty-vt source ----------------------------------------------------
# We consume upstream ghostty unmodified and own our own renderer, so this is a
# pinned read-only checkout rather than a fork. To move to a fork, change
# GHOSTTY_REPO and GHOSTTY_COMMIT together.
GHOSTTY_REPO="https://github.com/ghostty-org/ghostty.git"
GHOSTTY_COMMIT="0538f7535be0cbca6bbe54e6fde654d5c628f1f2"
GHOSTTY_DESCRIBE="v1.3.2-dev (2026-09-29)"
