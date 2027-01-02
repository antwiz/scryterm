#!/usr/bin/env bash
# Single source of truth for every pinned external dependency.
# Sourced by the other scripts; safe to source more than once.

# --- Zig toolchain -----------------------------------------------------------
# Must satisfy ghostty's build.zig.zon `minimum_zig_version`.
ZIG_VERSION="0.17.0"
ZIG_SHA256_aarch64_macos="b607e9b9234790a008116ae5bdb71c6243b84b9fb42a53a9e70fde41c06c536a"
ZIG_SHA256_x86_64_macos="4f9a1c5269aa17ebda5e6d3c2b89d6cbf36f7d2b22a0306e9ab98f25f95529c6"

# --- libghostty-vt source ----------------------------------------------------
# We consume upstream ghostty unmodified and own our own renderer, so this is a
# pinned read-only checkout rather than a fork. To move to a fork, change
# GHOSTTY_REPO and GHOSTTY_COMMIT together.
#
# The pin is a libghostty-vt release, tagged `vt-X.Y.Z` upstream: from 1.0 the
# C ABI is stable across a major version. Those tags are apart from the app's
# `vX.Y.Z`, which say nothing about the library.
GHOSTTY_REPO="https://github.com/ghostty-org/ghostty.git"
GHOSTTY_COMMIT="573c4a21e02311ae87844af26b6a7a179f82858e"
GHOSTTY_VT_VERSION="1.0.2"
GHOSTTY_DESCRIBE="libghostty-vt $GHOSTTY_VT_VERSION (2026-11-24)"

# --- Sparkle -----------------------------------------------------------------
# Updates the app in place. Its release zip holds the framework and the tools
# that sign an update, so one hash covers both.
SPARKLE_VERSION="2.11.1"
SPARKLE_SHA256="a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"

# --- Blood toolchain, for windows-blood --------------------------------------
# Blood compiles through a clang it does not ship, so LLVM is pinned beside it.
BLOOD_VERSION="0.0.26"
BLOOD_SHA256_x86_64_windows="99ce754484151e748bb0a02d67c5e2889c25ba56f1b1a805a28bc4d96d3f3cbb"
BLOOD_LLVM_VERSION="23.1.7"
BLOOD_LLVM_SHA256_x86_64_windows="525654af41500b4ead89a02f1657d23fc1351ffb3950a936155fd19bf77c5322"
