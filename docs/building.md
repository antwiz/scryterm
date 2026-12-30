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
zig build -Demit-lib-vt=true -Demit-xcframework=true -Doptimize=ReleaseFast \
  -Dlib-version-string="$GHOSTTY_VT_VERSION" --prefix vendor/artifacts \
  --system .toolchain/zig-deps
```

`-Demit-lib-vt=true` switches ghostty's build into library-only mode: no
Ghostty app and no docs. `-Demit-xcframework=true` is opt-in since
libghostty-vt 1.0, because it needs `xcodebuild`. The build script deletes
the last build's output first: Zig only adds to its prefix, so when upstream
changed that default, the script went on to publish the *old* XCFramework
under the new stamp. The XCFramework carries a macOS universal slice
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

The pin is a **libghostty-vt release**, tagged `vt-X.Y.Z` upstream. Those tags
are apart from the app's `vX.Y.Z`, which say nothing about the library.
`git ls-remote --tags https://github.com/ghostty-org/ghostty.git 'vt-*'` lists
them, and the pin is the commit a tag points at (the `^{}` line).

Edit `GHOSTTY_COMMIT` and `GHOSTTY_VT_VERSION` in `scripts/versions.sh` and
re-run `./scripts/bootstrap.sh`. Both go into the build stamp.
`theLinkedLibraryIsThePinnedRelease` asks the linked library its version and
compares it with the pin, so an artifact left over from another pin fails a
test instead of mostly working.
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

The C ABI is stable from 1.0: a minor or patch release adds, and only a major
one breaks. A break should land in `Sources/TTYVT`, which exists partly to
keep it there. Behaviour and *defaults* can still move in any release, and
compile cleanly when they do, so read the release's header diff
(`git diff vt-A vt-B -- include/ghostty/vt`).

## Nightly builds

Scry Nightly is an app beside the Scry you use, for running what is not
released yet:

```bash
scripts/nightly.sh          # the newest main
scripts/nightly.sh --here   # this checkout, uncommitted changes and all
```

It goes in `~/Applications`, and is an app of its own to macOS: its own name,
identifier and icon, which is teal. It keeps its own files as well:

| | Release | Nightly |
| --- | --- | --- |
| Settings, themes, jobs | `~/.config/scry` | `~/.config/scry-nightly` |
| Session, job history | `~/Library/Application Support/scry` | `~/Library/Application Support/scry-nightly` |

The first launch copies your settings and themes over, and after that nothing
is shared. Scheduled jobs are not copied, because both apps would run them,
nor is the quick terminal's hotkey, which only one app can answer to. To start
again from your settings, delete `~/.config/scry-nightly`.

There is one Scry Nightly, so each build replaces the last, wherever it came
from; it is never replaced while it runs. `--here` builds on what the checkout
has already built, so it is quick the second time. The others build from clean
in a worktree of their own, `build/nightly` in the main checkout, and leave
your branches and changes alone. They do nothing when the installed nightly is
already that commit (`--force` builds anyway), and `--ref <branch>` builds
something other than `main`.

The About panel names the commit, as in `0.1.1-nightly+ca26850`, ending in
`.modified` if there were uncommitted changes. A nightly is signed ad hoc, so
it opens only on the Mac that made it, macOS may ask for a permission again
after each one, and it never updates itself.

`swift run scry` and `.build/debug/scry` have no bundle to say otherwise, so
they use the release's folders. `BuildChannel` in `Sources/TTYConfig` has the
rules.

## Releasing

Nightlies are not handed out. A commit is released once it has been used as a
nightly and found stable: build it with `scripts/nightly.sh --ref <commit>`,
use it, then make the release from that same commit.

```bash
SCRY_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
SCRY_NOTARY_PROFILE=scry scripts/release.sh
```

`scripts/release.sh` builds the app, signs it with the Developer ID under the
hardened runtime, notarizes and staples it, and writes
`build/Scry-<version>.zip` and `.dmg` with their SHA-256s. The
[disk image](explainers/installing.md#the-disk-image) is notarized as well. The version is `VERSION` in
`scripts/bundle-app.sh`; the build number is the commit count. The notary
profile is saved once, with `xcrun notarytool store-credentials scry`.
Without the two variables the zip is signed ad hoc and runs only on the Mac
that built it.

A signed release also updates itself. The public half of the key updates are
signed with is in `scripts/app/updates.sh`; the private half is in the release
Mac's keychain, and a release made elsewhere needs it imported there with
`vendor/sparkle/bin/generate_keys --account scry -f <file>`. After a
release, `scripts/appcast.sh` writes the feed that offers it to installed
copies and the script that installs it: [updates.md](explainers/updates.md)
has the steps and their order.

The hardened runtime refuses a notarized app the camera, microphone,
contacts, AppleScript and the rest unless it claims them, and macOS holds a
terminal responsible for its programs. `scripts/app/Scry.entitlements`
claims each one Info.plist has a purpose string for, so a command run in
Scry can still ask.

libghostty-vt is linked statically, and with it simdutf, Highway, Wuffs and
zlib, whose licenses travel with the app in `THIRD_PARTY_NOTICES.txt`. After
a ghostty pin bump, rerun `scripts/notices.sh` and check its list against
`nm` of a build.

