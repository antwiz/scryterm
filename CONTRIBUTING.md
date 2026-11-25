# Contributing to Scry

Thanks for wanting to help. Bug reports, theme ideas and pull requests are
all welcome.

## Reporting a bug

Open an issue with what you did, what you expected and what happened, plus
your macOS version and the theme you were using. A screenshot helps for
anything drawn: launched with `--capture shot.png`, Scry writes one
itself, without needing Screen Recording permission. For anything that looks like a security
problem, follow [SECURITY.md](SECURITY.md) instead.

## Building

```bash
./scripts/bootstrap.sh     # pinned Zig, pinned ghostty, libghostty-vt
swift build
swift test --no-parallel
swift run scry
```

You need macOS 14 or later and Xcode 26. Nothing else: never install Zig
yourself; the pinned one is fetched into `.toolchain/`.
[docs/building.md](docs/building.md) has the details.

## Before you change something

- **Read [CLAUDE.md](CLAUDE.md).** Despite the name it is the project's
  handbook for people and agents alike: the layout, the conventions, and
  the macOS, pty and renderer behaviours that each cost a bug to learn.
- Read the explainer for the feature you are touching in
  [docs/explainers](docs/explainers/README.md), and write one for anything
  that needed a deep dive.
- [docs/features.md](docs/features.md) is the feature list. Add a request
  to it, and move a feature's entry in the same commit that changes its
  status.
- `vendor/ghostty` is upstream, unmodified and read-only. A change that
  seems to need a patch there is a design discussion first.
- Anything on the frame path, the theme loader or renderer creation needs
  `scripts/bench.sh --compare` (a release build) before it goes in.

## Pull requests

One change per pull request, with tests that assert behaviour through the
public wrapper. Commit messages say what changed and why, in plain
sentences, like the existing history. By contributing you agree your work
is released under the project's [MIT License](LICENSE).

## Releasing

[docs/releasing.md](docs/releasing.md) is the checklist a version goes out
by.
