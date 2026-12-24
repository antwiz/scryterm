# Contributing to Scry

Thanks for wanting to help. You don't need to know Swift, or Metal, to do
something useful here.

## Ways to help

- **Report a bug.** [Open an issue](https://github.com/antwiz/scryterm/issues/new/choose);
  the form asks for what is needed.
- **Try it with your agent.** Say what works and what doesn't. Claude Code gets
  the most use; the plugin for OpenCode is untested. [docs/agents.md](docs/agents.md)
  has what each one should do.
- **Make a theme.** A theme is one stylesheet, and Scry reloads it as you save:
  [docs/themes.md](docs/themes.md). Show it in
  [Show and tell](https://github.com/antwiz/scryterm/discussions/categories/show-and-tell).
- **Fix the docs**, wherever they left you guessing.
- **Change the code.** Issues marked
  [good first issue](https://github.com/antwiz/scryterm/labels/good%20first%20issue)
  or [help wanted](https://github.com/antwiz/scryterm/labels/help%20wanted)
  are a place to start.

Questions go in [Q&A](https://github.com/antwiz/scryterm/discussions/categories/q-a).
Anything that looks like a security problem goes to
[SECURITY.md](SECURITY.md), never a public issue. Everyone here is expected to
follow the [code of conduct](CODE_OF_CONDUCT.md).

## Building

You need a Mac with Apple Silicon and Xcode 26, which itself needs macOS 15.6
or later. Never install Zig yourself: the pinned one is fetched into
`.toolchain/`.

```bash
./scripts/bootstrap.sh     # once: pinned Zig, pinned ghostty, libghostty-vt
swift build
swift test --no-parallel
swift run scry
```

[docs/building.md](docs/building.md) has the details, and
[docs/development.md](docs/development.md) the tools and the source layout.

## Before you change something

- **For a feature, open an issue first.** It is cheaper to agree on the shape
  of something before it is built. A small fix needs no issue.
- **Read the parts of [CLAUDE.md](CLAUDE.md) for what you are changing.**
  Despite the name it is the project's handbook for people and agents alike:
  the layout, the conventions, and the macOS, pty and renderer behaviours that
  each cost a bug to learn. It is long; [AGENTS.md](AGENTS.md) says where to
  start.
- Read the explainer for the feature in
  [docs/explainers](docs/explainers/README.md), and write one for anything
  that needed a deep dive.
- `vendor/ghostty` is upstream, unmodified and read-only. A change that
  seems to need a patch there is a design discussion first.

## Sending a change

1. Fork the repository and make a branch from `main`.
2. Make one change, with tests that assert behaviour through the public
   wrapper.
3. Run what GitHub will run:

   ```bash
   swift format lint --strict -r Sources Tests Package.swift
   swift build
   swift test --no-parallel
   ```

   `swift format -i <file>` fixes most of what the first one finds.
4. For anything on the frame path, the theme loader or renderer creation, run
   `scripts/bench.sh --compare` too. It is a release build, and only means
   something on your own machine, before and after.
5. Open a pull request. The template asks how you checked it; for anything
   drawn, add a picture from `--capture`.

If it is your first pull request here, its checks wait until a maintainer
starts them. Commit messages say what changed and why, in plain sentences, like
the existing history.

## Using an agent

Much of Scry is written with coding agents, and changes made with one are
welcome. You are still the one sending it: read all of it, run it, and be ready
to answer questions about it. Leave the agent's `Co-Authored-By` line in the
commit.

## License of contributions

Scry is released under the [MIT License](LICENSE), and so is everything
contributed to it: by opening a pull request you agree that your work is
released under that license, on the same terms as the rest of the
project, and that you have the right to release it that way. Code taken
from elsewhere keeps its own license and needs saying so in the pull
request; it can come in only under a permissive license (MIT, BSD,
Apache-2.0, zlib and the like, never the GPL), with its notice added to
`scripts/notices.sh` if it ships in the app.

That keeps every line of Scry under one license, so nobody's
contribution is on different terms from anyone else's.
