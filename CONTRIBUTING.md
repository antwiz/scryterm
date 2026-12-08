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
- For a feature, open an issue first: it is cheaper to agree on the shape
  of something before it is built.
- `vendor/ghostty` is upstream, unmodified and read-only. A change that
  seems to need a patch there is a design discussion first.
- Anything on the frame path, the theme loader or renderer creation needs
  `scripts/bench.sh --compare` (a release build) before it goes in.

## Pull requests

One change per pull request, with tests that assert behaviour through the
public wrapper. Commit messages say what changed and why, in plain
sentences, like the existing history.

## License of contributions

Scry is released under the [GNU General Public License](LICENSE),
version 3 or later, and so is everything contributed to it: by opening a
pull request you agree that your work is released under that license, on
the same terms as the rest of the project, and that you have the right to
release it that way. Code taken from elsewhere keeps its own license and
needs saying so in the pull request; it can come in only under a license
the GPL version 3 can include (MIT, BSD, Apache-2.0, zlib and the like),
with its notice added to `scripts/notices.sh` if it ships in the app.

That keeps every line of Scry under one license, so nobody's
contribution is on different terms from anyone else's.
