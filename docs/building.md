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
   `vendor/artifacts/GhosttyVt.xcframework`.

All three outputs are gitignored and reproducible from `scripts/versions.sh`.
If `swift build` reports the XCFramework as missing, step 3 has not run.

## How libghostty-vt is built

```bash
zig build -Demit-lib-vt=true -Doptimize=ReleaseFast --prefix vendor/artifacts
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

We track upstream ghostty unmodified, because owning the renderer means we
consume the public C API and never need to patch the library. If that ever
changes, point `GHOSTTY_REPO` at a fork and move both values together.

`include/ghostty/vt.h` says the API "is not yet stable and is definitely going
to change," so expect a pin bump to occasionally break the wrapper. That break
should always land in `Sources/TTYVT`, which exists partly to keep it there.
