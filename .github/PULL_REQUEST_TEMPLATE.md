## What and why

<!-- What this changes, and the problem it solves. Link the issue: "Fixes #123". -->

## Checks

- [ ] The title is a Conventional Commit (`fix: ...`, `feat: ...`); it becomes the release note.
- [ ] Tests cover the change: a unit spec, or a spec in `examples/basic/e2e/` or
      `examples/nectar-drift/e2e/` for code that needs LÖVE.
- [ ] `pnpm nx test chaperone`, `pnpm nx run-many -t e2e` and `pnpm format:check` pass.
- [ ] Changed goldens were looked at, and the change to them is meant.
