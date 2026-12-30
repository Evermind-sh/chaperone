# Contributing

Thanks for helping. This guide covers setting up the repo, making a change and getting it released.

## Before you start

- For a bug, [open an issue](https://github.com/Evermind-sh/chaperone/issues/new/choose) with the smallest game and
  spec that show it, what chaperone printed and what you expected.
- For a new feature or a change to the API, open an issue first so the approach can be agreed on before you write code.
- Small fixes (typos, a missing test case) can go straight to a pull request.

## Set up

You need:

- macOS or Linux (on Windows, WSL). Windows' native runner is experimental: nothing here runs on Windows, so a change to
  `packages/chaperone/src/chaperone/cli/windows.tl` or `cli/kernel32.tl` is checked only by its unit specs.
- [LÖVE](https://love2d.org) 11.5 as `love`, [LuaJIT](https://luajit.org) as `luajit` and
  [LuaRocks](https://luarocks.org) as `luarocks`, all on your `PATH`.
- Node.js 24 (`.node-version` names it) and pnpm, for the build tools only. `corepack enable` installs the pnpm version
  `package.json` names.
- ffmpeg, only to record videos.

```sh
git clone https://github.com/Evermind-sh/chaperone.git
cd chaperone
pnpm install
tools/setup.sh
```

`tools/setup.sh` installs the pinned Lua tools (tl, busted and luacov) and the rock's one dependency, lua-acp-client,
into `lua_modules/`. Running it again skips what is already there.

`pnpm install` will not install a version published less than a day ago or one published with weaker trust than earlier
versions, and no dependency may run install scripts (`pnpm-workspace.yaml`). If an install fails on one of those checks,
say so in your pull request rather than turning the check off.

## Layout

```
packages/chaperone/
  src/chaperone/        the rock's modules, in Teal
    init.tl               the public API: require("chaperone")
    context.tl            the `t` object's type, with a comment on every method
    config.tl             the project config's fields
    cli/                  the `chaperone` command
  spec/                 unit specs (busted), run without LÖVE
    fixtures/             a fake ACP agent and a fake game, so agent mode's specs need no real agent
  bin/chaperone.lua     the command's entry point
  coverage.lua          the files the coverage gate leaves out, each with its reason
examples/basic/         a small game with specs in e2e/ and goldens in e2e/__snapshots__/: the README's example
examples/nectar-drift/  a made-up game that uses every part of chaperone, with specs for each
types/                  Teal declarations for LÖVE and busted (types/README.md)
tools/                  the build, test and setup scripts
```

## Commands

| Command                            | What it does                                                               |
| ---------------------------------- | -------------------------------------------------------------------------- |
| `pnpm nx build chaperone`          | Compiles the Teal into `dist/`                                             |
| `pnpm nx test chaperone`           | Runs the unit specs; fails below 100% line coverage                        |
| `pnpm nx e2e example-basic`        | Runs the example game's specs in LÖVE through the runner                   |
| `pnpm nx e2e-update example-basic` | Runs them and rewrites the goldens                                         |
| `pnpm nx e2e example-nectar-drift` | Runs the smoke-test game's specs (`e2e-update` rewrites its goldens too)   |
| `pnpm nx smoke chaperone`          | Packs the rock, installs it in a scratch tree and runs both examples on it |
| `pnpm format`                      | Formats the repo with Prettier, `.tl` files included                       |
| `pnpm format:check`                | Checks the formatting without changing anything                            |

On Linux without a display, put `xvfb-run -a` before the commands that start LÖVE (`e2e`, `e2e-update` and `smoke`).

## House rules

- **Teal style:** tabs, at most 120 columns. Let `pnpm format` do the layout.
- **Comments say why.** Explain the reason, the constraint or the surprise, not what the next line does. Every public
  function and record field has a comment, since `context.tl` and `config.tl` are the API reference.
- **Keep LÖVE at the edge.** Put logic in modules that never touch `love.*`, taking what they need as arguments, so
  unit specs can run them. The modules that do touch it stay thin.
- **100% line coverage.** Every module is covered by the unit specs in `packages/chaperone/spec/`. Only LÖVE glue may be
  left out: list it in `packages/chaperone/coverage.lua` with the reason, and cover it with a spec in
  `examples/basic/e2e/` or `examples/nectar-drift/e2e/`.
- **The README is part of the change.** Update it when an option, a method, a file format or a limit changes.

Goldens are compared with a small tolerance for GPU differences. Look at each changed image before committing it, and
say in the pull request why it changed. CI draws on Linux with Mesa's software renderer; `tools/linux.sh` runs a command
in that same setup in a container (Docker or Podman), for checking or recording goldens the way CI sees them:

```sh
tools/linux.sh tools/run-dev.sh run --game examples/nectar-drift --out dist/linux/nectar-drift
```

## Pull requests

- Keep each pull request to one change, with tests.
- Before pushing, run the unit specs, the example's specs and `pnpm format:check`. Run `pnpm nx smoke chaperone` too
  when you add a module or change the command.
- Title the pull request and write commit messages as [Conventional Commits](https://www.conventionalcommits.org):
  `fix: ...`, `feat: ...`, `docs: ...`, `chore: ...`, with a `!` after the type (`feat!: ...`) for a breaking change.
  Nx Release works out the next version and writes the changelog from them.
- Don't edit `CHANGELOG.md` or the version by hand; a release writes both.

## Releasing

Releases run only through the Release workflow; see [docs/RELEASING.md](docs/RELEASING.md).

## Code of conduct

Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
