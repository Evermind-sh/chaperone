# chaperone

<!-- evermind-home:start -->

## Evermind home repo

This repo is public. If you work on Evermind and can open its private home repo
(`~/WebstormProjects/evermind-home`), read that repo's `AGENTS.md` before starting. If you can't, skip
this section: everything needed to work here is in this file and `CONTRIBUTING.md`.

_Generated from Evermind's home repo; edits to this block are overwritten._

<!-- evermind-home:end -->

## This repo

chaperone, Playwright-style end-to-end tests for LÖVE games, published to luarocks.org as the `chaperone` rock, an
open source package.

Don't commit time-tracking or session records here.

- Nx + pnpm workspace. The code is Teal (`.tl`) compiled to Lua 5.1 for LuaJIT; Node is only for the tools (Nx,
  Prettier). `packages/chaperone` is the rock: `build`, `lint`, `test` (busted, 100% line coverage gate), `pack` and
  `smoke` are in its `project.json`. `examples/basic` is the example game and the e2e specs CI runs. `pnpm check`
  runs what CI runs.
- `tools/setup.sh` installs the pinned Lua tools into `lua_modules/`; it needs LuaJIT and LuaRocks 3.12 or later.
  e2e specs need LÖVE 11.5 on `PATH` (or `CHAPERONE_LOVE`).
- The rock has one dependency, lua-acp-client (the ACP client `chaperone agent --agent` hosts an agent with), named
  in `tools/pack.lua` and pinned in `tools/setup.sh`. Add no other. A game must load chaperone only through
  `pcall(require, "chaperone")`, so a release build carries none of it.
- `types/love.d.tl` is a third-party file under its own licence (`types/README.md`); keep its edits listed there.
- Keep the supply-chain settings in `pnpm-workspace.yaml` (`minimumReleaseAge`, `trustPolicy`, `blockExoticSubdeps`,
  `strictDepBuilds`). If an install trips one, ask before adding an exception.
- CI is Nx Cloud CI (`.nx/pipelines/ci.yaml`). `.github/workflows/release.yml` is the only GitHub Actions workflow,
  and it only releases. Don't add checks or other workflows to it.
- Pin every GitHub Action to a full commit SHA with its version in a comment.
- **Never upload to luarocks.org, keep a LuaRocks API key, or run `nx release` locally.** Releases go only through
  `.github/workflows/release.yml` (docs/RELEASING.md), and a maintainer approves each upload. Don't rename the
  workflow's `luarocks` environment.
- Markdown files are named in SCREAMING_SNAKE_CASE (`RELEASING.md`, `CODE_OF_CONDUCT.md`), wherever they live.
- Pull request titles are Conventional Commits; they become the changelog. Don't edit `CHANGELOG.md` or the version
  by hand.
