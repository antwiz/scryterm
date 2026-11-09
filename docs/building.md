# Building

## Requirements

- macOS 14 or newer (the Swift package targets `.macOS(.v14)`)
- Xcode 26 or newer, for Swift 6 and `xcodebuild`
- Nothing else. The Zig compiler that builds libghostty-vt is downloaded and
  version-pinned by the bootstrap script; it is not taken from `PATH` or brew.

## First build

```bash
./scripts/bootstrap.sh
swift build
swift test
swift run ttyvt-dump
```

`bootstrap.sh` is idempotent and does three things:

1. `scripts/zig-toolchain.sh` downloads the pinned Zig into `.toolchain/`,
   verifying its SHA-256 against `scripts/versions.sh`.
2. `scripts/fetch-ghostty.sh` shallow-fetches the pinned ghostty commit into
   `vendor/ghostty`.
3. `scripts/build-ghostty-vt.sh` builds libghostty-vt and publishes
   `vendor/artifacts/GhosttyVt.xcframework`. Its Zig packages come from
   `scripts/fetch-zig-deps.sh` (see below).

All of it is gitignored and reproducible from `scripts/versions.sh`.
If `swift build` reports the XCFramework as missing, step 3 has not run.

## How libghostty-vt is built

```bash
zig build -Demit-lib-vt=true -Doptimize=ReleaseFast --prefix vendor/artifacts \
  --system .toolchain/zig-deps
```

`-Demit-lib-vt=true` switches ghostty's build into library-only mode: no
Ghostty app, no docs, and `emit-xcframework` defaults to on because
`xcodebuild` is present. The XCFramework carries a macOS universal slice
(arm64 + x86_64) plus iOS device and simulator slices when those SDKs are
installed.

ghostty's build generates the Swift module map for us, which is why the C API
imports as `GhosttyVt`:

```c
module GhosttyVt { umbrella header "ghostty/vt.h" export * }
```

Swift PM wants a `binaryTarget`'s name to match its artifact basename, so the
build script republishes `lib/ghostty-vt.xcframework` as
`GhosttyVt.xcframework`. Target name, artifact name and module name then agree.

### Zig packages

ghostty's build depends on a handful of Zig packages. We do not let
`zig build` fetch them: under Zig 0.17.0 its build-time fetcher fails to
initialise TLS in sandboxed environments, and a package it reads back from a
cache that `zig fetch` filled arrives without its `build.zig.zon` -- the cached
archive keeps the upstream tarball's top directory -- so every named package
fails its hash check.

So the build follows ghostty's own packaging guidance instead (`PACKAGING.md`):
`scripts/fetch-zig-deps.sh` fetches each package with `zig fetch`, checks the
hash it computes against the manifest's, and extracts it into
`.toolchain/zig-deps`; the build then runs with `--system`, which never touches
the network. Lazy dependencies are only known once the build asks for one, so
the build script fetches whatever it names and runs again. A from-scratch build
fetches nine packages.

### Knobs

| Variable | Default | Effect |
| --- | --- | --- |
| `OPTIMIZE` | `ReleaseFast` | Zig optimize mode. `Debug` for a debuggable vt. |
| `VT_FEATURES` | *(all enabled)* | ghostty's `-Dvt-features`. |
| `ZIG` | pinned toolchain | Override the compiler. |

Every vt feature is enabled by default, which is what we want: beyond
`render-state` we use `input_encode`, `selection`, `search`, `snapshot`,
`formatter` and `kitty_graphics`. To trim the binary later:

```bash
VT_FEATURES='-all,+render-state,+input_encode' ./scripts/build-ghostty-vt.sh
```

Rebuilds are skipped unless the ghostty pin, optimize mode, feature set or Zig
version changes (tracked in `vendor/artifacts/.build-stamp`). Force one by
deleting that file.

## Moving the ghostty pin

Edit `GHOSTTY_COMMIT` in `scripts/versions.sh` and re-run `./scripts/bootstrap.sh`.
If upstream raised `minimum_zig_version` in its `build.zig.zon`, move
`ZIG_VERSION` and both checksums with it; the official checksums are the
`shasum` fields in `https://ziglang.org/download/index.json`.

After a bump, `rm -rf .build` before `swift build`. The framework changed
underneath every target, and a stale incremental build fails in ways that look
like memory corruption (see `CLAUDE.md`).

Then run the benchmark. `vt.write` is the control metric precisely because no
change of ours moves it -- but a pin bump is the one change that can, so a
moved control after a bump is the library, not the machine. Re-record it
deliberately once the rest of the comparison is clean.

We track upstream ghostty unmodified, because owning the renderer means we
consume the public C API and never need to patch the library. If that ever
changes, point `GHOSTTY_REPO` at a fork and move both values together.

`include/ghostty/vt.h` says the API "is not yet stable and is definitely going
to change," so expect a pin bump to occasionally break the wrapper. That break
should always land in `Sources/TTYVT`, which exists partly to keep it there.

## Releasing

```bash
SPRITTY_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
SPRITTY_NOTARY_PROFILE=spritty scripts/release.sh
```

`scripts/release.sh` builds the app, signs it with the Developer ID under the
hardened runtime, notarizes and staples it, and writes
`build/Spritty-<version>.zip` with its SHA-256. The version is `VERSION` in
`scripts/bundle-app.sh`; the build number is the commit count. The notary
profile is saved once, with `xcrun notarytool store-credentials spritty`.
Without the two variables the zip is signed ad hoc and runs only on the Mac
that built it.

The hardened runtime refuses a notarized app the camera, microphone,
contacts, AppleScript and the rest unless it claims them, and macOS holds a
terminal responsible for its programs. `scripts/app/Spritty.entitlements`
claims each one Info.plist has a purpose string for, so a command run in
Spritty can still ask.

libghostty-vt is linked statically, and with it simdutf, Highway, Wuffs and
zlib, whose licenses travel with the app in `THIRD_PARTY_NOTICES.txt`. After
a ghostty pin bump, rerun `scripts/notices.sh` and check its list against
`nm` of a build.

